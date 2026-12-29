"""Stage complete local packages from ordinary Release outputs; never publish.

Run from the workspace root after tools/build-release.ps1. Public readiness is
deliberately distinct from package integrity. Unknown licence/device gates stay
recorded separately, and --publishable requires a future explicit owner decision.
"""
import argparse
import gzip
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import uuid
import zipfile
from datetime import datetime, timezone
import windows_crt
from release_inventory import APPLICATION_ARCHIVE, APPLICATION_LICENSE, ARTWORK_PATH, application_license, checked_license

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / 'build/release-readiness'
NSIS_SHA = 'ba63dffc4410ee89193e1cb5a41989991bd77c61068da17e3156d136b7b0b3d8'
BUILD_INPUTS = ['lib', 'native', 'android', 'windows', 'rust_builder', 'assets',
                'pubspec.yaml', 'pubspec.lock', 'LICENSE', ARTWORK_PATH, 'NOTICE.md']
ACCEPTANCE_LIMITS = ['windows-human-acoustic-acceptance', 'actual-16kib-android-runtime',
                     'clean-machine-and-cross-version-install', 'extended-stress-reliability',
                     'private-signing-key-recovery-drill']


def sha(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def run(args, cwd=ROOT):
    return subprocess.check_output([str(x) for x in args], cwd=cwd, text=True).strip()


def version():
    return re.search(r'^version: ([^+\s]+)', (ROOT / 'pubspec.yaml').read_text(), re.M)[1]


def source_digest():
    names = run(['git', 'ls-files', '--', *BUILD_INPUTS]).splitlines()
    digest = hashlib.sha256()
    for name in sorted(names):
        path = ROOT / name
        if path.is_file():
            digest.update(name.encode() + b'\0' + bytes.fromhex(sha(path)))
    for name in ['assets/release-notices/THIRD_PARTY_NOTICES.txt', 'assets/release-notices/LICENSE_TEXTS.txt']:
        path = ROOT / name
        digest.update(name.encode() + b'\0' + bytes.fromhex(sha(path)))
    return digest.hexdigest()


def require_new_release(ver):
    if ver in {'0.1.0-rc.2', '0.1.0-rc.3'} or (ROOT / 'website/releases' / (ver + '.json')).exists():
        raise RuntimeError('Frozen version: preserve its original artifacts and select a new version')


def verify_application_notices(archive, kind):
    license_text = application_license(ROOT)
    artwork = checked_license(ROOT, ARTWORK_PATH)
    if kind == 'portable':
        if archive.read('licenses/crossamp/CrossAmp-artwork.txt') != artwork:
            raise RuntimeError('Wrong Windows artwork license')
        if archive.read('LICENSE.txt') != license_text:
            raise RuntimeError('Wrong Windows application licence')
        terms = archive.read('RUNTIME_USE_TERMS.txt').decode('utf8')
        if APPLICATION_LICENSE not in terms or APPLICATION_ARCHIVE not in terms:
            raise RuntimeError('Missing Windows application licence or source notice')
    prefix = 'data/' if kind == 'portable' else 'assets/'
    if archive.read(prefix + 'flutter_assets/LICENSE') != license_text:
        raise RuntimeError('Wrong licence in the About page: ' + kind)
    if archive.read(prefix + 'flutter_assets/' + ARTWORK_PATH) != artwork:
        raise RuntimeError('Wrong artwork license in the About page: ' + kind)
    flutter = gzip.decompress(archive.read(prefix + 'flutter_assets/NOTICES.Z'))
    if not re.search(rb'(?m)^cross_amp\s+CrossAmp Code License 2\.0', flutter):
        raise RuntimeError('Stale CrossAmp licence in Flutter notices: ' + kind)
    location = prefix + 'flutter_assets/assets/release-notices/'
    for filename in ('THIRD_PARTY_NOTICES.txt', 'LICENSE_TEXTS.txt'):
        data = archive.read(location + filename)
        if data != (ROOT / 'assets/release-notices' / filename).read_bytes():
            raise RuntimeError('Stale packaged offline notices: ' + kind)
        if re.search(rb'(?m)^cross_amp\s+(?:MIT License|Mozilla Public License)', data):
            raise RuntimeError('Stale application grant in dependency notices: ' + kind)
        if filename == 'LICENSE_TEXTS.txt':
            normalized = data.replace(b'\r\n', b'\n')
            if any(body not in normalized for body in (license_text, artwork)):
                raise RuntimeError('Missing full offline application or artwork license: ' + kind)


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + '\n', encoding='utf8')


def zip_tree(directory, destination):
    # Stable entry order/time proves a reproducible packaging recipe, not a
    # claim that Flutter/native toolchains produce bit-identical binaries.
    with zipfile.ZipFile(destination, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted(directory.rglob('*')):
            if path.is_symlink():
                raise RuntimeError('Symlink in package staging')
            if not path.is_file():
                continue
            entry = zipfile.ZipInfo(path.relative_to(directory).as_posix(), (2026, 1, 1, 0, 0, 0))
            entry.compress_type = zipfile.ZIP_DEFLATED
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, path.read_bytes(), compresslevel=9)


