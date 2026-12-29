"""Verify staged local package hashes, production Android identity/alignment and hygiene."""
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import zipfile
import windows_crt
from package_release import require_new_release, verify_application_notices, verify_projectm_notices
from release_inventory import APPLICATION_LICENSE, APPLICATION_ARCHIVE

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / 'build/release-readiness'


def sha(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(block)
    return value.hexdigest()


def run(args):
    result = subprocess.run([str(x) for x in args], capture_output=True, text=True, encoding='utf8', errors='replace')
    if result.returncode:
        raise RuntimeError('Verification tool failed: ' + str(args[0]) + '\n' + result.stdout + result.stderr)
    return result.stdout + result.stderr


def elf_alignment(data):
    if data[:5] != b'\x7fELF\x02' or data[5] != 1 or struct.unpack_from('<H', data, 18)[0] != 183:
        raise RuntimeError('Not a 64-bit little-endian ARM64 ELF')
    offset = struct.unpack_from('<Q', data, 32)[0]
    size, count = struct.unpack_from('<HH', data, 54)
    alignments = []
    for i in range(count):
        fields = struct.unpack_from('<IIQQQQQQ', data, offset + i * size)
        if fields[0] == 1:
            alignment = fields[7]
            if alignment < 16384 or fields[2] % 16384 != fields[3] % 16384:
                raise RuntimeError('ELF LOAD segment lacks 16 KiB alignment')
            alignments.append(alignment)
    if not alignments:
        raise RuntimeError('ELF lacks LOAD segments')
    return alignments


def check_archive(path, kind):
    with zipfile.ZipFile(path) as archive:
        bad = archive.testzip()
        if bad:
            raise RuntimeError('Corrupt archive entry: ' + bad)
        if kind == 'portable':
            verify_projectm_notices(archive)
        if kind in ('portable', 'apk'):
            verify_application_notices(archive, kind)
        for info in archive.infolist():
            name = info.filename
            if name.startswith(('/', '\\')) or '..' in Path(name).parts or '\\' in name:
                raise RuntimeError('Unsafe archive name')
            if re.search(r'(?i)(^|/)(sample|\.git|\.env|secrets)(/|$)|\.(p12|jks|keystore|clixml|pem|key)$', name):
                raise RuntimeError('Private/test material in package: ' + name)
            if name.lower().endswith(('.json', '.md', '.txt', '.xml', '.html', '.js', '.css')):
                data = archive.read(info)
                if re.search(rb'(?i)(?:[A-Z]:[\\/]Users[\\/]|[A-Z]:[\\/]dev[\\/]|-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{25,})', data):
                    raise RuntimeError('Private path/credential marker in text: ' + name)


manifest = json.loads((OUT / 'release-manifest.json').read_text(encoding='utf8'))
require_new_release(manifest['version'])
if (manifest.get('applicationLicense') != APPLICATION_LICENSE or
        manifest.get('applicationSourceRequired') != APPLICATION_ARCHIVE):
    raise RuntimeError('Missing current application licence/source declaration')
crt = windows_crt.verify_staged(ROOT / manifest['stagingPath'])
for entry in manifest['artifacts']:
    artifact = ROOT / entry['path']
    if artifact.stat().st_size != entry['bytes'] or sha(artifact) != entry['sha256']:
        raise RuntimeError('Artifact integrity mismatch: ' + entry['filename'])
    if artifact.suffix in ('.apk', '.zip'):
        check_archive(artifact, entry['kind'])
apk = ROOT / next(a['path'] for a in manifest['artifacts'] if a['kind'] == 'apk')
sdk = Path(os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME') or
           Path(os.environ['LOCALAPPDATA']) / 'Android/Sdk')
build_tools = sdk / 'build-tools/35.0.1'
signed = run([build_tools / 'apksigner.bat', 'verify', '--verbose', '--print-certs', apk])
certificate = re.search(r'Signer #1 certificate SHA-256 digest: ([0-9a-f]+)', signed)
if not certificate or certificate[1] != sha(OUT / 'android-release-cert.der') or 'Android Debug' in signed:
    raise RuntimeError('APK is not signed by the generated production certificate')
run([build_tools / 'zipalign.exe', '-c', '-P', '16', '4', apk])
badging = run([build_tools / 'aapt2.exe', 'dump', 'badging', apk])
identity = re.search(r"package: name='([^']+)' versionCode='([^']+)' versionName='([^']+)'", badging)
if (not identity or identity[1] != 'app.crossamp.player' or identity[3] != manifest['version'] or
        f"version: {identity[3]}+{identity[2]}" not in (ROOT / 'pubspec.yaml').read_text(encoding='utf8').splitlines()):
    raise RuntimeError('APK identity/version mismatch')
libraries = {}
with zipfile.ZipFile(apk) as archive:
    for name in archive.namelist():
        if name.startswith('lib/') and name.endswith('.so'):
            if not name.startswith('lib/arm64-v8a/'):
                raise RuntimeError('Unexpected Android ABI')
            libraries[name] = elf_alignment(archive.read(name))
if 'lib/arm64-v8a/libprojectM-4.so' not in libraries:
    raise RuntimeError('projectM library missing')
result = {'qualification': manifest['qualification'],
          'applicationLicense': APPLICATION_LICENSE, 'applicationSourceRequired': APPLICATION_ARCHIVE,
          'sourceCommit': manifest['sourceCommit'], 'sourceDigest': manifest['sourceDigest'],
          'artifactsSha256': {entry['filename']: entry['sha256'] for entry in manifest['artifacts']},
          'publication': manifest.get('publication', 'not-published'),
          'acceptance': manifest.get('acceptance', 'awaiting-owner-acceptance'),
          'verificationScope': 'package integrity, production signature/identity, ABI/alignment and archive hygiene',
          'android': {'applicationId': identity[1],
          'versionCode': int(identity[2]), 'versionName': identity[3], 'certificateSha256': certificate[1],
          'signatureVerified': True, 'zip16KiBAligned': True, 'elfLoadAlignments': libraries,
          'real16KiBRuntime': 'unrun', 'finalPhoneAcceptance': 'not-inferred-by-package-verifier',
          'runtimeEvidence': 'tests/user-projectm-replacement/qualification.json current_source.android'},
          'windows': {'authenticode': 'unsigned', 'cleanMachine': 'unrun'},
          'packageHygiene': 'archive names, explicit private text patterns and secret file names checked; not a binary secrecy certification'}
(OUT / 'verification.json').write_text(json.dumps(result, indent=2) + '\n', encoding='utf8')
manifest['verification'] = result
(OUT / 'release-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf8')
print(json.dumps(result, indent=2))
