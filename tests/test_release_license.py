"""MPL application source and dependency-only release boundaries, without builds."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import package_dependency_materials as dependencies
import package_release as package
import prepare_beta_release as beta
import release_inventory as inventory


class ApplicationLicenseTests(unittest.TestCase):
    def test_inventory_and_spdx_distinguish_application_from_assets(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)
            audit = inventory.Inventory(ROOT, output, ['windows'])
            app = audit.component('crossamp', 'CrossAmp', audit.version, scopes=['runtime'])
            audit.application_component(app, ROOT)
            for ecosystem, paths in [('cargo', inventory.LOCAL_CARGO), ('pub', inventory.LOCAL_PUB)]:
                for name, relative in paths.items():
                    item = audit.component(ecosystem + '-' + name, name, '1.0', ecosystem=ecosystem,
                                           declared_license='MPL-2.0', scopes=['runtime'])
                    audit.application_component(item, ROOT / relative)
                    self.assertNotIn('source_material', item)
            audit.bundled_assets()
            audit.finish()
            self.assertEqual(sum(a.get('declared_license') == 'MIT' for a in audit.assets), 5)
            self.assertEqual(sum(a.get('declared_license') == 'LGPL-2.1-or-later' for a in audit.assets), 5)
            sbom = json.loads((output / 'sbom.spdx.json').read_text(encoding='utf8'))
            self.assertEqual(sum(f['licenseConcluded'] == 'MIT' for f in sbom['files']), 5)
            for item in sbom['packages']:
                self.assertEqual(item['licenseDeclared'], 'MPL-2.0')
                self.assertEqual(item['downloadLocation'], 'NOASSERTION')
                self.assertIn('CrossAmp-source.zip', item['sourceInfo'])
            self.assertEqual((output / 'notices/crossamp/LICENSE').read_bytes(), (ROOT / 'LICENSE').read_bytes())
            with self.assertRaisesRegex(RuntimeError, 'Unreviewed local package'):
                audit.application_component({'name': 'third_party', 'ecosystem': 'pub'}, ROOT)

    def test_dependency_only_kit_preserves_legacy_and_excludes_own_notices(self):
        for version in ('0.1.0-rc.2', '0.1.0-rc.3'):
            self.assertIn('old application MIT', dependencies.dependency_readme(version))
            with self.assertRaisesRegex(RuntimeError, 'Frozen version'):
                package.require_new_release(version)
        current = dependencies.dependency_readme('0.2.0')
        self.assertIn('CrossAmp-source.zip', current)
        self.assertNotIn('private CrossAmp', current)
        self.assertNotIn('old application MIT', current)
        self.assertFalse(dependencies.selected('notices/cargo-skin_engine-0.2.1/LICENSE'))
        self.assertTrue(dependencies.selected('notices/cargo-symphonia-0.5.5/LICENSE'))

    def test_source_must_match_verified_binary_and_pass_export_review(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(beta, 'ROOT', Path(folder)), \
                patch.object(beta, 'run', return_value='head'), patch.object(beta, 'source_digest', return_value='digest'):
            record = {'applicationLicense': 'MPL-2.0', 'applicationSourceRequired': 'CrossAmp-source.zip',
                      'sourceCommit': 'head', 'sourceDigest': 'digest'}
            with self.assertRaisesRegex(RuntimeError, 'Missing or linked'):
                beta.checked_application_source(record, record)
            archive = Path(folder) / 'build/public-source/CrossAmp-source.zip'
            archive.parent.mkdir(parents=True)
            archive.write_bytes(b'fixture')
            with self.assertRaisesRegex(RuntimeError, 'does not match'):
                beta.checked_application_source(record, dict(record, sourceCommit='older'))
            exporter = Mock()
            with patch.dict(sys.modules, export_public_source=exporter):
                exporter.verify_archive.side_effect = ValueError('unreviewed')
                with self.assertRaisesRegex(ValueError, 'unreviewed'):
                    beta.checked_application_source(record, record)
                exporter.verify_archive.side_effect = None
                entry = beta.checked_application_source(record, record)
                exporter.verify_archive.assert_called_with(archive)
                self.assertEqual(beta.checked_artifact(entry), archive)
                archive.write_bytes(b'changed')
                with self.assertRaisesRegex(RuntimeError, 'Changed or unsafe'):
                    beta.checked_artifact(entry)


if __name__ == '__main__':
    unittest.main()
