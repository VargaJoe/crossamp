"""Source provenance, release archive boundaries and cross-platform notices."""
import io
import posixpath
import re
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import export_public_source as export
import release_inventory


class PublicSourceTests(unittest.TestCase):
    def test_current_reviewed_files_and_application_headers(self):
        names = (ROOT / export.MANIFEST).read_text().splitlines()
        entries = {p: "100644" for p in names}
        export.check_paths(entries, names)
        for name in names:
            data = (ROOT / name).read_bytes()
            export.check_content(name, data)
            if (name.startswith(("lib/", "android/app/src/main/", "native/", "linux/runner/", "windows/runner/"))
                    and Path(name).suffix in {".dart", ".kt", ".rs", ".cc", ".cpp", ".h"}
                    and not name.startswith("lib/src/rust/") and Path(name).stem not in
                    {"frb_generated", "win32_window", "utils", "resource"}):
                self.assertIn(b"2026 VargaJoe", data[:100], name)
                self.assertIn(b"SPDX-License-Identifier: LicenseRef-CrossAmp-1.0", data[:100], name)

    def test_rejects_stale_code_and_artwork_licenses(self):
        for path in ('LICENSE', 'licenses/CrossAmp-artwork.txt'):
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, 'reviewed CrossAmp license'):
                export.check_content(path, b'MIT License')

    def test_rejects_nonregular_unreviewed_or_sensitive_inputs(self):
        names = (ROOT / export.MANIFEST).read_text().splitlines()
        regular = dict.fromkeys(names, "100644")
        for path in ["website/public/private.zip", "docs/development.md", "docs/screenshots/unreviewed.png",
                     "lib/../notes", "android/key.properties",
                     "android/app/.env", "test/debug.jks", "tools/key.clixml", "lib/Main.dart"]:
            with self.subTest(path=path), self.assertRaises(ValueError):
                export.check_paths({**regular, path: "100644"}, [*names, path])
        for changes in [{"lib/main.dart": "120000"}, {"lib/new.dart": "100644"}]:
            with self.assertRaises(ValueError):
                export.check_paths({**regular, **changes}, names)
        for data in [b"C:/Users/example/test", b"/home/example/media", b"-----BEGIN PRIVATE KEY-----"]:
            with self.assertRaises(ValueError):
                export.check_content("lib/main.dart", data)

    def test_verify_rejects_changes_even_after_zip_end(self):
        with tempfile.TemporaryDirectory() as temp, patch.object(export, "snapshot", return_value=b"known"):
            archive = Path(temp) / "source.zip"
            for data in (b"tamper", b"known+extra", b"other"):
                archive.write_bytes(data)
                with self.assertRaises(ValueError):
                    export.verify_archive(archive)

    def test_snapshot_inventory_never_reports_a_clean_parent_checkout(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "SOURCE_REVISION").write_text("a" * 40)
            (root / "pubspec.yaml").write_text("version: 0.1.0")
            with patch.object(release_inventory, "run", side_effect=AssertionError):
                audit = release_inventory.Inventory(root, root / "out", ["windows"])
                self.assertEqual(audit.commit, "a" * 40)
                self.assertTrue(audit.dirty)

    def test_public_readme_and_screenshots_are_required(self):
        names = (ROOT / export.MANIFEST).read_text().splitlines()
        entries = dict.fromkeys(names, "100644")
        for path in export.PUBLIC_DOCS:
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, "missing application inputs"):
                export.check_paths(entries, [p for p in names if p != path])

    def test_export_of_committed_tree(self):
        if export.git("ls-tree", "HEAD", export.MANIFEST) == b"":
            self.skipTest("Exporter not yet committed")
        payload = export.snapshot()
        with ZipFile(io.BytesIO(payload)) as archive:
            names = (ROOT / export.MANIFEST).read_text().splitlines()
            self.assertEqual(set(archive.namelist()), set(names) | {"SOURCE_REVISION"})
            self.assertEqual(archive.read("README.md"), export.git("show", "HEAD:README.md"))
            self.assertEqual(archive.read("SOURCE_REVISION"), export.git("rev-parse", "HEAD"))
            self.assertEqual(archive.read("LICENSE"), (ROOT / "LICENSE").read_bytes())
            artwork = release_inventory.ARTWORK_PATH
            self.assertEqual(archive.read(artwork), (ROOT / artwork).read_bytes())
            files = set(archive.namelist())
            for name in files:
                if not name.endswith(".md"):
                    continue
                markdown = archive.read(name).decode()
                links = re.findall(r"\]\(([^)#]+)", markdown)
                links += re.findall(r'<img\s+[^>]*src="([^"]+)"', markdown)
                for link in links:
                    if ":" not in link:
                        target = posixpath.normpath(posixpath.join(posixpath.dirname(name), link))
                        self.assertTrue(target in files or any(f.startswith(target + "/") for f in files),
                                        f"Broken source link in {name}: {link}")
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "source.zip"
            path.write_bytes(payload)
            export.verify_archive(path)
