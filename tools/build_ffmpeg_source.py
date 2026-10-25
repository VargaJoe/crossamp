"""Prepare/build a separate source-pinned Windows audio decoder; never replace vendor/.

Python 3.12+, Docker with the locked Linux/amd64 image, no Python dependencies.
The extracted source companion supports the same command with --offline.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import urllib.request
import zipfile

RECIPE = Path(__file__).resolve().parent / 'ffmpeg'
LOCK = json.loads((RECIPE / 'source-lock.json').read_text())


def sha(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(chunk)
    return value.hexdigest()


def write_json(path, value):
    path.write_bytes((json.dumps(value, indent=2) + '\n').encode('utf8'))


def prepare(destination, offline):
    inputs = destination / 'inputs'
    inputs.mkdir(parents=True, exist_ok=True)
    bundled = RECIPE / 'inputs'
    for item in LOCK['files']:
        target = inputs / item['file']
        if not target.exists():
            if (bundled / item['file']).is_file():
                shutil.copyfile(bundled / item['file'], target)
            elif offline:
                raise RuntimeError('Missing offline source: ' + item['file'])
            else:
                partial = target.with_suffix(target.suffix + '.download')
                urllib.request.urlretrieve(item['url'], partial)
                if sha(partial) != item['sha256']:
                    raise RuntimeError('Downloaded source hash mismatch: ' + item['file'])
                partial.rename(target)
        if sha(target) != item['sha256']:
            raise RuntimeError('Source hash mismatch: ' + item['file'])
    # Docker executes an LF-only script even from a Windows checkout.
    (destination / 'build-source.sh').write_bytes((RECIPE / 'build-source.sh').read_bytes().replace(b'\r\n', b'\n'))
    write_json(destination / 'source-lock.json', LOCK)
    return inputs


def build(destination, inputs, jobs):
    output = destination / 'build'
    output.mkdir(exist_ok=False)  # no stale executable/build evidence may be reused
    command = ['docker', 'run', '--rm', '--pull=never', '--network=none',
               '--platform=linux/amd64', '--cpus=' + str(jobs), '--memory=2g',
               '--cap-drop=ALL', '--security-opt=no-new-privileges', '--read-only',
               '--tmpfs', '/tmp:exec,size=1073741824',
               '--mount', f'type=bind,source={inputs},target=/inputs,readonly',
               '--mount', f'type=bind,source={destination / "build-source.sh"},target=/recipe.sh,readonly',
               '--mount', f'type=bind,source={output},target=/out',
               '--env', f'JOBS={jobs}', '--entrypoint', '/bin/sh', LOCK['toolchain_image'], '/recipe.sh']
    with (destination / 'docker-build.log').open('w', encoding='utf8') as log:
        result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT)
    if result.returncode:
        raise RuntimeError('FFmpeg build failed; inspect docker-build.log and build/evidence/')
    runtime_notices(inputs, output / 'notices')
    collect(destination, output)
    return output


def collect(destination, output):
    """Inspect actual Windows output; also usable after a failed post-build check."""
    binary = output / 'ffmpeg.exe'
    for flag, name in [('-version', 'version'), ('-buildconf', 'buildconf'), ('-L', 'license'),
                       ('-decoders', 'decoders'), ('-demuxers', 'demuxers'), ('-protocols', 'protocols')]:
        result = subprocess.run([str(binary), '-hide_banner', flag], capture_output=True, check=True)
        (output / 'evidence' / (name + '.txt')).write_bytes(result.stdout + result.stderr)
    # No third-party codec/TLS libraries; the PE may import Windows system DLLs only.
    pe = (output / 'evidence/pe-headers.txt').read_text()
    imports = sorted(line.split('DLL Name:', 1)[1].strip() for line in pe.splitlines() if 'DLL Name:' in line)
    permitted = {'kernel32.dll', 'shell32.dll', 'advapi32.dll', 'ws2_32.dll', 'bcrypt.dll', 'msvcrt.dll', 'ucrtbase.dll'}
    if not imports or any(x.lower() not in permitted and not x.lower().startswith('api-ms-win-crt-') for x in imports):
        raise RuntimeError('Unexpected runtime DLL import: ' + ', '.join(imports))
    config = (output / 'evidence/config.h').read_text()
    for name in ['GPL', 'VERSION3', 'NONFREE']:
        if f'#define CONFIG_{name} 0' not in config:
            raise RuntimeError('Unexpected licence configuration: ' + name)
    if '#define HAVE_PTHREADS 0' not in config:
        raise RuntimeError('Unexpected external pthread runtime')
    write_json(output / 'BUILD.json', {'schema_version': 1, 'candidate': LOCK['candidate'],
               'binary_sha256': sha(binary), 'source_lock_sha256': sha(destination / 'source-lock.json'),
               'build_script_sha256': sha(destination / 'build-source.sh'), 'toolchain_image': LOCK['toolchain_image'],
               'patches': [], 'external_codec_libraries': [], 'pe_imports': imports,
               'qualification': 'source build only; remote PCM acceptance is separate',
               'files': {p.relative_to(output).as_posix(): sha(p) for p in sorted(output.rglob('*'))
                         if p.is_file() and p.name != 'BUILD.json'}})


def runtime_notices(inputs, notices):
    """Retain the runtime-specific grants for statically linked programs."""
    with tarfile.open(inputs / 'mingw-w64-2be9e0f.tar.gz') as archive:
        for member in archive.getmembers():
            if member.isfile() and member.name.endswith(('/COPYING', '/COPYING.MinGW-w64/COPYING.MinGW-w64.txt',
                    '/COPYING.MinGW-w64-runtime/COPYING.MinGW-w64-runtime.txt')):
                relative = member.name.split('/', 1)[1].replace('/', '_')
                (notices / ('mingw-' + relative)).write_bytes(archive.extractfile(member).read())
    with tarfile.open(inputs / 'compiler-rt-20.1.0.src.tar.xz') as archive:
        for member in archive.getmembers():
            if member.isfile() and member.name.endswith('/LICENSE.TXT'):
                relative = member.name.split('/', 1)[1].replace('/', '_')
                (notices / ('compiler-rt-' + relative)).write_bytes(archive.extractfile(member).read())


def package(destination, inputs, output):
    source = destination / 'source-companion'
    source.mkdir(exist_ok=False)
    (source / 'tools').mkdir()
    shutil.copyfile(Path(__file__), source / 'tools/build_ffmpeg_source.py')
    (source / 'tools/ffmpeg').mkdir()
    shutil.copyfile(destination / 'source-lock.json', source / 'tools/ffmpeg/source-lock.json')
    shutil.copyfile(destination / 'build-source.sh', source / 'tools/ffmpeg/build-source.sh')
    shutil.copytree(inputs, source / 'tools/ffmpeg/inputs')
    shutil.copytree(output / 'notices', source / 'notices')
    shutil.copytree(output / 'evidence', source / 'build-evidence')
    shutil.copyfile(output / 'BUILD.json', source / 'BUILD.json')
    (source / 'README.txt').write_text(
        'FFmpeg 7.1.1 CrossAmp audio candidate; LGPL-2.1-or-later. No FFmpeg source patches.\n'
        'This is a separate candidate, not the source of the historical Gyan executable.\n'
        'Complete FFmpeg, mingw-w64 runtime and compiler-rt sources plus toolchain build scripts\n'
        'are in tools/ffmpeg/inputs. Full upstream notices remain in the archives and notices/.\n'
        'Build tools: Python 3.12+, Docker Desktop (Linux containers, amd64), 2 GiB RAM.\n'
        'First fetch the exact general-purpose compiler environment:\n  docker pull ' + LOCK['toolchain_image'] + '\n'
        'Then, from this extracted directory, with a NEW output directory:\n'
        '  python tools/build_ffmpeg_source.py --output build/rebuild --offline --build --package\n'
        'The build runs without network and writes only to its selected output.\n'
        'Rebuild output need not be byte-identical with a different toolchain.\n'
        'The CLI decodes audio to f32le for CrossAmp; video/encoding/TLS clients are excluded.\n'
        'CrossAmp performs HTTPS/redirect/ICY/HLS network validation in its Rust transport.\n'
        'The build receipt and config files describe the exact enabled codecs and demuxers.\n'
        'No executable, private key, private media or host-specific receipt is in this source ZIP.\n', encoding='utf8')
    write_json(source / 'SOURCE_HASHES.json', {p.relative_to(source).as_posix(): sha(p)
               for p in sorted(source.rglob('*')) if p.is_file()})
    target = destination / (LOCK['candidate'] + '-source.zip')
    with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for path in sorted(source.rglob('*')):
            if path.is_file():
                info = zipfile.ZipInfo(path.relative_to(source).as_posix(), (2026, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = 0o100644 << 16
                archive.writestr(info, path.read_bytes())
    return {'file': target.name, 'sha256': sha(target), 'bytes': target.stat().st_size}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--offline', action='store_true')
    parser.add_argument('--build', action='store_true')
    parser.add_argument('--package', action='store_true')
    parser.add_argument('--jobs', type=int, choices=range(1, 5), default=2)
    args = parser.parse_args()
    destination = args.output.absolute()
    if any(p.is_symlink() or p.is_junction() for p in [destination, *destination.parents]):
        raise RuntimeError('Output may not traverse links/junctions')
    if destination.exists() and any(p.is_symlink() or p.is_junction() for p in destination.rglob('*')):
        raise RuntimeError('Output descendants may not be links/junctions')
    if args.package and not args.build:
        parser.error('--package requires --build')
    destination.mkdir(parents=True, exist_ok=True)
    inputs = prepare(destination, args.offline)
    result = {'source_lock_sha256': sha(destination / 'source-lock.json')}
    if args.build:
        output = build(destination, inputs, args.jobs)
        result['binary_sha256'] = sha(output / 'ffmpeg.exe')
        if args.package:
            result['source_package'] = package(destination, inputs, output)
    write_json(destination / 'result.json', result)
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
