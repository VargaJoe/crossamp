"""Replace one Android projectM shared library for user modification, never install.

Run from the source companion root. Produces a new unsigned/aligned APK. Sign it
with your own key. This cannot update an existing differently signed install;
export/backup and decide about removal yourself, preferably use a spare device.
"""
import argparse
from pathlib import Path
import subprocess
import struct
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--apk', required=True, type=Path)
parser.add_argument('--library', required=True, type=Path)
parser.add_argument('--output', required=True, type=Path)
parser.add_argument('--zipalign', required=True, type=Path)
args = parser.parse_args()
target = 'lib/arm64-v8a/libprojectM-4.so'
if args.output.exists() or args.output.resolve() in (args.apk.resolve(), args.library.resolve()):
    raise SystemExit('Choose a new output path; inputs are preserved.')
header = args.library.read_bytes()[:20]
if header[:6] != b'\x7fELF\x02\x01' or len(header) < 20 or struct.unpack_from('<H', header, 18)[0] != 183:
    raise SystemExit('Replacement must be an ARM64 Android ELF shared library.')
unsigned = args.output.with_name(args.output.name + '.unsigned')
if unsigned.exists():
    raise SystemExit('Temporary output already exists; choose another output path.')
with zipfile.ZipFile(args.apk) as source, zipfile.ZipFile(unsigned, 'w') as output:
    if target not in source.namelist():
        raise SystemExit('Input APK lacks the required ARM64 library.')
    for info in source.infolist():
        if info.filename.startswith('META-INF/') and info.filename.upper().endswith(('.RSA', '.DSA', '.EC', '.SF', 'MANIFEST.MF')):
            continue
        data = args.library.read_bytes() if info.filename == target else source.read(info)
        if info.filename == target:
            info.compress_type = zipfile.ZIP_STORED
        output.writestr(info, data)
subprocess.run([str(args.zipalign), '-P', '16', '-f', '4', str(unsigned), str(args.output)], check=True)
unsigned.unlink()
print('Aligned user-modified APK created. Sign with your own key; nothing was installed.')
