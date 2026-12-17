"""Install only the separately source-built and qualified Windows FFmpeg candidate."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import zipfile

ROOT = Path(__file__).resolve().parent.parent


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify(build, source, pin, *, installed=False):
    binary = build / 'ffmpeg.exe'
    if sha(binary) != pin['binary_sha256']:
        raise RuntimeError('FFmpeg candidate differs from the qualified binary pin')
    receipt = json.loads((build / 'BUILD.json').read_text())
    if receipt['binary_sha256'] != pin['binary_sha256'] or receipt['toolchain_image'] != pin['toolchain_image']:
        raise RuntimeError('FFmpeg build receipt disagrees with the qualification')
    for name, expected in receipt['files'].items():
        if installed and name.startswith('evidence/'):
            continue  # preserved and hash-verified inside the source ZIP instead
        path = (build / name).resolve()
        if not path.is_relative_to(build.resolve()) or path.is_symlink() or sha(path) != expected:
            raise RuntimeError('FFmpeg build receipt file mismatch: ' + name)
    with zipfile.ZipFile(source) as archive:
        hashes = json.loads(archive.read('SOURCE_HASHES.json'))
        names = archive.namelist()
        if len(names) != len(set(names)) or archive.testzip() or set(names) != set(hashes) | {'SOURCE_HASHES.json'}:
            raise RuntimeError('FFmpeg source package membership/CRC mismatch')
        for name, expected in pin['source_entrypoints'].items():
            if name not in hashes:
                raise RuntimeError('Required source entrypoint missing: ' + name)
            if hashlib.sha256(archive.read(name).replace(b'\r\n', b'\n')).hexdigest() != expected:
                raise RuntimeError('Qualified source entrypoint differs: ' + name)
        for name, expected in hashes.items():
            if name.startswith(('/', '\\')) or '..' in Path(name).parts or '\\' in name or name.lower().endswith(('.exe', '.dll', '.p12', '.jks', '.key', '.pem')):
                raise RuntimeError('Unexpected executable/key/unsafe path in FFmpeg source package')
            if hashlib.sha256(archive.read(name)).hexdigest() != expected:
                raise RuntimeError('FFmpeg source package hash mismatch: ' + name)
        source_receipt = json.loads(archive.read('BUILD.json'))
        if source_receipt['binary_sha256'] != pin['binary_sha256']:
            raise RuntimeError('FFmpeg corresponding source belongs to another executable')
        if hashlib.sha256(archive.read('tools/ffmpeg/source-lock.json')).hexdigest() != receipt['source_lock_sha256']:
            raise RuntimeError('FFmpeg source lock mismatch')
        if receipt['source_lock_sha256'] != pin['source_lock_sha256'] or receipt['build_script_sha256'] != pin['build_script_sha256']:
            raise RuntimeError('FFmpeg source recipe differs from the qualified inputs')
        for field in ['source_lock_sha256', 'build_script_sha256', 'toolchain_image']:
            if source_receipt[field] != receipt[field]:
                raise RuntimeError('Packaged build evidence belongs to a different source recipe')
        for name, expected in source_receipt['files'].items():
            if name == 'ffmpeg.exe':
                if expected != pin['binary_sha256']:
                    raise RuntimeError('Packaged build evidence belongs to a different executable')
                continue
            packaged = name.replace('evidence/', 'build-evidence/', 1) if name.startswith('evidence/') else name
            if hashlib.sha256(archive.read(packaged)).hexdigest() != expected:
                raise RuntimeError('Packaged build evidence hash mismatch: ' + name)
        lock = json.loads(archive.read('tools/ffmpeg/source-lock.json'))
        for item in lock['files']:
            data = archive.read('tools/ffmpeg/inputs/' + item['file'])
            if hashlib.sha256(data).hexdigest() != item['sha256']:
                raise RuntimeError('FFmpeg corresponding-source input mismatch')
        if hashlib.sha256(archive.read('tools/ffmpeg/build-source.sh').replace(b'\r\n', b'\n')).hexdigest() != pin['build_script_sha256']:
            raise RuntimeError('FFmpeg corresponding-source build command mismatch')
        required = 'notices/mingw-COPYING.MinGW-w64-runtime_COPYING.MinGW-w64-runtime.txt'
        if required not in hashes:
            raise RuntimeError('Static MinGW runtime notice missing')
    return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir', type=Path, default=ROOT / 'build/ffmpeg-source/build')
    parser.add_argument('--source-package', type=Path)
    args = parser.parse_args()
    build = args.build_dir.resolve()
    source = args.source_package or build.parent / 'ffmpeg-7.1.1-crossamp-audio-1-source.zip'
    pin = json.loads((ROOT / 'tools/ffmpeg/qualified-build.json').read_text())
    receipt = verify(build, source, pin)
    destination = ROOT / 'vendor/ffmpeg'
    if any(p.is_symlink() or p.is_junction() for p in [destination, *destination.parents]):
        raise RuntimeError('Backend destination may not traverse links/junctions')
    if destination.exists() and any(p.is_symlink() or p.is_junction() for p in destination.rglob('*')):
        raise RuntimeError('Backend destination descendants may not be links/junctions')
    destination.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(build / 'ffmpeg.exe', destination / 'ffmpeg.exe')
    shutil.copyfile(build / 'notices/COPYING.LGPLv2.1', destination / 'LICENSE.txt')
    shutil.copyfile(build / 'BUILD.json', destination / 'BUILD.json')
    shutil.copytree(build / 'notices', destination / 'notices', dirs_exist_ok=True)
    shutil.copyfile(source, destination / 'ffmpeg-source.zip')
    selected = dict(pin, selected_source_package_sha256=sha(source))
    (destination / 'QUALIFIED.json').write_text(json.dumps(selected, indent=2) + '\n', encoding='utf8')
    (destination / 'README.txt').write_text(
        'FFmpeg 7.1.1-crossamp-audio-1; LGPL-2.1-or-later; separate CLI PCM decoder.\n'
        'No FFmpeg source patches or external codec/TLS libraries. Full licences in notices/.\n'
        'Exact FFmpeg, MinGW-w64 runtime, compiler-rt source and toolchain build recipes\n'
        'are supplied in ffmpeg-source.zip. Extract and follow its README.txt to rebuild.\n'
        'The accompanying QUALIFIED.json binds executable and source ZIP hashes.\n'
        'This replaces the Gyan essentials dependency for new builds only; historical\n'
        'frozen RC packages have their own unresolved Gyan source obligation.\n', encoding='utf8')
    print('Qualified source-built FFmpeg installed: ' + receipt['binary_sha256'])


if __name__ == '__main__':
    main()