def copy_file(source, destination):
    if source.is_symlink():
        raise RuntimeError('Symlink in package inputs')
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination)


def copy_tree(source, destination):
    if not source.is_dir():
        raise RuntimeError('Required source directory missing: ' + source.name)
    for path in sorted(source.rglob('*')):
        if path.is_symlink():
            raise RuntimeError('Symlink in source materials')
        if path.is_file():
            copy_file(path, destination / path.relative_to(source))


def projectm_inputs():
    sys.path.insert(0, str(ROOT / 'tests'))
    import projectm_no_pvr
    spec = importlib.util.spec_from_file_location('package_projectm_pin', ROOT / 'tests/setup_visualization_backend.py')
    pin = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pin)
    manifest = json.loads((ROOT / 'tests/patches/projectm-4.1.8-no-pvr.json').read_text(encoding='utf8'))
    return pin, projectm_no_pvr, manifest


def verify_projectm_materials(directory):
    _, sanitizer, manifest = projectm_inputs()
    original = manifest['source_archive']['filename']
    clean = manifest['cleaned_archive']['filename']
    deleted = {Path(row['file']).name for row in manifest['files'] if row['action'] == 'delete'}
    found = False
    for path in directory.rglob('*'):
        if not path.is_file():
            continue
        if path.name == original or path.name in deleted:
            raise RuntimeError('Historical PVR source must not enter new distribution: ' + path.name)
        if path.name.startswith('libprojectM-') and path.name.endswith('.tar.gz'):
            if path.name != clean:
                raise RuntimeError('Unexpected projectM source archive in distribution: ' + path.name)
            sanitizer.verify_clean_archive(path)
            found = True
    if not found:
        raise RuntimeError('Verified clean projectM source archive is missing from distribution')


def verify_windows_projectm(release):
    pin, sanitizer, _ = projectm_inputs()
    sanitizer.verify_clean_archive(pin.ROOT / pin.SOURCES[0][0])
    install = pin.ROOT / 'install'
    receipt = json.loads((install / 'build-receipt.json').read_text(encoding='utf8'))
    expected = {'revision': pin.REVISION, 'clean_archive_sha256': pin.SOURCES[0][3],
                'strict_patch_sha256': pin.PATCH_SHA256, 'source_sha256': pin.expected_source_hash(),
                'library_sha256': sha(install / 'bin/projectM-4.dll')}
    if any(receipt.get(key) != value for key, value in expected.items()):
        raise RuntimeError('Windows projectM receipt differs from the verified no-PVR source/library')
    if sha(release / 'projectM-4.dll') != receipt['library_sha256']:
        raise RuntimeError('Windows Release contains a stale projectM library; rebuild before packaging')
    return expected


def android_projectm_inputs():
    pin, _, _ = projectm_inputs()
    spec = importlib.util.spec_from_file_location('package_android_projectm_pin', ROOT / 'tests/setup_android_visualization_backend.py')
    android = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(android)
    sdk = Path(os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME') or
               str(Path(os.environ.get('LOCALAPPDATA', '')) / 'Android/Sdk'))
    ndk = sdk / 'ndk' / android.NDK_VERSION
    properties = ndk / 'source.properties'
    if not properties.is_file() or not re.search(
            r'^Pkg.Revision\s*=\s*' + re.escape(android.NDK_VERSION) + r'\s*$',
            properties.read_text(encoding='utf8'), re.M):
        raise RuntimeError('Pinned Android NDK is required to verify Gradle stripping')
    strip = ndk / 'toolchains/llvm/prebuilt/windows-x86_64/bin/llvm-strip.exe'
    if not strip.is_file():
        raise RuntimeError('Pinned Android NDK llvm-strip is missing')
    return pin, android, strip


def stripped_android_sha256(library, strip):
    # AGP 8.7.3 StripDebugSymbolsTask uses these exact arguments. Work only on
    # a disposable output; the canonical unstripped build remains untouched.
    with tempfile.TemporaryDirectory(prefix='crossamp-projectm-strip-', dir=ROOT / 'build') as temporary:
        output = Path(temporary) / library.name
        result = subprocess.run([str(strip), '--strip-unneeded', '-o', str(output), str(library)],
                                capture_output=True, text=True, timeout=60)
        if result.returncode or not output.is_file():
            raise RuntimeError('Pinned NDK could not reproduce Gradle projectM stripping')
        return sha(output)


