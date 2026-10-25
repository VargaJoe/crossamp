"""Fail-closed source preparation/installation checks; no compiler or network."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import build_ffmpeg_source as build
import setup_ffmpeg_backend as setup


class SourceGuards(unittest.TestCase):
    def test_offline_missing_never_downloads(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(build.urllib.request, 'urlretrieve') as download:
            with self.assertRaisesRegex(RuntimeError, 'Missing offline source'):
                build.prepare(Path(tmp), True)
            download.assert_not_called()

    def test_existing_corrupt_archive_is_rejected_before_build(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'inputs').mkdir()
            (root / 'inputs' / build.LOCK['files'][0]['file']).write_bytes(b'corrupt')
            with self.assertRaisesRegex(RuntimeError, 'Source hash mismatch'):
                build.prepare(root, True)
            self.assertFalse((root / 'build').exists())

    def test_existing_build_cannot_be_silently_reused(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(build.subprocess, 'run') as docker:
            root = Path(tmp)
            (root / 'build').mkdir()
            with self.assertRaises(FileExistsError):
                build.build(root, root / 'inputs', 1)
            docker.assert_not_called()

    def test_wrong_executable_rejected_before_reading_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'ffmpeg.exe').write_bytes(b'wrong')
            with self.assertRaisesRegex(RuntimeError, 'binary pin'):
                setup.verify(root, root / 'missing.zip', {'binary_sha256': '0' * 64})

    def source_entrypoint_case(self, builder):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'ffmpeg.exe').write_bytes(b'qualified')
            binary_hash = setup.sha(root / 'ffmpeg.exe')
            pin = {'binary_sha256': binary_hash, 'toolchain_image': 'locked-image',
                   'source_entrypoints': {'tools/build_ffmpeg_source.py': hashlib.sha256(b'reviewed builder').hexdigest()}}
            (root / 'BUILD.json').write_text(json.dumps(dict(binary_sha256=binary_hash,
                                                           toolchain_image='locked-image', files={})))
            source = root / 'tampered.zip'
            with zipfile.ZipFile(source, 'w') as archive:
                files = {} if builder is None else {'tools/build_ffmpeg_source.py': builder}
                for name, data in files.items():
                    archive.writestr(name, data)
                archive.writestr('SOURCE_HASHES.json', json.dumps({n: hashlib.sha256(d).hexdigest() for n, d in files.items()}))
            with self.assertRaisesRegex(RuntimeError, 'source entrypoint'):
                setup.verify(root, source, pin)

    def test_missing_python_entrypoint_rejected_even_with_updated_manifest(self):
        self.source_entrypoint_case(None)

    def test_modified_python_entrypoint_rejected_even_with_updated_manifest(self):
        self.source_entrypoint_case(b'broken or unreviewed builder')

    def test_descendant_junction_rejected_before_writing(self):
        if sys.platform != 'win32':
            self.skipTest('Windows junction guard')
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            outside, output = root / 'outside', root / 'out'
            outside.mkdir(); output.mkdir()
            sentinel = outside / 'sentinel.txt'
            sentinel.write_text('preserve')
            junction = output / 'inputs'
            quote = lambda p: "'" + str(p).replace("'", "''") + "'"
            command = f'New-Item -ItemType Junction -Path {quote(junction)} -Target {quote(outside)} | Out-Null'
            result = subprocess.run(['powershell', '-NoProfile', '-Command', command], capture_output=True)
            if result.returncode:
                self.skipTest('Host cannot create a test junction')
            try:
                result = subprocess.run([sys.executable, str(Path(build.__file__)), '--offline', '--output', str(output)],
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('descendants may not be links', result.stderr)
                self.assertEqual(sentinel.read_text(), 'preserve')
                self.assertEqual([p.name for p in outside.iterdir()], ['sentinel.txt'])
            finally:
                # A non-recursive unlink removes the junction, never its target.
                junction.rmdir()


if __name__ == '__main__':
    unittest.main()
