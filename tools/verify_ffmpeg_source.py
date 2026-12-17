"""Independently check an actual FFmpeg build/source pair against qualification."""
import argparse
import json
from pathlib import Path
import setup_ffmpeg_backend as backend


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir', type=Path, required=True)
    parser.add_argument('--source-package', type=Path, required=True)
    parser.add_argument('--rebuilt-executable', type=Path)
    args = parser.parse_args()
    pin = json.loads((backend.ROOT / 'tools/ffmpeg/qualified-build.json').read_text())
    receipt = backend.verify(args.build_dir, args.source_package, pin)
    if args.rebuilt_executable and backend.sha(args.rebuilt_executable) != pin['binary_sha256']:
        raise RuntimeError('Fresh extracted-source executable differs from qualification')
    result = {'status': 'PASS', 'binary_sha256': receipt['binary_sha256'],
              'source_package_sha256': backend.sha(args.source_package),
              'toolchain_image': receipt['toolchain_image'],
              'fresh_rebuild_binary_identical': bool(args.rebuilt_executable),
              'limits': 'Source/build proof only; remote tests and ordinary app evidence are separate'}
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