def verify_arm64_elf(data, name, page_size=None):
    if (len(data) < 64 or data[:7] != b'\x7fELF\x02\x01\x01' or
            struct.unpack_from('<HH', data, 16) != (3, 183)):
        raise RuntimeError('APK native library is not an ARM64 ELF shared object: ' + name)
    if page_size is None:
        return
    offset = struct.unpack_from('<Q', data, 32)[0]
    size, count = struct.unpack_from('<HH', data, 54)
    if not count or size < 56 or offset + size * count > len(data):
        raise RuntimeError('APK projectM ELF program headers are invalid')
    loads, relro = 0, 0
    for number in range(count):
        kind, _, file_offset, address, _, file_size, memory_size, alignment = struct.unpack_from(
            '<IIQQQQQQ', data, offset + number * size)
        if file_offset + file_size > len(data):
            raise RuntimeError('APK projectM ELF segment exceeds the library')
        if kind == 1:
            loads += 1
            if alignment < page_size or (address - file_offset) % alignment:
                raise RuntimeError('APK projectM ELF LOAD segment is not 16 KiB aligned')
        elif kind == 0x6474e552:
            relro += 1
            if (address + memory_size) % page_size:
                raise RuntimeError('APK projectM ELF RELRO end is not 16 KiB aligned')
    if not loads or not relro:
        raise RuntimeError('APK projectM ELF lacks LOAD/RELRO alignment evidence')


def verify_android_projectm(apk):
    pin, android, strip = android_projectm_inputs()
    library = android.INSTALL / 'lib/libprojectM-4.so'
    receipt = json.loads((android.INSTALL / 'build-receipt.json').read_text(encoding='utf8'))
    expected = {'revision': pin.REVISION, 'source_sha256': pin.expected_source_hash(),
                'abi': android.ABI, 'api': android.API, 'gles': True, 'ndk': android.NDK_VERSION,
                'page_size': android.PAGE_SIZE, 'relro_alignment_verified': True, 'library_sha256': sha(library)}
    if any(receipt.get(key) != value for key, value in expected.items()):
        raise RuntimeError('Android projectM receipt differs from the verified no-PVR source/library')
    required = {'libapp.so', 'libflutter.so', 'librust_lib_cross_amp.so', 'libc++_shared.so',
                'libcrossamp_visualization.so', 'libprojectM-4.so'}
    target = 'lib/' + android.ABI + '/libprojectM-4.so'
    with zipfile.ZipFile(apk) as package:
        names = package.namelist()
        if len(names) != len(set(names)):
            raise RuntimeError('APK contains duplicate entry names')
        native = [name for name in names if name.startswith('lib/') and name.endswith('.so')]
        if any(len(name.split('/')) != 3 or name.split('/')[1] != android.ABI for name in native):
            raise RuntimeError('APK contains an unsupported native ABI; only arm64-v8a is qualified')
        if not {'lib/' + android.ABI + '/' + name for name in required}.issubset(native):
            raise RuntimeError('APK lacks a required ARM64 JNI, application or runtime library')
        for name in native:
            verify_arm64_elf(package.read(name), name, android.PAGE_SIZE if name == target else None)
        embedded_hash = hashlib.sha256(package.read(target)).hexdigest()
    normalized_hash = stripped_android_sha256(library, strip)
    if sha(library) != expected['library_sha256']:
        raise RuntimeError('Canonical Android projectM changed during APK verification')
    if embedded_hash != normalized_hash:
        raise RuntimeError('APK contains a stale or modified projectM library; rebuild before recording/packaging')
    return {**expected, 'apk_library_sha256': embedded_hash,
            'normalization': 'Pinned NDK llvm-strip --strip-unneeded -o OUTPUT INPUT'}


