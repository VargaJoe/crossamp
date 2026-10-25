"""Fail-closed PVR source derivation/archive checks; no compiler or network."""

import io
import hashlib
import json
from pathlib import Path
import re
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import projectm_no_pvr as no_pvr


class ArchiveGuards(unittest.TestCase):
    def test_manifest_cannot_be_changed_independently(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "changed.json"
            path.write_bytes(no_pvr.MANIFEST.read_bytes() + b" ")
            with patch.object(no_pvr, "MANIFEST", path):
                with self.assertRaisesRegex(RuntimeError, "manifest checksum"):
                    no_pvr.manifest()

    def test_unverified_archive_is_rejected_before_parsing(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "changed.tar.gz"
            path.write_bytes(b"unreviewed archive")
            with self.assertRaisesRegex(RuntimeError, "Archive checksum"):
                no_pvr.verify_clean_archive(path)

    def test_unsafe_members_are_rejected_even_with_matching_archive_digest(self):
        for name, kind, duplicate in (("clean/../escape", tarfile.REGTYPE, False),
                                      ("clean/dir\\escape", tarfile.REGTYPE, False),
                                      ("other/file", tarfile.REGTYPE, False),
                                      ("clean/link", tarfile.SYMTYPE, False),
                                      ("clean/link", tarfile.LNKTYPE, False),
                                      ("clean/file", tarfile.REGTYPE, True)):
            with self.subTest(name=name, kind=kind, duplicate=duplicate):
                raw = io.BytesIO()
                with tarfile.open(fileobj=raw, mode="w:gz") as package:
                    for _ in range(2 if duplicate else 1):
                        member = tarfile.TarInfo(name)
                        member.type = kind
                        member.linkname = "outside"
                        package.addfile(member, io.BytesIO())
                data = raw.getvalue()
                pin = {"directory": "clean", "sha256": no_pvr.sha256(data)}
                with tempfile.TemporaryDirectory() as temporary:
                    path = Path(temporary) / "unsafe.tar.gz"
                    path.write_bytes(data)
                    with self.assertRaisesRegex(RuntimeError, "Unsafe or duplicate"):
                        no_pvr._read_archive(path, pin)

    def test_invalid_dictionary_paths_are_rejected(self):
        for name in ("../escape", "/absolute", "C:/drive", "dir\\file", "dir//file", "./file"):
            with self.subTest(name=name):
                with self.assertRaisesRegex(RuntimeError, "Invalid projectM source"):
                    no_pvr.sanitize({name: b"bytes"})


class ExactSourceDerivation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pins = no_pvr.manifest()
        cls.original_path = Path(__file__).resolve().parents[1] / "build/projectm-4.1.8" / no_pvr.ORIGINAL_ARCHIVE
        if not cls.original_path.exists():
            raise unittest.SkipTest("Exact release archive absent; provide the pinned offline build input")
        cls.original = no_pvr._read_archive(cls.original_path, cls.pins["source_archive"])
        cls.clean = no_pvr.sanitize(cls.original)

    def test_only_reviewed_pvr_files_and_ranges_change(self):
        records = {item["file"]: item for item in self.pins["files"]}
        self.assertEqual(set(self.original) - set(self.clean),
                         {name for name, item in records.items() if item["action"] == "delete"})
        changed = {name for name in self.clean if self.original[name] != self.clean[name]}
        self.assertEqual(changed, {name for name, item in records.items() if item["action"] == "edit"})
        for name in set(self.clean) - changed:
            self.assertEqual(self.original[name], self.clean[name], name)
        # sanitize() returns a fresh dictionary and leaves original PVR bytes alone.
        self.assertIsNot(self.original, self.clean)
        no_pvr._validate_tree(self.original, self.pins["source_archive"])
        no_pvr._assert_no_pvr(self.clean)

    def test_non_pvr_enum_values_are_preserved(self):
        for name in ("SOIL2.h", "stbi_ext.h"):
            path = no_pvr.PREFIX + name
            values = lambda data: dict(re.findall(rb"\b(\w+)\s*=\s*(\d+)\s*[,\n]", data))
            before = {key: value for key, value in values(self.original[path]).items() if b"pvr" not in key.lower()}
            self.assertEqual(before, values(self.clean[path]), name)
        self.assertIn(b"SOIL_FLAG_ETC1_LOAD_DIRECT = 2048", self.clean[no_pvr.PREFIX + "SOIL2.h"])
        self.assertIn(b"STBI_pkm\t= 11", self.clean[no_pvr.PREFIX + "stbi_ext.h"])

    def test_changed_non_pvr_and_pvr_input_both_fail_closed(self):
        for name in ("vendor/SOIL2/stbi_pvr_c.h", "vendor/SOIL2/stb_image.h", "CMakeLists.txt"):
            with self.subTest(name=name):
                changed = self.original.copy()
                changed[name] += b"\n"
                with self.assertRaisesRegex(RuntimeError, "Unexpected projectM source tree"):
                    no_pvr.sanitize(changed)

    def test_extra_pvr_and_missing_input_are_rejected(self):
        extra, missing = self.original.copy(), self.original.copy()
        extra["vendor/SOIL2/unreviewed_pvr.c"] = b"unreviewed implementation"
        del missing["vendor/SOIL2/pvr_helper.h"]
        for files in (extra, missing):
            with self.assertRaisesRegex(RuntimeError, "Unexpected projectM source tree"):
                no_pvr.sanitize(files)

    def test_partial_already_clean_and_shader_patched_inputs_are_rejected(self):
        partial = self.original.copy()
        partial["vendor/SOIL2/SOIL2.c"] = self.clean["vendor/SOIL2/SOIL2.c"]
        patched = self.original.copy()
        import setup_visualization_backend
        setup_visualization_backend.apply_strict_patch(patched)
        for files in (partial, self.clean, patched):
            with self.assertRaisesRegex(RuntimeError, "Unexpected projectM source tree"):
                no_pvr.sanitize(files)

    def test_independent_strict_patch_matches_final_source_identity(self):
        import setup_visualization_backend
        strict = self.clean.copy()
        setup_visualization_backend.apply_strict_patch(strict)
        digest = hashlib.sha256()
        for name in sorted(strict):
            digest.update(name.encode() + b"\0" + hashlib.sha256(strict[name]).digest())
        self.assertEqual(digest.hexdigest(), self.pins["strict_tree_sha256"])
        no_pvr._assert_no_pvr(strict)

    def test_deterministic_archive_has_only_clean_source_and_fixed_metadata(self):
        with tempfile.TemporaryDirectory() as temporary:
            first, second = (Path(temporary) / name for name in ("a.tar.gz", "b.tar.gz"))
            receipt = no_pvr.clean_archive(self.original_path, first)
            no_pvr.clean_archive(self.original_path, second)
            self.assertEqual(first.read_bytes(), second.read_bytes())
            self.assertEqual(receipt["cleaned_archive"], self.pins["cleaned_archive"])
            self.assertEqual(first.read_bytes()[4:8], b"\0" * 4)  # gzip mtime
            self.assertEqual(no_pvr.verify_clean_archive(first), self.clean)
            with tarfile.open(first) as package:
                members = package.getmembers()
                self.assertEqual([m.name for m in members], sorted(m.name for m in members))
                self.assertEqual(len(members), 666)
                for member in members:
                    self.assertTrue(member.isfile())
                    self.assertEqual((member.uid, member.gid, member.mtime, member.mode), (0, 0, 0, 0o644))
                    self.assertEqual((member.uname, member.gname), ("", ""))
                    self.assertNotIn("pvr", member.name.split("/", 1)[1].lower())

    def test_existing_changed_output_is_preserved(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "existing.tar.gz"
            output.write_bytes(b"preserve this evidence")
            with self.assertRaisesRegex(RuntimeError, "Existing clean archive changed"):
                no_pvr.clean_archive(self.original_path, output)
            self.assertEqual(output.read_bytes(), b"preserve this evidence")

    def test_original_archive_cannot_be_used_as_output(self):
        with self.assertRaisesRegex(RuntimeError, "may not replace"):
            no_pvr.clean_archive(self.original_path, self.original_path)


if __name__ == "__main__":
    unittest.main()
