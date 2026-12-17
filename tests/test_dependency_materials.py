"""Dependency-only source selection, nested audit and offline preparation proof."""
import ast
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile


REPO = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location(
    "package_dependency_materials", REPO / "tools/package_dependency_materials.py")
kit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kit)


class DependencyMaterialsTests(unittest.TestCase):
    def test_private_paths_are_not_selected(self):
        for name in (
            "android/app/src/main/cpp/android_visualization.cpp",
            "windows/runner/visualization_renderer.cpp", "lib/main.dart",
            "native/audio_engine/src/lib.rs", "native/skin_engine/src/lib.rs",
            "assets/visualizations/presets/CrossAmp - audio chroma.milk", "LICENSE",
            "notices/projectm/CrossAmp-MIT.txt", "notices/crossamp/LICENSE",
            "notices/flutter-generated/android-NOTICES.txt", "sbom.spdx.json",
        ):
            with self.subTest(name=name):
                self.assertFalse(kit.selected(name))

    def test_nested_product_files_and_unsafe_paths_are_rejected(self):
        for name in ("package/windows/runner/visualization_renderer.cpp", "../bad",
                     "package/android/app/src/main/cpp/private.cpp"):
            with self.subTest(name=name):
                nested = io.BytesIO()
                with zipfile.ZipFile(nested, "w") as archive:
                    archive.writestr(name, b"private")
                outer = io.BytesIO()
                with zipfile.ZipFile(outer, "w") as archive:
                    archive.writestr("dependency.zip", nested.getvalue())
                with self.assertRaises(ValueError):
                    kit.scan_archive(outer.getvalue(), "outer.zip")

    def test_tar_links_and_duplicates_are_rejected(self):
        for link in (False, True):
            data = io.BytesIO()
            with tarfile.open(fileobj=data, mode="w:gz") as archive:
                info = tarfile.TarInfo("source/file")
                if link:
                    info.type, info.linkname = tarfile.SYMTYPE, "../../private"
                    archive.addfile(info)
                else:
                    archive.addfile(info, io.BytesIO())
                    archive.addfile(info, io.BytesIO())
            with self.assertRaises(ValueError):
                kit.scan_archive(data.getvalue(), "source.tar.gz")

    def test_changed_qualified_input_does_not_write_output(self):
        with tempfile.TemporaryDirectory() as directory:
            source, output = Path(directory) / "wrong.zip", Path(directory) / "output.zip"
            source.write_bytes(b"changed input")
            with self.assertRaises(ValueError):
                kit.assemble(source, output)
            self.assertFalse(output.exists())

    def test_new_input_pin_requires_qualified_source_assessment(self):
        with tempfile.TemporaryDirectory() as directory:
            source, output = Path(directory) / "partial.zip", Path(directory) / "output.zip"
            with zipfile.ZipFile(source, "w") as archive:
                archive.writestr("SOURCE_ASSESSMENT.json", json.dumps({
                    "qualification": "partial", "sourceCompleteness": "incomplete",
                    "blockers": [{"code": "missing-source"}]}))
            with self.assertRaisesRegex(ValueError, "not qualified"):
                kit.assemble(source, output,
                             expected_input_sha256=hashlib.sha256(source.read_bytes()).hexdigest(),
                             release_version="0.1.0-rc.3")
            self.assertFalse(output.exists())

    def test_explicit_new_input_still_rejects_wrong_hash_before_writing(self):
        with tempfile.TemporaryDirectory() as directory:
            source, output = Path(directory) / "changed.zip", Path(directory) / "output.zip"
            source.write_bytes(b"changed input")
            with self.assertRaisesRegex(ValueError, "SHA256 differs"):
                kit.assemble(source, output, expected_input_sha256="0" * 64,
                             release_version="0.1.0-rc.3")
            self.assertFalse(output.exists())