def release_assessment(audit):
    obligations = json.loads((audit / 'source-obligations.json').read_text(encoding='utf8'))
    if obligations.get('schema_version') != 1 or not isinstance(obligations.get('blockers'), list):
        raise RuntimeError('Unsupported source audit; refresh tools/release_inventory.py output')
    components = {item['id']: item for item in obligations['components']}
    projectm, ffmpeg = components.get('projectm', {}), components.get('ffmpeg', {})
    pin, _, sanitizer = projectm_inputs()
    qualification_path = ROOT / 'tests/user-projectm-replacement/qualification.json'
    qualification = json.loads(qualification_path.read_text(encoding='utf8'))
    recorded = projectm.get('bounded_replacement_evidence', {})
    if recorded.get('sha256') != sha(qualification_path):
        raise RuntimeError('Source audit replacement evidence is stale; rerun tools/release_inventory.py')
    if projectm.get('derived_revision') != pin.REVISION or projectm.get('source_archive_sha256') != pin.SOURCES[0][3]:
        raise RuntimeError('Source audit projectM pins are stale; rerun tools/release_inventory.py')
    def material(record, expected=None):
        if not isinstance(record, dict) or not record.get('path'):
            return False
        path = (audit / record['path']).resolve()
        if not path.is_relative_to(audit.resolve()) or path.is_symlink():
            raise RuntimeError('Unsafe source audit material path')
        return path.is_file() and sha(path) == record.get('sha256') and (expected is None or record['sha256'] == expected)
    current = qualification.get('current_source', {})
    pins = {'projectm_revision': pin.REVISION, 'source_archive_sha256': pin.SOURCES[0][3],
            'strict_patch_sha256': pin.PATCH_SHA256, 'strict_source_sha256': sanitizer['strict_tree_sha256'],
            'sanitizer_manifest_sha256': sha(ROOT / 'tests/patches/projectm-4.1.8-no-pvr.json')}
    platforms = obligations.get('platforms', [])
    replacement = projectm.get('replacement_verification', {})
    source_verified = (qualification.get('schema_version') == 2 and isinstance(current, dict) and
        set(platforms) == {'windows', 'android'} and all(current.get(key) == value for key, value in pins.items()) and
        all(isinstance(current.get(platform), dict) and isinstance(replacement.get(platform), dict) and
            current[platform].get('rebuild_replacement_verified') is True and
            replacement[platform].get('verified') is True and
            replacement[platform].get('source_pins_match') is True for platform in platforms) and
        material(recorded, sha(qualification_path)) and material(projectm.get('source_material'), pin.SOURCES[0][3]) and
        material(projectm.get('patch'), pin.PATCH_SHA256) and
        material(projectm.get('source_sanitizer_provenance'), pins['sanitizer_manifest_sha256']))
    ffmpeg_path = audit / 'source/materials/ffmpeg/QUALIFIED.json'
    ffmpeg_verified = ffmpeg_path.is_file() and material(ffmpeg.get('qualification'), sha(ROOT / 'vendor/ffmpeg/QUALIFIED.json'))
    if ffmpeg_verified:
        ffmpeg_record = json.loads(ffmpeg_path.read_text(encoding='utf8'))
        ffmpeg_verified = material(ffmpeg.get('source_material'), ffmpeg_record.get('selected_source_package_sha256'))
    blocks = list(obligations['blockers'])
    if not source_verified or not ffmpeg_verified:
        blocks.append({'code': 'source-evidence-incomplete', 'component': 'source-companion',
                       'detail': 'Audited source materials or current replacement evidence are incomplete or changed'})
    complete = not blocks
    return {'qualification': 'qualified' if complete else 'partial',
            'applicationLicense': APPLICATION_LICENSE,
            'applicationSourceRequired': APPLICATION_ARCHIVE,
            'sourceCompleteness': 'complete-audited-scope' if complete else 'incomplete',
            'qualificationScope': 'Audited corresponding dependency sources, notices, artifact integrity and bounded library replacement',
            'publication': 'not-published', 'acceptance': 'awaiting-owner-acceptance',
            'blockers': blocks, 'unrunAcceptanceLimits': ACCEPTANCE_LIMITS[:]}


