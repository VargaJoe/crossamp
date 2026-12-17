"""Reject missing/modified CRT DLLs and omitted runtime terms before packaging."""
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import windows_crt as crt


class CrtGuards(unittest.TestCase):
    def stage(self, folder):
        pe = bytearray(128)
        pe[:2] = b'MZ'
        struct.pack_into('<I', pe, 0x3c, 64)
        pe[64:70] = b'PE\0\0\x64\x86'
        for name in crt.FILES:
            (folder / name).write_bytes(pe)
        notices = {}
        for name in crt.NOTICES:
            path = folder / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('required notice', encoding='utf8')
            notices[name] = crt.sha(path)
        receipt = {'sha256': crt.inspect(folder), 'notice_sha256': notices}
        (folder / 'VC_RUNTIME.json').write_text(json.dumps(receipt), encoding='utf8')
        return receipt

    def test_wrong_architecture_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            self.stage(folder)
            path = folder / 'msvcp140.dll'
            data = bytearray(path.read_bytes())
            data[68:70] = b'\x4c\x01'
            path.write_bytes(data)
            with self.assertRaisesRegex(RuntimeError, 'not an x64 PE'):
                crt.inspect(folder)

    def test_unreviewed_extra_dll_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            self.stage(folder)
            (folder / 'msvcp140d.dll').write_bytes(b'debug')
            with self.assertRaisesRegex(RuntimeError, 'file set'):
                crt.inspect(folder)

    def test_changed_dll_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            self.stage(folder)
            crt.verify_staged(folder)
            (folder / 'vcruntime140.dll').write_bytes(b'modified')
            with self.assertRaisesRegex(RuntimeError, 'differs from REDIST'):
                crt.verify_staged(folder)

    def test_removed_and_modified_terms_are_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            receipt = self.stage(folder)
            (folder / 'RUNTIME_USE_TERMS.txt').write_text('changed', encoding='utf8')
            with self.assertRaisesRegex(RuntimeError, 'terms differ'):
                crt.verify_staged(folder)
            receipt['notice_sha256'] = {}
            (folder / 'VC_RUNTIME.json').write_text(json.dumps(receipt), encoding='utf8')
            with self.assertRaisesRegex(RuntimeError, 'lacks required runtime terms'):
                crt.verify_staged(folder)


if __name__ == '__main__':
    unittest.main()
