"""Stage complete local packages from ordinary Release outputs; never publish.

Run from the workspace root after tools/build-release.ps1. Public readiness is
deliberately distinct from package integrity. Unknown licence/device gates stay
blocked in the generated manifest, and --publishable refuses partial packages.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import zipfile
from datetime import datetime, timezone
import windows_crt

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / 'build/release-readiness'
NSIS_SHA = 'ba63dffc4410ee89193e1cb5a41989991bd77c61068da17e3156d136b7b0b3d8'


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
    names = run(['git', 'ls-files', '--', 'lib', 'native', 'android', 'windows', 'assets',
                 'pubspec.yaml', 'pubspec.lock']).splitlines()
    digest = hashlib.sha256()
    for name in sorted(names):
        path = ROOT / name
        if path.is_file():
            digest.update(name.encode() + b'\0' + bytes.fromhex(sha(path)))
    for name in ['assets/release-notices/THIRD_PARTY_NOTICES.txt', 'assets/release-notices/LICENSE_TEXTS.txt']:
        path = ROOT / name
        digest.update(name.encode() + b'\0' + bytes.fromhex(sha(path)))
    return digest.hexdigest()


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


def source_companion(artifacts, audit, ver, staged_sbom_path=None):
    companion = artifacts / 'source-companion'
    projectm = ROOT / 'build/projectm-4.1.8/install/share/source/projectM'
    copy_tree(projectm, companion)
    # Fresh, explicitly selected material; never package the private repository.
    selected = ['tests/setup_android_visualization_backend.py', 'tests/setup-android-visualization-backend.ps1',
                'tools/replace_android_projectm.py', 'docs/release-source-relinking.md', 'docs/release-licenses.md',
                'docs/projectm-vendored-sources.md', 'docs/ffmpeg-source-build.md',
                'docs/windows-crt-redistribution.md', 'docs/release-validation.md', 'docs/privacy.md', 'licenses/README.md',
                'licenses/Microsoft-Visual-Cpp-Runtime-2015-2022.txt', 'licenses/windows-crt-provenance.json',
                'android/app/src/main/cpp/android_visualization.cpp', 'android/app/src/main/cpp/CMakeLists.txt',
                'android/app/src/main/cpp/community_pcm.h',
                'windows/runner/visualization_renderer.cpp', 'windows/runner/visualization_ipc.h',
                'native/audio_engine/tests/fixtures/tone.wav',
                'assets/visualizations/presets/CrossAmp - audio chroma.milk', 'LICENSE']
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
        'CrossAmp ' + ver + ' source companion — PARTIAL, local preparation only.\n'
        'Contains pinned projectM/GLEW source archives, strict patch, Windows/Android recipes,\n'
        'bridge source, copied notices and checksum-verified Symphonia/MPL .crate archives.\n'
        'Run the projectM scripts from this extracted directory. See docs/release-source-relinking.md.\n'
        'For FFmpeg, extract source/materials/ffmpeg/ffmpeg-source.zip into a separate folder\n'
        'and follow its own README.txt and tools/build_ffmpeg_source.py entrypoint there.\n'
        + ffmpeg_statement +
        'This is not a complete licence-compliance certificate. Historical Gyan binaries\n'
        'are not covered by the separately source-built candidate. PowerVR provenance,\n'
        'remaining modified-library runtime acceptance remain separate. CRT origin/terms\n'
        'for new staging are documented in docs/windows-crt-redistribution.md.\n', encoding='utf8')
    write_json(companion / 'SOURCE_HASHES.json', {p.relative_to(companion).as_posix(): sha(p)
               for p in sorted(companion.rglob('*')) if p.is_file()})
    output = artifacts / f'CrossAmp-{ver}-source-companion-partial.zip'
    zip_tree(companion, output)
    return output


def nsis_quote(value):
    if '\n' in value or '\r' in value or '"' in value:
        raise RuntimeError('Unsafe installer path')
    return value.replace('$', '$$')


def stage_windows(staging, audit):
    release = ROOT / 'build/windows/x64/runner/Release'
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
        if rel.parts[:2] == ('data', 'projectM-source'):
            continue  # Rebuild source staging explicitly; omit stale 4.1.7 leftovers.
        copy_file(path, staging / rel)
    copy_file(ROOT / 'LICENSE', staging / 'LICENSE.txt')
    copy_file(audit / 'THIRD_PARTY_NOTICES.txt', staging / 'THIRD_PARTY_NOTICES.txt')
    shutil.copytree(audit / 'notices', staging / 'licenses', dirs_exist_ok=True)
    copy_tree(ROOT / 'build/projectm-4.1.8/install/share/source/projectM', staging / 'data/projectM-source')
    copy_tree(ROOT / 'assets/visualizations/licenses', staging / 'data/projectM-source/assets/visualizations/licenses')
    copy_file(ROOT / 'assets/visualizations/NOTICE.md', staging / 'data/projectM-source/assets/visualizations/NOTICE.md')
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
    agreement = ('CrossAmp application code: MIT (LICENSE.txt).\n'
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
    sbom['documentNamespace'] = 'https://github.com/VargaJoe/crossamp/spdx/staging/' + __import__('uuid').uuid4().hex
    sbom['creationInfo']['comment'] = 'Original build artifact inventory plus explicitly named final Windows staging files; source/relinking qualification remains partial.'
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
        write_json(output / 'source-package.json', {'qualification': 'partial-source-companion',
                   'publication': 'blocked', 'sourceCommit': run(['git', 'rev-parse', 'HEAD']),
                   'workingTreeDirty': bool(run(['git', 'status', '--porcelain'])),
                   'file': source.name, 'bytes': source.stat().st_size, 'sha256': sha(source)})
        print('Source companion assembled; no application build, frozen artifact or website output changed.')
        return
    if args.audit or args.source_output:
        parser.error('--audit and --source-output are for --source-only')
    OUT.mkdir(parents=True, exist_ok=True)
    ver = version()
    receipt_file = OUT / 'build-receipt.json'
    artifact_inputs = [ROOT / 'build/windows/x64/runner/Release/data/app.so',
                       ROOT / 'build/app/outputs/flutter-apk/app-release.apk']
    if args.record_build:
        if run(['git', 'status', '--porcelain', '--', 'lib', 'native', 'android', 'windows', 'assets', 'pubspec.yaml', 'pubspec.lock']):
            raise RuntimeError('Commit reviewed application inputs before a frozen build receipt')
        write_json(receipt_file, {'version': ver, 'sourceCommit': run(['git', 'rev-parse', 'HEAD']),
                   'sourceDigest': source_digest(), 'entrypoint': 'lib/main.dart',
                   'files': {p.relative_to(ROOT).as_posix(): sha(p) for p in
                       [*sorted((ROOT / 'build/windows/x64/runner/Release').rglob('*')), artifact_inputs[1]]
                       if p.is_file() and 'projectM-source' not in p.parts}})
        print('Ordinary build receipt recorded; functional acceptance remains separate.')
        return
    receipt = json.loads(receipt_file.read_text())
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
    if args.publishable:
        raise RuntimeError('Public release gate is not closed; final device, licence, naming/support/hosting qualification is required')
    run_id = __import__('uuid').uuid4().hex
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
    manifest = {'schemaVersion': 1, 'version': ver, 'qualification': 'partial',
                'publication': 'blocked', 'sourceCommit': receipt['sourceCommit'],
                'packagingCommit': run(['git', 'rev-parse', 'HEAD']),
                'sourceDigest': receipt['sourceDigest'], 'windowsRuntimeHashes': hashes,
                'stagingPath': staging.relative_to(ROOT).as_posix(),
                'artifacts': entries, 'blockers': ['final-device-acceptance', 'projectm-vendored-permission',
                'modified-library-runtime-proof', 'name-rights', 'support-hosting', 'private-key-backup',
                'clean-machine-install', 'Windows-signing-reputation', 'long-reliability-gate'],
                'windowsCrtRedistribution': 'Unmodified compiler REDIST files and complete runtime terms verified in VC_RUNTIME.json'}
    if not (audit / 'source/materials/ffmpeg/QUALIFIED.json').is_file():
        manifest['blockers'].append('FFmpeg-corresponding-source')
    write_json(OUT / 'release-manifest.json', manifest)
    website_entries, supplements = [], []
    for entry in entries:
        copy_file(ROOT / entry['path'], ROOT / 'website/public/downloads' / entry['filename'])
        web_entry = {'status': 'available', 'artifactVerified': True, 'qualification': 'partial',
                     'file': 'downloads/' + entry['filename'], 'filename': entry['filename'],
                     'bytes': entry['bytes'], 'sha256': entry['sha256'],
                     'evidence': {'testedAt': datetime.now(timezone.utc).isoformat(),
                         'summary': {'hu': 'Helyi csomag, ellenőrzött integritással; kiadási kapuk nyitva.',
                                     'en': 'Local package with verified integrity; release gates remain open.'}}}
        if entry['kind'] in ('portable', 'apk'):
            web_entry['platform'] = entry['platform']
            website_entries.append(web_entry)
        else:
            web_entry['kind'] = {'installer': 'windows-installer', 'source-companion': 'corresponding-source',
                                 'notices': 'third-party-notices'}[entry['kind']]
            supplements.append(web_entry)
    write_json(ROOT / 'website/public/release-manifest.json', {'schemaVersion': 1, 'version': ver,
               'channel': 'release-candidate', 'qualification': 'partial',
               'generatedAt': datetime.now(timezone.utc).isoformat(),
               'artifacts': website_entries, 'supplements': supplements})
    print(json.dumps(manifest, indent=2))


if __name__ == '__main__':
    main()