def source_companion(artifacts, audit, ver, staged_sbom_path=None):
    assessment = release_assessment(audit)
    companion = artifacts / 'source-companion'
    projectm = ROOT / 'build/projectm-4.1.8/install/share/source/projectM'
    copy_tree(projectm, companion)
    # Fresh, explicitly selected material; never package the private repository.
    selected = ['tests/setup_visualization_backend.py', 'tests/setup-visualization-backend.ps1',
                'tests/setup_android_visualization_backend.py', 'tests/setup-android-visualization-backend.ps1',
                'tests/projectm_no_pvr.py', 'tests/patches/projectm-4.1.8-no-pvr.json',
                'tests/patches/README.md', 'tests/patches/projectm-4.1.8-strict-shader-errors.patch',
                'tests/patches/projectm-4.1.8-strict-shader-errors.json',
                'tools/replace_android_projectm.py', 'docs/release-source-relinking.md', 'docs/release-licenses.md',
                'docs/projectm-vendored-sources.md', 'docs/ffmpeg-source-build.md',
                'docs/windows-crt-redistribution.md', 'docs/release-validation.md', 'docs/privacy.md', 'licenses/README.md',
                'licenses/Microsoft-Visual-Cpp-Runtime-2015-2022.txt', 'licenses/windows-crt-provenance.json',
                'android/app/src/main/cpp/android_visualization.cpp', 'android/app/src/main/cpp/CMakeLists.txt',
                'android/app/src/main/cpp/community_pcm.h',
                'windows/runner/visualization_renderer.cpp', 'windows/runner/visualization_ipc.h',
                'native/audio_engine/tests/fixtures/tone.wav',
                'assets/visualizations/presets/CrossAmp - audio chroma.milk', 'LICENSE', ARTWORK_PATH]
    for name in selected:
        copy_file(ROOT / name, companion / name)
    copy_tree(ROOT / 'tests/user-projectm-replacement', companion / 'tests/user-projectm-replacement')
    copy_tree(ROOT / 'assets/visualizations/licenses', companion / 'assets/visualizations/licenses')
    copy_file(ROOT / 'assets/visualizations/NOTICE.md', companion / 'assets/visualizations/NOTICE.md')
    copy_tree(audit / 'source', companion / 'source')
    copy_tree(audit / 'notices', companion / 'notices')
    for name in ['source-obligations.json', 'sbom.spdx.json', 'THIRD_PARTY_NOTICES.txt']:
        copy_file(audit / name, companion / name)
    if staged_sbom_path:
        copy_file(staged_sbom_path, companion / 'staged-package.spdx.json')
    ffmpeg_complete = (audit / 'source/materials/ffmpeg/QUALIFIED.json').is_file()
    ffmpeg_statement = ('The selected CrossAmp FFmpeg source/runtime/build ZIP is included under source/materials/ffmpeg/.\n'
                        if ffmpeg_complete else 'Exact FFmpeg corresponding source remains incomplete.\n')
    (companion / 'README.txt').write_text(
        'CrossAmp ' + ver + ' source companion — ' + assessment['sourceCompleteness'] + '.\n'
        f'Application code is {APPLICATION_LICENSE}. This audit companion includes only selected files.\n'
        f'Supply matching {APPLICATION_ARCHIVE} separately with any binary release.\n'
        'Unpublished release candidate; final owner acceptance/publication is separate.\n'
        'Contains the verified clean no-PVR projectM archive, GLEW archive, strict patch,\n'
        'sanitizer/origin-hash provenance, Windows/Android recipes,\n'
        'bridge source, copied notices and checksum-verified Symphonia/MPL .crate archives.\n'
        'Run the projectM scripts from this extracted directory. See docs/release-source-relinking.md.\n'
        'For FFmpeg, extract source/materials/ffmpeg/ffmpeg-source.zip into a separate folder\n'
        'and follow its own README.txt and tools/build_ffmpeg_source.py entrypoint there.\n'
        + ffmpeg_statement +
        'This is not a complete licence-compliance certificate. Historical Gyan binaries\n'
        'are not covered by the separately source-built candidate. The old PVR code/archive\n'
        'is excluded. Current Windows and Android source/replacement evidence is recorded\n'
        'in tests/user-projectm-replacement/qualification.json. CRT origin/terms\n'
        'for new staging are documented in docs/windows-crt-redistribution.md.\n', encoding='utf8')
    verify_projectm_materials(companion)
    write_json(companion / 'SOURCE_ASSESSMENT.json', assessment)
    write_json(companion / 'SOURCE_HASHES.json', {p.relative_to(companion).as_posix(): sha(p)
               for p in sorted(companion.rglob('*')) if p.is_file()})
    output = artifacts / f'CrossAmp-{ver}-source-companion.zip'
    zip_tree(companion, output)
    return output


def nsis_quote(value):
    if '\n' in value or '\r' in value or '"' in value:
        raise RuntimeError('Unsafe installer path')
    return value.replace('$', '$$')


PROJECTM_NOTICES = ('data/visualizations', 'data/projectM', 'data/projectM-source/assets/visualizations')


def stage_projectm_materials(staging):
    # The dependency cache can contain notices from a previous checkout.
    cache = ROOT / 'build/projectm-4.1.8/install/share/source/projectM'
    for folder in ('build', 'tests'):
        copy_tree(cache / folder, staging / 'data/projectM-source' / folder)
    assets = ROOT / 'assets/visualizations'
    for prefix in PROJECTM_NOTICES:
        copy_tree(assets / 'licenses', staging / prefix / 'licenses')
        copy_file(assets / 'NOTICE.md', staging / prefix / 'NOTICE.md')
    for base in (staging, staging / 'data/projectM-source'):
        copy_file(ROOT / ARTWORK_PATH, base / ARTWORK_PATH)


def verify_projectm_notices(archive):
    assets = ROOT / 'assets/visualizations'
    expected = {'NOTICE.md': (assets / 'NOTICE.md').read_bytes()}
    expected.update({path.relative_to(assets).as_posix(): path.read_bytes()
                     for path in (assets / 'licenses').rglob('*') if path.is_file()})
    for path in (ARTWORK_PATH, 'data/projectM-source/' + ARTWORK_PATH):
        if archive.read(path) != (ROOT / ARTWORK_PATH).read_bytes():
            raise RuntimeError('Unexpected projectM artwork notice in ' + path)
    for prefix in PROJECTM_NOTICES:
        actual = {name[len(prefix) + 1:]: archive.read(name) for name in archive.namelist()
                  if name == prefix + '/NOTICE.md' or name.startswith(prefix + '/licenses/')}
        if actual != expected:
            raise RuntimeError('Unexpected projectM notices in ' + prefix)


