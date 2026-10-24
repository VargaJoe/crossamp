"""Safety guards for the opt-in Android replacement proof; no compiler/device."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
import warnings
import zipfile

spec = importlib.util.spec_from_file_location("android_proof", Path(__file__).with_name("run-android-proof.py"))
proof = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proof)


class AndroidProofSafetyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.repo = Path(self.temp.name).resolve()
        (self.repo / "build").mkdir()

    def test_existing_output_preserves_evidence(self):
        output = self.repo / "build/already-used"
        output.mkdir()
        marker = output / "receipt.json"
        marker.write_bytes(b"previous proof")
        with self.assertRaisesRegex(RuntimeError, "existing proof output"):
            proof.output_location(self.repo, output)
        self.assertEqual(marker.read_bytes(), b"previous proof")

    def test_canonical_build_trees_are_rejected(self):
        for name in ("projectm-4.1.8", "android-projectm-4.1.8"):
            with self.subTest(name=name), self.assertRaisesRegex(RuntimeError, "canonical dependency cache"):
                proof.output_location(self.repo, self.repo / "build" / name / "new-proof")

    def test_outside_output_and_parent_alias_are_rejected(self):
        with self.assertRaisesRegex(RuntimeError, "under the selected root"):
            proof.output_location(self.repo, self.repo / "other/proof")
        with self.assertRaisesRegex(RuntimeError, "parent-path aliases"):
            proof.output_location(self.repo, self.repo / "build/../proof")

    def test_new_output_is_selected_without_writing(self):
        output = self.repo / "build/new-proof"
        self.assertEqual(proof.output_location(self.repo, output), output)
        self.assertFalse(output.exists())

    def test_duplicate_apk_entries_are_rejected(self):
        apk = self.repo / "duplicate.apk"
        with warnings.catch_warnings(), zipfile.ZipFile(apk, "w") as package:
            warnings.simplefilter("ignore", UserWarning)
            package.writestr(proof.TARGET, b"first")
            package.writestr(proof.TARGET, b"second")
        with self.assertRaisesRegex(RuntimeError, "duplicate entry names"):
            proof.apk_payload(apk)

    def test_missing_target_is_rejected(self):
        apk = self.repo / "missing.apk"
        with zipfile.ZipFile(apk, "w") as package:
            package.writestr("classes.dex", b"keep")
        with self.assertRaisesRegex(RuntimeError, "lacks the required ARM64"):
            proof.apk_payload(apk)

    def test_non_signature_meta_inf_payload_is_preserved(self):
        apk = self.repo / "metadata.apk"
        with zipfile.ZipFile(apk, "w") as package:
            for name, data in ((proof.TARGET, b"modified-library"), ("classes.dex", b"classes"),
                               ("META-INF/library/LICENSE.txt", b"licence"),
                               ("META-INF/CROSSAMP.RSA", b"old-signature"),
                               ("META-INF/MANIFEST.MF", b"old-manifest")):
                package.writestr(name, data)
        payload = proof.apk_payload(apk)
        self.assertEqual(set(payload), {proof.TARGET, "classes.dex", "META-INF/library/LICENSE.txt"})
        self.assertEqual(payload["META-INF/library/LICENSE.txt"], proof.sha(b"licence"))


if __name__ == "__main__":
    unittest.main()
