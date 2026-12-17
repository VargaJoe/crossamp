"""Bind app-local release CRT files to the compiler installation and full terms."""
import hashlib
import json
from pathlib import Path
import re
import struct

FILES = frozenset({
    'concrt140.dll', 'msvcp140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll',
    'msvcp140_atomic_wait.dll', 'msvcp140_codecvt_ids.dll', 'vccorlib140.dll',
    'vcruntime140.dll', 'vcruntime140_1.dll', 'vcruntime140_threads.dll',
})
NOTICES = frozenset({'licenses/Microsoft-Visual-Cpp-Runtime-2015-2022.txt',
                     'legal/windows-crt-provenance.json', 'RUNTIME_USE_TERMS.txt'})


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def terms(root):
    record = json.loads((root / 'licenses/windows-crt-provenance.json').read_text(encoding='utf8'))
    text = root / 'licenses' / record['runtime_text']
    if text.parent != root / 'licenses' or sha(text) != record['runtime_text_sha256']:
        raise RuntimeError('Microsoft runtime terms differ from the reviewed text')
    return record, text


def discover(root):
    cache = (root / 'build/windows/x64/CMakeCache.txt').read_text(encoding='utf8')
    match = re.search(r'^CMAKE_GENERATOR_INSTANCE:INTERNAL=(.+)$', cache, re.M)
    if not match:
        raise RuntimeError('Cannot identify the Visual Studio installation used by the build')
    instance = Path(match[1].strip())
    candidates = list((instance / 'VC/Redist/MSVC').glob('*/x64/Microsoft.VC143.CRT'))
    candidates = [p for p in candidates if re.fullmatch(r'\d+(?:\.\d+)+', p.parent.parent.name)]
    if not candidates:
        raise RuntimeError('Compiler installation has no x64 release CRT REDIST directory')
    folder = max(candidates, key=lambda p: tuple(map(int, p.parent.parent.name.split('.'))))
    return folder, inspect(folder)


def inspect(folder):
    if folder.is_symlink() or any(p.is_symlink() for p in folder.iterdir()):
        raise RuntimeError('Symlink in CRT REDIST inputs')
    files = {p.name: p for p in folder.glob('*.dll')}
    if set(files) != FILES:
        raise RuntimeError('Unexpected release CRT file set; review the new REDIST version')
    for path in files.values():
        data = path.read_bytes()
        offset = struct.unpack_from('<I', data, 0x3c)[0] if len(data) >= 64 else 0
        if (data[:2] != b'MZ' or data[offset:offset + 4] != b'PE\0\0'
                or data[offset + 4:offset + 6] != b'\x64\x86'):
            raise RuntimeError('CRT REDIST input is not an x64 PE: ' + path.name)
    return {name: sha(path) for name, path in sorted(files.items())}


def verify_staged(folder):
    receipt = json.loads((folder / 'VC_RUNTIME.json').read_text(encoding='utf8'))
    if set(receipt['sha256']) != FILES:
        raise RuntimeError('Staged CRT receipt has an unexpected DLL set')
    if set(receipt['notice_sha256']) != NOTICES:
        raise RuntimeError('Staged CRT receipt lacks required runtime terms')
    for name, expected in receipt['sha256'].items():
        if sha(folder / name) != expected:
            raise RuntimeError('Staged CRT differs from REDIST: ' + name)
    for name, expected in receipt['notice_sha256'].items():
        relative = Path(name)
        if relative.is_absolute() or '..' in relative.parts or sha(folder / relative) != expected:
            raise RuntimeError('Staged CRT terms differ from the receipt')
    return receipt