def stage_windows(staging, audit):
    release = ROOT / 'build/windows/x64/runner/Release'
    verify_windows_projectm(release)
    pin = json.loads((ROOT / 'tools/ffmpeg/qualified-build.json').read_text())
    if sha(release / 'ffmpeg.exe') != pin['binary_sha256']:
        raise RuntimeError('Windows Release still contains a historical FFmpeg; rebuild before packaging the new source-built dependency')
    vendor = ROOT / 'vendor/ffmpeg'
    built_materials = release / 'data/ffmpeg'
    expected_materials = [vendor / name for name in ['LICENSE.txt', 'README.txt', 'BUILD.json',
                          'QUALIFIED.json', 'ffmpeg-source.zip']]
    expected_materials += sorted(p for p in (vendor / 'notices').rglob('*') if p.is_file())
    for origin in expected_materials:
        packaged = built_materials / origin.relative_to(vendor)
        if not packaged.is_file() or sha(packaged) != sha(origin):
            raise RuntimeError('Built FFmpeg source/notice material differs from the selected dependency: ' + origin.name)
    required = ['cross_amp.exe', 'flutter_windows.dll', 'rust_lib_cross_amp.dll',
                'crossamp_visualizer.exe', 'projectM-4.dll', 'glew32.dll', 'ffmpeg.exe', 'data/app.so']
    for name in required:
        if not (release / name).is_file():
            raise RuntimeError('Incomplete Windows Release output: ' + name)
    for path in sorted(release.rglob('*')):
        if not path.is_file():
            continue
        rel = path.relative_to(release)
        if (rel.parts[:2] in {('data', 'projectM-source'), ('data', 'projectM')} or
                rel.parts[:3] in {('data', 'visualizations', 'licenses'), ('data', 'visualizations', 'NOTICE.md')}):
            continue  # Stage projectM notices and sources explicitly.
        copy_file(path, staging / rel)
    copy_file(ROOT / 'LICENSE', staging / 'LICENSE.txt')
    copy_file(audit / 'THIRD_PARTY_NOTICES.txt', staging / 'THIRD_PARTY_NOTICES.txt')
    shutil.copytree(audit / 'notices', staging / 'licenses', dirs_exist_ok=True)
    stage_projectm_materials(staging)
    verify_projectm_materials(staging / 'data/projectM-source')
    for name in ['privacy.md', 'release-licenses.md', 'release-source-relinking.md']:
        copy_file(ROOT / 'docs' / name, staging / 'legal' / name)
    # Use the compiler's own release REDIST, never debug/System32 DLLs.
    crt, crt_hashes = windows_crt.discover(ROOT)
    provenance, runtime_terms = windows_crt.terms(ROOT)
    for name in crt_hashes:
        copy_file(crt / name, staging / name)
    terms_name = 'licenses/' + runtime_terms.name
    copy_file(runtime_terms, staging / terms_name)
    copy_file(ROOT / 'licenses/windows-crt-provenance.json', staging / 'legal/windows-crt-provenance.json')
    agreement = (f'CrossAmp application code: CrossAmp Code License 2.0 ({APPLICATION_LICENSE}, LICENSE.txt).\n'
                 f'Obtain its source in {APPLICATION_ARCHIVE} alongside this release.\n'
                 'See licenses/crossamp/CrossAmp-artwork.txt for the separate artwork terms.\n'
                 'Third-party libraries retain their own licences and replacement rights.\n\n'
                 'The following Microsoft terms apply only to the VC runtime DLLs\n'
                 'listed in VC_RUNTIME.json. By installing or using those DLLs,\n'
                 'you agree to these terms. They do not restrict modification or\n'
                 'reverse engineering of CrossAmp or its LGPL libraries.\n\n' + runtime_terms.read_text(encoding='utf8'))
    (staging / 'RUNTIME_USE_TERMS.txt').write_text(agreement, encoding='utf8')
    write_json(staging / 'VC_RUNTIME.json', {'source': 'Visual Studio 2022 REDIST x64',
               'version': crt.parent.parent.name, 'sha256': crt_hashes,
               'terms': provenance['runtime_terms_url'], 'redist_list': provenance['redist_list_url'],
               'owner_use': provenance['owner_use'], 'notice_sha256': {
                   name: sha(staging / name) for name in [terms_name,
                       'legal/windows-crt-provenance.json', 'RUNTIME_USE_TERMS.txt']}})
    windows_crt.verify_staged(staging)
    return {name: sha(staging / name) for name in required}


