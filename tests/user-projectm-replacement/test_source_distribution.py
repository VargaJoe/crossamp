"""No-build regression guards for clean source and packaged native-library binding."""
import importlib.util
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
import zipfile
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(REPO / 'tests'), str(REPO / 'tools')]
import projectm_no_pvr
spec = importlib.util.spec_from_file_location('package_release', REPO / 'tools/package_release.py')
package = importlib.util.module_from_spec(spec)
spec.loader.exec_module(package)


class CleanDistributionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.manifest = projectm_no_pvr.manifest()
        self.clean = self.manifest['cleaned_archive']['filename']
        shutil.copyfile(REPO / 'build/projectm-4.1.8' / self.clean, self.root / self.clean)
        self.inputs = patch.object(package, 'projectm_inputs', return_value=(None, projectm_no_pvr, self.manifest))
        self.inputs.start()
        self.addCleanup(self.inputs.stop)

    def test_verified_clean_archive_is_accepted(self):
        package.verify_projectm_materials(self.root)

    def test_tampered_clean_archive_is_rejected(self):
        with (self.root / self.clean).open('ab') as stream:
            stream.write(b'changed')
        with self.assertRaisesRegex(RuntimeError, 'hash|checksum|SHA256'):
            package.verify_projectm_materials(self.root)

    def test_original_archive_is_rejected_even_with_valid_clean_archive(self):
        (self.root / self.manifest['source_archive']['filename']).write_bytes(b'historical archive')
        with self.assertRaisesRegex(RuntimeError, 'Historical PVR source'):
            package.verify_projectm_materials(self.root)

    def test_removed_source_is_rejected_even_with_valid_clean_archive(self):
        for row in self.manifest['files']:
            if row['action'] == 'delete':
                removed = self.root / Path(row['file']).name
                removed.write_bytes(b'old source')
                with self.subTest(file=removed.name), self.assertRaisesRegex(RuntimeError, 'Historical PVR source'):
                    package.verify_projectm_materials(self.root)
                removed.unlink()

    def test_clean_companion_derives_sources_without_original_archive(self):
        companion = self.root / 'extracted-companion'
        for name in ('tests/setup_visualization_backend.py', 'tests/projectm_no_pvr.py',
                     'tests/patches/projectm-4.1.8-no-pvr.json',
                     'tests/patches/projectm-4.1.8-strict-shader-errors.patch'):
            target = companion / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / name, target)
        cache = companion / 'build/projectm-4.1.8'
        cache.mkdir(parents=True)
        shutil.copyfile(self.root / self.clean, cache / self.clean)
        self.assertFalse((cache / self.manifest['source_archive']['filename']).exists())
        code = ("import sys;sys.path.insert(0,'tests');import setup_visualization_backend as pin;"
                "pin.source_archive(*pin.SOURCES[0]);pin.strict_source();"
                "assert pin.expected_source_hash()==pin.projectm_no_pvr.manifest()['strict_tree_sha256']")
        result = subprocess.run([sys.executable, '-B', '-c', code], cwd=companion,
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((cache / self.manifest['source_archive']['filename']).exists())


class WindowsSourceBindingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.release = self.root / 'release'
        self.release.mkdir()
        self.install = self.root / 'install'
        (self.install / 'bin').mkdir(parents=True)
        self.library = self.install / 'bin/projectM-4.dll'
        self.library.write_bytes(b'current no-PVR library')
        shutil.copyfile(self.library, self.release / self.library.name)
        self.pin = SimpleNamespace(ROOT=self.root, REVISION='current-no-pvr', PATCH_SHA256='strict-patch',
            SOURCES=[('clean.tar.gz', 'clean', '', 'clean-hash')], expected_source_hash=lambda: 'strict-tree')
        self.receipt = {'revision': self.pin.REVISION, 'clean_archive_sha256': 'clean-hash',
            'strict_patch_sha256': 'strict-patch', 'source_sha256': 'strict-tree',
            'library_sha256': package.sha(self.library)}
        self.write_receipt()
        sanitizer = SimpleNamespace(verify_clean_archive=lambda _: {})
        self.inputs = patch.object(package, 'projectm_inputs', return_value=(self.pin, sanitizer, {}))
        self.inputs.start()
        self.addCleanup(self.inputs.stop)

    def write_receipt(self):
        (self.install / 'build-receipt.json').write_text(json.dumps(self.receipt))

    def test_matching_library_and_receipt_are_accepted(self):
        package.verify_windows_projectm(self.release)

    def test_old_release_library_cannot_ship_with_current_sources(self):
        (self.release / self.library.name).write_bytes(b'historical PVR library')
        with self.assertRaisesRegex(RuntimeError, 'stale projectM library'):
            package.verify_windows_projectm(self.release)

    def test_old_receipt_cannot_qualify_current_library(self):
        for key in ('revision', 'clean_archive_sha256', 'strict_patch_sha256', 'source_sha256', 'library_sha256'):
            original = self.receipt[key]
            self.receipt[key] = 'stale value'
            self.write_receipt()
            with self.subTest(field=key), self.assertRaisesRegex(RuntimeError, 'receipt differs'):
                package.verify_windows_projectm(self.release)
            self.receipt[key] = original


def arm64_library(marker=b'current projectM'):
    data = bytearray(0x4000)
    data[:7] = b'\x7fELF\x02\x01\x01'
    struct.pack_into('<HH', data, 16, 3, 183)
    struct.pack_into('<Q', data, 32, 64)
    struct.pack_into('<HH', data, 54, 56, 2)
    struct.pack_into('<IIQQQQQQ', data, 64, 1, 5, 0, 0, 0, len(data), len(data), 0x4000)
    struct.pack_into('<IIQQQQQQ', data, 120, 0x6474e552, 4, 0x3000, 0x3000, 0, 0x1000, 0x1000, 1)
    data[512:512 + len(marker)] = marker
    return bytes(data)


class AndroidSourceBindingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.install = self.root / 'install'
        (self.install / 'lib').mkdir(parents=True)
        self.library = self.install / 'lib/libprojectM-4.so'
        self.embedded = arm64_library()
        self.library.write_bytes(self.embedded + b'unstripped symbols')
        self.pin = SimpleNamespace(REVISION='current-no-pvr', expected_source_hash=lambda: 'strict-tree')
        self.android = SimpleNamespace(INSTALL=self.install, ABI='arm64-v8a', API=29,
                                       NDK_VERSION='27.0.12077973', PAGE_SIZE=16384)
        self.receipt = {'revision': self.pin.REVISION, 'source_sha256': 'strict-tree',
            'abi': 'arm64-v8a', 'api': 29, 'gles': True, 'ndk': self.android.NDK_VERSION,
            'page_size': 16384, 'relro_alignment_verified': True, 'library_sha256': package.sha(self.library)}
        self.write_receipt()
        self.inputs = patch.object(package, 'android_projectm_inputs', return_value=(self.pin, self.android, Path('llvm-strip')))
        self.inputs.start()
        self.addCleanup(self.inputs.stop)
        self.stripped = patch.object(package, 'stripped_android_sha256', return_value=package.hashlib.sha256(self.embedded).hexdigest())
        self.stripped.start()
        self.addCleanup(self.stripped.stop)
        self.apk = self.root / 'current.apk'
        self.payload = {'lib/arm64-v8a/' + name: self.embedded for name in (
            'libapp.so', 'libflutter.so', 'librust_lib_cross_amp.so', 'libc++_shared.so',
            'libcrossamp_visualization.so', 'libprojectM-4.so')}
        self.write_apk()

    def write_receipt(self):
        (self.install / 'build-receipt.json').write_text(json.dumps(self.receipt))

    def write_apk(self):
        with zipfile.ZipFile(self.apk, 'w') as package:
            for name, data in self.payload.items():
                package.writestr(name, data)

    def test_matching_stripped_library_is_accepted_despite_unstripped_hash_difference(self):
        result = package.verify_android_projectm(self.apk)
        self.assertNotEqual(result['apk_library_sha256'], result['library_sha256'])

    def test_historical_apk_library_is_rejected(self):
        self.payload['lib/arm64-v8a/libprojectM-4.so'] = arm64_library(b'historical PVR library')
        self.write_apk()
        with self.assertRaisesRegex(RuntimeError, 'stale or modified projectM'):
            package.verify_android_projectm(self.apk)

    def test_wrong_source_or_build_receipt_is_rejected(self):
        for key in self.receipt:
            original = self.receipt[key]
            self.receipt[key] = 'stale value'
            self.write_receipt()
            with self.subTest(field=key), self.assertRaisesRegex(RuntimeError, 'receipt differs'):
                package.verify_android_projectm(self.apk)
            self.receipt[key] = original

    def test_missing_jni_renderer_is_rejected(self):
        del self.payload['lib/arm64-v8a/libcrossamp_visualization.so']
        self.write_apk()
        with self.assertRaisesRegex(RuntimeError, 'required ARM64 JNI'):
            package.verify_android_projectm(self.apk)

    def test_unqualified_abi_is_rejected(self):
        self.payload['lib/x86_64/libprojectM-4.so'] = self.embedded
        self.write_apk()
        with self.assertRaisesRegex(RuntimeError, 'unsupported native ABI'):
            package.verify_android_projectm(self.apk)

    def test_wrong_machine_under_arm64_path_is_rejected(self):
        changed = bytearray(self.embedded)
        struct.pack_into('<H', changed, 18, 62)
        self.payload['lib/arm64-v8a/libcrossamp_visualization.so'] = bytes(changed)
        self.write_apk()
        with self.assertRaisesRegex(RuntimeError, 'not an ARM64 ELF'):
            package.verify_android_projectm(self.apk)

    def test_4kib_projectm_load_alignment_is_rejected(self):
        changed = bytearray(self.embedded)
        struct.pack_into('<Q', changed, 112, 4096)
        self.payload['lib/arm64-v8a/libprojectM-4.so'] = bytes(changed)
        self.write_apk()
        with self.assertRaisesRegex(RuntimeError, 'LOAD segment is not 16 KiB'):
            package.verify_android_projectm(self.apk)

    def test_dependency_checks_run_before_build_receipt_or_packaging_writes(self):
        for mode in ('--record-build', None):
            argv = ['package_release.py'] + ([mode] if mode else [])
            with self.subTest(mode=mode), patch.object(package, 'ROOT', self.root), \
                    patch.object(package, 'OUT', self.root / 'out'), patch.object(package, 'version', return_value='test'), \
                    patch.object(package, 'verify_windows_projectm', return_value={}) as windows, \
                    patch.object(package, 'verify_android_projectm', side_effect=RuntimeError('stale APK')) as android, \
                    patch.object(package, 'write_json') as write, patch.object(sys, 'argv', argv):
                with self.assertRaisesRegex(RuntimeError, 'stale APK'):
                    package.main()
                windows.assert_called_once()
                android.assert_called_once()
                write.assert_not_called()


class ReleaseAssessmentTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import release_inventory
        cls.temp = tempfile.TemporaryDirectory(prefix='release-assessment-', dir=REPO / 'build/np6')
        cls.audit = Path(cls.temp.name) / 'audit'
        inventory = release_inventory.Inventory(REPO, cls.audit, ['windows', 'android'])
        inventory.native()
        cls.baseline = {'schema_version': 1, 'platforms': ['windows', 'android'],
                        'components': list(inventory.components.values()), 'blockers': inventory.blockers}

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def setUp(self):
        self.obligations = json.loads(json.dumps(self.baseline))
        self.save()

    def save(self):
        package.write_json(self.audit / 'source-obligations.json', self.obligations)

    def test_complete_source_is_qualified_but_unpublished_and_awaits_owner(self):
        assessment = package.release_assessment(self.audit)
        self.assertEqual(assessment['qualification'], 'qualified')
        self.assertEqual(assessment['sourceCompleteness'], 'complete-audited-scope')
        self.assertEqual(assessment['publication'], 'not-published')
        self.assertEqual(assessment['acceptance'], 'awaiting-owner-acceptance')
        self.assertEqual(assessment['blockers'], [])
        self.assertEqual(len(assessment['unrunAcceptanceLimits']), 5)

    def test_actual_audit_block_is_retained(self):
        block = {'code': 'missing-specific-source', 'component': 'fixture', 'detail': 'Fixture source is absent'}
        self.obligations['blockers'] = [block]
        self.save()
        assessment = package.release_assessment(self.audit)
        self.assertEqual(assessment['qualification'], 'partial')
        self.assertEqual(assessment['blockers'], [block])

    def test_subset_audit_cannot_claim_complete_two_platform_source(self):
        self.obligations['platforms'] = ['windows']
        self.save()
        self.assertEqual(package.release_assessment(self.audit)['sourceCompleteness'], 'incomplete')

    def test_stale_replacement_evidence_requires_fresh_audit(self):
        projectm = next(item for item in self.obligations['components'] if item['id'] == 'projectm')
        projectm['bounded_replacement_evidence']['sha256'] = '0' * 64
        self.save()
        with self.assertRaisesRegex(RuntimeError, 'evidence is stale'):
            package.release_assessment(self.audit)

    def test_stale_source_revision_requires_fresh_audit(self):
        projectm = next(item for item in self.obligations['components'] if item['id'] == 'projectm')
        projectm['derived_revision'] = 'old revision'
        self.save()
        with self.assertRaisesRegex(RuntimeError, 'pins are stale'):
            package.release_assessment(self.audit)

    def test_missing_qualified_ffmpeg_evidence_cannot_claim_complete_source(self):
        ffmpeg = next(item for item in self.obligations['components'] if item['id'] == 'ffmpeg')
        del ffmpeg['qualification']
        self.save()
        assessment = package.release_assessment(self.audit)
        self.assertEqual(assessment['sourceCompleteness'], 'incomplete')
        self.assertIn('source-evidence-incomplete', [item['code'] for item in assessment['blockers']])

    def test_publishable_refuses_before_any_build_or_artifact_write(self):
        with patch.object(sys, 'argv', ['package_release.py', '--publishable']), \
                patch.object(package, 'verify_windows_projectm') as windows, patch.object(package, 'write_json') as write:
            with self.assertRaisesRegex(RuntimeError, 'Explicit final owner acceptance'):
                package.main()
            windows.assert_not_called()
            write.assert_not_called()

    def test_source_only_preserves_standalone_semantics(self):
        output = Path(self.temp.name) / 'source-only'
        def source(artifacts, audit, version):
            path = artifacts / f'CrossAmp-{version}-source-companion.zip'
            path.write_bytes(b'fixture zip')
            return path
        with patch.object(sys, 'argv', ['package_release.py', '--source-only', '--audit', str(self.audit), '--source-output', str(output)]), \
                patch.object(package, 'source_companion', side_effect=source), patch.object(package, 'version', return_value='0.1.0-rc.2'), \
                patch.object(package, 'run', return_value='fixture'), patch.object(package, 'verify_windows_projectm') as windows:
            package.main()
            windows.assert_not_called()
        metadata = json.loads((output / 'source-package.json').read_text(encoding='utf8'))
        self.assertEqual(metadata['file'], 'CrossAmp-0.1.0-rc.2-source-companion.zip')
        self.assertEqual(metadata['qualification'], 'qualified')
        self.assertEqual(metadata['publication'], 'not-published')


if __name__ == '__main__':
    unittest.main()
