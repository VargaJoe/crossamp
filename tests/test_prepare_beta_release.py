"""Publication selection must reject stale proof and preserve existing outputs."""
import hashlib
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parent.parent / 'tools'
sys.path.insert(0, str(TOOLS))
spec = importlib.util.spec_from_file_location('prepare_beta_release', TOOLS / 'prepare_beta_release.py')
beta = importlib.util.module_from_spec(spec)
spec.loader.exec_module(beta)


class PublicBetaSelectionTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.out = self.root / 'build/audit'
        self.out.mkdir(parents=True)
        self.public = self.root / 'build/public.1'
        self.ver = '0.2.0-rc.1'
        self.entries = []
        for kind, platform, suffix in (
                ('portable', 'windows-x64', '-windows-x64-portable.zip'),
                ('installer', 'windows-x64', '-windows-x64-setup.exe'),
                ('apk', 'android-arm64', '-android-arm64.apk'),
                ('source-companion', 'all', '-source-companion.zip')):
            name = 'CrossAmp-' + self.ver + suffix
            path = self.out / name
            data = kind.encode()
            path.write_bytes(data)
            self.entries.append({'kind': kind, 'platform': platform, 'filename': name,
                'path': path.relative_to(self.root).as_posix(), 'bytes': len(data),
                'sha256': hashlib.sha256(data).hexdigest()})
        self.verification = {'artifactsSha256': {e['filename']: e['sha256'] for e in self.entries},
            'android': {'versionName': self.ver, 'versionCode': 16,
                        'signatureVerified': True, 'zip16KiBAligned': True}}
        self.manifest = {'version': self.ver, 'qualification': 'qualified',
            'sourceCompleteness': 'complete-audited-scope', 'blockers': [],
            'artifacts': self.entries, 'verification': self.verification}
        for name, value in (('ROOT', self.root), ('OUT', self.out)):
            mock = patch.object(beta, name, value)
            mock.start()
            self.addCleanup(mock.stop)
        mock = patch.object(beta, 'version', return_value=self.ver)
        mock.start()
        self.addCleanup(mock.stop)

    def save(self):
        for name, value in (('release-manifest.json', self.manifest),
                            ('verification.json', self.verification)):
            (self.out / name).write_text(json.dumps(value), encoding='utf8')

    def test_selects_reviewed_source_for_both_delivery_modes(self):
        import export_public_source as export
        payload = export.snapshot()
        archive = self.root / 'build/public-source/CrossAmp-source.zip'
        archive.parent.mkdir(parents=True)
        archive.write_bytes(payload)
        for record in (self.verification, self.manifest):
            record.update(applicationLicense='LicenseRef-CrossAmp-1.0', applicationSourceRequired=archive.name,
                          sourceCommit=beta.run(['git', 'rev-parse', 'HEAD']), sourceDigest='fixture')
        self.save()

        def dependency_kit(source, dest, **kwargs):
            dest.write_bytes(b'fixture')
            return {'bytes': dest.stat().st_size, 'sha256': beta.sha(dest)}

        with patch.object(beta, 'assemble', side_effect=dependency_kit), \
                patch.object(beta, 'source_digest', return_value='fixture'), patch('builtins.print'):
            beta.prepare(self.public)
        staged = self.root / 'website/public'
        self.assertEqual(len(list(self.public.iterdir())), 6)
        for folder in (staged / 'downloads', self.public):
            self.assertEqual((folder / archive.name).read_bytes(), payload)
            self.assertFalse(any(folder.glob('*source-companion*')))
        release = self.root / 'website/releases' / (self.ver + '.json')
        self.assertEqual((staged / 'release-manifest.json').read_bytes(), release.read_bytes())
        self.assertEqual(json.loads(release.read_text(encoding='utf8'))['applicationLicense'], 'LicenseRef-CrossAmp-1.0')

    def test_repackaged_manifest_cannot_reuse_previous_verification(self):
        self.manifest.pop('verification')
        self.save()
        with self.assertRaisesRegex(RuntimeError, 'Verification must bind'):
            beta.prepare(self.public)
        self.assertFalse(self.public.exists())

    def test_existing_dotted_receipt_is_preserved_before_staging(self):
        receipt = self.public.with_name(self.public.name + '.json')
        receipt.write_text('existing proof', encoding='utf8')
        self.save()
        with self.assertRaisesRegex(RuntimeError, 'receipt is preserved'):
            beta.prepare(self.public)
        self.assertEqual(receipt.read_text(encoding='utf8'), 'existing proof')
        self.assertFalse(self.public.exists())

    def test_wrong_platform_is_rejected_before_output(self):
        self.entries[0]['platform'] = 'android-arm64'
        self.save()
        with self.assertRaisesRegex(RuntimeError, 'Unexpected application'):
            beta.prepare(self.public)
        self.assertFalse(self.public.exists())

    def test_wrong_source_version_is_rejected_before_output(self):
        self.entries[-1]['filename'] = 'CrossAmp-0.1.0-rc.2-source-companion.zip'
        self.verification['artifactsSha256'] = {e['filename']: e['sha256'] for e in self.entries}
        self.save()
        with self.assertRaisesRegex(RuntimeError, 'Source companion must match'):
            beta.prepare(self.public)
        self.assertFalse(self.public.exists())


if __name__ == '__main__':
    unittest.main()