def staged_sbom(staging, audit, ver):
    # Dependency metadata covers resolved application/build graphs; supplement
    # it with every final Windows staged file, including injected release CRT.
    sbom = json.loads((audit / 'sbom.spdx.json').read_text(encoding='utf8'))
    sbom['name'] = 'CrossAmp ' + ver + ' dependency metadata and final Windows staging'
    sbom['documentNamespace'] = uuid.uuid4().urn
    sbom['creationInfo']['comment'] = 'Original build artifact inventory plus explicitly named final Windows staging files; source assessment and owner acceptance are recorded separately.'
    crt = json.loads((staging / 'VC_RUNTIME.json').read_text())
    crt_id = 'SPDXRef-microsoft-vc143-crt'
    crt_package = next(p for p in sbom['packages'] if p['SPDXID'] == crt_id)
    crt_package.update({'versionInfo': crt['version'], 'supplier': 'Organization: Microsoft Corporation',
        'copyrightText': 'Microsoft Corporation', 'comment': 'Unmodified release files from the build compiler installation; owner individual-use context and complete runtime terms recorded in VC_RUNTIME.json.'})
    for i, path in enumerate(sorted(staging.rglob('*'))):
        if not path.is_file():
            continue
        ident = 'SPDXRef-staged-windows-file-' + str(i)
        sbom['files'].append({'SPDXID': ident, 'fileName': './staged-windows/' + path.relative_to(staging).as_posix(),
            'checksums': [{'algorithm': 'SHA256', 'checksumValue': sha(path)}],
            'licenseConcluded': 'NOASSERTION', 'copyrightText': 'NOASSERTION'})
        sbom['relationships'].append({'spdxElementId': crt_id if path.name in crt['sha256'] else 'SPDXRef-DOCUMENT',
            'relationshipType': 'CONTAINS', 'relatedSpdxElement': ident})
    write_json(OUT / 'staged-package.spdx.json', sbom)
    copy_file(OUT / 'staged-package.spdx.json', staging / 'STAGED_SBOM.spdx.json')