@unittest.skipUnless((REPO / kit.INPUT_RELATIVE).is_file(), "qualified private input unavailable")
class QualifiedSourceIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory()
        cls.root = Path(cls.temporary.name)
        cls.output = cls.root / "dependencies.zip"
        cls.result = kit.assemble(REPO / kit.INPUT_RELATIVE, cls.output)

    @classmethod
    def tearDownClass(cls):
        cls.temporary.cleanup()

    def test_exact_sources_and_all_selected_bytes_except_recorded_transformations(self):
        with zipfile.ZipFile(REPO / kit.INPUT_RELATIVE) as original, zipfile.ZipFile(self.output) as output:
            manifest = json.loads(output.read("DEPENDENCY_MATERIALS.json"))
            changed = {record["file"] for record in manifest["transformations"]}
            for name in manifest["selected_qualified_inputs"]:
                if name not in changed:
                    self.assertEqual(original.read(name), output.read(name), name)
            for name in output.namelist():
                self.assertFalse(kit.private_path(name), name)
                if name.startswith("notices/") or name.endswith("SOURCE_MANIFEST.json"):
                    self.assertNotIn(b"VargaJoe", output.read(name), name)
            nested = manifest["nested_archive_inspection"]
            self.assertEqual(len(nested), 17)  # projectM, GLEW, FFmpeg + four inputs, ten crates
            self.assertEqual(sum(record["files"] for record in nested), 22318)
            self.assertTrue(all(record["private_application_paths"] == 0 for record in nested))

    def test_android_library_build_configuration_is_preserved(self):
        with zipfile.ZipFile(REPO / kit.INPUT_RELATIVE) as original, zipfile.ZipFile(self.output) as output:
            before = ast.parse(original.read(kit.ANDROID_RECIPE))
            after = ast.parse(output.read(kit.ANDROID_RECIPE))
            def configure_values(tree):
                return {node.targets[0].id: ast.dump(node.value)
                        for node in ast.walk(tree) if isinstance(node, ast.Assign)
                        and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name)
                        and node.targets[0].id in ("common", "configure", "NDK_VERSION", "ABI", "API", "PAGE_SIZE")}
            self.assertEqual(configure_values(before), configure_values(after))
            text = output.read(kit.ANDROID_RECIPE).decode()
            self.assertNotIn("renderer_build", text)
            self.assertNotIn("android/app/src", text)
            self.assertNotIn("libcrossamp_visualization", text)
            self.assertIn('verify_elf(library, readelf)', text)
            self.assertEqual(output.read(kit.WINDOWS_RECIPE), original.read(kit.WINDOWS_RECIPE))

    def test_fresh_extraction_prepares_without_private_checkout_or_network(self):
        extracted = self.root / "extracted"
        with zipfile.ZipFile(self.output) as archive:
            archive.extractall(extracted)
        # Network access is actively disabled for this independent subprocess.
        guard = extracted / "offline-check.py"
        guard.write_text(
            "import runpy, socket, sys, urllib.request\n"
            "def no_network(*args, **kwargs): raise RuntimeError('network forbidden')\n"
            "socket.socket = no_network\n"
            "socket.create_connection = no_network\n"
            "sys.argv = ['build_dependencies.py', '--prepare-only']\n"
            "runpy.run_path('build_dependencies.py', run_name='__main__')\n", encoding="utf-8")
        result = subprocess.run([sys.executable, "-B", str(guard)], cwd=extracted,
                                capture_output=True, text=True, timeout=120)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Prepared exact dependency source tree:", result.stdout)
        self.assertIn("Preparation only:", result.stdout)
        for name in ("android/app/src", "windows/runner", "native", "lib"):
            self.assertFalse((extracted / name).exists(), name)
        derived = extracted / "build/projectm-4.1.8/no-pvr-v1"
        self.assertEqual(len([p for p in derived.rglob("*") if p.is_file()]), 666)
        # A missing pinned archive must fail before the old recipe could fetch it.
        (extracted / kit.GLEW_ARCHIVE).unlink()
        failed = subprocess.run([sys.executable, "-B", str(guard)], cwd=extracted,
                                capture_output=True, text=True, timeout=120)
        self.assertNotEqual(failed.returncode, 0)
        self.assertIn("Missing or changed supplied input:", failed.stderr)
        self.assertNotIn("network forbidden", failed.stderr)

    def test_repeat_assembly_is_deterministic_and_existing_output_is_preserved(self):
        second = self.root / "again.zip"
        result = kit.assemble(REPO / kit.INPUT_RELATIVE, second)
        self.assertEqual(result["sha256"], self.result["sha256"])
        before = hashlib.sha256(self.output.read_bytes()).hexdigest()
        with self.assertRaises(ValueError):
            kit.assemble(REPO / kit.INPUT_RELATIVE, self.output)
        self.assertEqual(hashlib.sha256(self.output.read_bytes()).hexdigest(), before)


if __name__ == "__main__":
    unittest.main()