def make_installer(staging, artifacts, ver):
    nsis = ROOT / 'build/tools/nsis-3.13'
    archive = ROOT / 'build/tools/nsis-master.zip'
    if not archive.is_file() or sha(archive) != NSIS_SHA:
        raise RuntimeError('Pinned official portable NSIS archive unavailable; run tools/setup-release-tools.ps1')
    install, uninstall = [], []
    directories = set()
    for path in sorted(staging.rglob('*')):
        if not path.is_file():
            continue
        rel = path.relative_to(staging)
        directory = rel.parent.as_posix().replace('/', '\\')
        target = rel.as_posix().replace('/', '\\')
        install += ['SetOutPath "$INSTDIR' + ('' if directory == '.' else '\\' + nsis_quote(directory)) + '"',
                    'File "' + nsis_quote(str(path)) + '"']
        uninstall.append('Delete "$INSTDIR\\' + nsis_quote(target) + '"')
        directories.update(rel.parents)
    for directory in sorted(directories, key=lambda p: len(p.parts), reverse=True):
        if directory != Path('.'):
            uninstall.append('RMDir "$INSTDIR\\' + nsis_quote(str(directory)) + '"')
    install_path, uninstall_path = OUT / 'install-files.nsh', OUT / 'uninstall-files.nsh'
    install_path.write_text('\n'.join(install), encoding='utf8')
    uninstall_path.write_text('\n'.join(uninstall), encoding='utf8')
    output = artifacts / f'CrossAmp-{ver}-windows-x64-setup.exe'
    args = [nsis / 'makensis.exe', '/V2', '/WX', '/DVERSION=' + ver,
            '/DSTAGE=' + str(staging), '/DOUTPUT=' + str(output),
            '/DINSTALL_FILES=' + str(install_path), '/DUNINSTALL_FILES=' + str(uninstall_path)]
    icon = ROOT / 'windows/runner/resources/app_icon.ico'
    args += ['/DBRAND_ICON=' + str(icon), ROOT / 'tools/windows-installer.nsi']
    subprocess.run([str(x) for x in args], check=True, cwd=ROOT)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--publishable', action='store_true')
    parser.add_argument('--record-build', action='store_true')
    parser.add_argument('--source-only', action='store_true', help='Assemble a source companion without changing app/website artifacts')
    parser.add_argument('--audit', type=Path)
    parser.add_argument('--source-output', type=Path)
    args = parser.parse_args()
    if args.source_only:
        if args.publishable or args.record_build or not args.audit or not args.source_output:
            parser.error('--source-only requires --audit and --source-output and cannot publish/record an app build')
        output = args.source_output.absolute()
        if any(p.is_symlink() or p.is_junction() for p in [output, *output.parents]):
            raise RuntimeError('Source output may not traverse links/junctions')
        output.mkdir(parents=True, exist_ok=False)
        source = source_companion(output, args.audit, version())
        write_json(output / 'source-package.json', {**release_assessment(args.audit),
                   'sourceCommit': run(['git', 'rev-parse', 'HEAD']),
                   'workingTreeDirty': bool(run(['git', 'status', '--porcelain'])),
                   'file': source.name, 'bytes': source.stat().st_size, 'sha256': sha(source)})
        print('Source companion assembled; no application build, frozen artifact or website output changed.')
        return
    if args.audit or args.source_output:
        parser.error('--audit and --source-output are for --source-only')
    if args.publishable:
        raise RuntimeError('Explicit final owner acceptance and publication decision are required; this tool prepares unpublished candidates only')
    ver = version()
    require_new_release(ver)
    OUT.mkdir(parents=True, exist_ok=True)
    receipt_file = OUT / 'build-receipt.json'
    artifact_inputs = [ROOT / 'build/windows/x64/runner/Release/data/app.so',
                       ROOT / 'build/app/outputs/flutter-apk/app-release.apk']
    projectm_dependencies = {
        'windows': verify_windows_projectm(ROOT / 'build/windows/x64/runner/Release'),
        'android': verify_android_projectm(artifact_inputs[1])}
    if args.record_build:
        if run(['git', 'status', '--porcelain', '--', *BUILD_INPUTS]):
            raise RuntimeError('Commit reviewed application inputs before a frozen build receipt')
        write_json(receipt_file, {'version': ver, 'sourceCommit': run(['git', 'rev-parse', 'HEAD']),
                   'sourceDigest': source_digest(), 'entrypoint': 'lib/main.dart',
                   'projectmDependencies': projectm_dependencies,
                   'files': {p.relative_to(ROOT).as_posix(): sha(p) for p in
                       [*sorted((ROOT / 'build/windows/x64/runner/Release').rglob('*')), artifact_inputs[1]]
                       if p.is_file() and 'projectM-source' not in p.parts}})
        print('Ordinary build receipt recorded; functional acceptance remains separate.')
        return
    receipt = json.loads(receipt_file.read_text())
    if receipt.get('projectmDependencies') != projectm_dependencies:
        raise RuntimeError('projectM dependency bindings changed since the frozen build receipt')
    if receipt['version'] != ver or receipt['sourceDigest'] != source_digest():
        raise RuntimeError('Application inputs changed since the frozen ordinary build')
    current_files = {p.relative_to(ROOT).as_posix() for p in
        [*sorted((ROOT / 'build/windows/x64/runner/Release').rglob('*')), artifact_inputs[1]]
        if p.is_file() and 'projectM-source' not in p.parts}
    if current_files != set(receipt['files']):
        raise RuntimeError('Build output file set changed since receipt; refuse unrecorded files')
    for name, expected in receipt['files'].items():
        if sha(ROOT / name) != expected:
            raise RuntimeError('Build artifact changed since receipt: ' + name)
    audit = OUT / 'audit'
    if not (audit / 'THIRD_PARTY_NOTICES.txt').is_file():
        raise RuntimeError('Run tools/release_inventory.py before packaging')
    assessment = release_assessment(audit)
    if ((audit / 'notices/crossamp/LICENSE').read_bytes() != application_license(ROOT) or
            (audit / 'notices/crossamp/CrossAmp-artwork.txt').read_bytes() != checked_license(ROOT, ARTWORK_PATH)):
        raise RuntimeError('Application licence audit is stale; rerun tools/release_inventory.py')
    run_id = uuid.uuid4().hex
    staging = OUT / 'staging' / run_id / 'CrossAmp'
    artifacts = OUT / 'artifacts' / run_id
    artifacts.mkdir(parents=True)
    hashes = stage_windows(staging, audit)
    staged_sbom(staging, audit, ver)
    windows = artifacts / f'CrossAmp-{ver}-windows-x64-portable.zip'
    zip_tree(staging, windows)
    installer = make_installer(staging, artifacts, ver)
    apk = artifacts / f'CrossAmp-{ver}-android-arm64.apk'
    copy_file(artifact_inputs[1], apk)
    source = source_companion(artifacts, audit, ver, OUT / 'staged-package.spdx.json')
    notices = artifacts / f'CrossAmp-{ver}-third-party-notices.zip'
    notice_tree = artifacts / 'notice-companion'
    copy_tree(audit / 'notices', notice_tree / 'notices')
    for name in ['THIRD_PARTY_NOTICES.txt', 'sbom.spdx.json', 'source-obligations.json']:
        copy_file(audit / name, notice_tree / name)
    copy_file(OUT / 'staged-package.spdx.json', notice_tree / 'staged-package.spdx.json')
    zip_tree(notice_tree, notices)
    entries = [{'kind': kind, 'platform': platform, 'filename': p.name,
                'bytes': p.stat().st_size, 'sha256': sha(p), 'path': p.relative_to(ROOT).as_posix()}
               for kind, platform, p in [('portable', 'windows-x64', windows),
                                        ('installer', 'windows-x64', installer), ('apk', 'android-arm64', apk),
                                        ('source-companion', 'all', source), ('notices', 'all', notices)]]
    manifest = {'schemaVersion': 1, 'version': ver, **assessment,
                'sourceCommit': receipt['sourceCommit'],
                'packagingCommit': run(['git', 'rev-parse', 'HEAD']),
                'sourceDigest': receipt['sourceDigest'], 'windowsRuntimeHashes': hashes,
                'stagingPath': staging.relative_to(ROOT).as_posix(),
                'artifacts': entries,
                'windowsCrtRedistribution': 'Unmodified compiler REDIST files and complete runtime terms verified in VC_RUNTIME.json'}
    write_json(OUT / 'release-manifest.json', manifest)
    # Stage website downloads only after signature verification and source
    # selection. The private companion and aggregate inventory never belong there.
    print(json.dumps(manifest, indent=2))


if __name__ == '__main__':
    main()
