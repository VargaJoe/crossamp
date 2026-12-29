"""CrossAmp application source and dependency-only release boundaries, without builds."""
import gzip
import json
from zipfile import ZipFile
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
                                           declared_license='LicenseRef-CrossAmp-2.0', scopes=['runtime'])
                    audit.application_component(item, ROOT / relative)
                    self.assertNotIn('source_material', item)
            audit.bundled_assets()
            audit.finish()
            self.assertEqual(sum(a.get('declared_license') == inventory.ARTWORK_LICENSE for a in audit.assets), 5)
            self.assertEqual(sum(a.get('declared_license') == 'LGPL-2.1-or-later' for a in audit.assets), 5)
            sbom = json.loads((output / 'sbom.spdx.json').read_text(encoding='utf8'))
            self.assertEqual(sum(f['licenseConcluded'] == inventory.ARTWORK_LICENSE for f in sbom['files']), 5)
            extracted = {entry['licenseId']: entry['extractedText']
                         for entry in sbom['hasExtractedLicensingInfos']}
            self.assertEqual(extracted[inventory.APPLICATION_LICENSE], (ROOT / 'LICENSE').read_text())
            self.assertEqual(extracted[inventory.ARTWORK_LICENSE], (ROOT / inventory.ARTWORK_PATH).read_text())
            for item in sbom['packages']:
                self.assertEqual(item['licenseDeclared'], 'LicenseRef-CrossAmp-2.0')
                self.assertEqual(item['downloadLocation'], 'NOASSERTION')
                self.assertIn('CrossAmp-source.zip', item['sourceInfo'])
            self.assertEqual((output / 'notices/crossamp/LICENSE').read_bytes(), (ROOT / 'LICENSE').read_bytes())
            with self.assertRaisesRegex(RuntimeError, 'Unreviewed local package'):
                audit.application_component({'name': 'third_party', 'ecosystem': 'pub'}, ROOT)

    def test_linux_build_references_its_checkout_and_both_offline_licenses(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)
            audit = inventory.Inventory(ROOT, output, ['linux'])
            app = audit.component('crossamp', 'CrossAmp', audit.version, scopes=['runtime'])
            audit.application_component(app, ROOT)
            audit.bundled_assets()
            audit.finish()
            revision = 'https://github.com/VargaJoe/crossamp/tree/' + audit.commit
            for name in ('THIRD_PARTY_NOTICES.txt', 'sbom.spdx.json', 'source-obligations.json'):
                data = (output / name).read_text(encoding='utf8')
                self.assertIn(revision, data)
                self.assertNotIn(inventory.APPLICATION_ARCHIVE, data)
            for path in ('LICENSE', inventory.ARTWORK_PATH):
                notice = output / 'notices/crossamp' / Path(path).name
                self.assertEqual(notice.read_bytes(), (ROOT / path).read_bytes())

    def test_skin_embeds_current_artwork_terms(self):
        with ZipFile(ROOT / 'extras/night-shift/CrossAmp - Night Shift.wsz') as skin:
            self.assertEqual(skin.read('LICENSE.txt'), (ROOT / inventory.ARTWORK_PATH).read_bytes())

    def test_binary_notices_reject_stale_grants_but_allow_mpl_dependencies(self):
        code = (ROOT / 'LICENSE').read_bytes()
        artwork = (ROOT / inventory.ARTWORK_PATH).read_bytes()
        with tempfile.TemporaryDirectory() as folder, patch.object(package, 'ROOT', Path(folder)):
            root = Path(folder)
            (root / 'LICENSE').write_bytes(code)
            (root / 'licenses').mkdir()
            (root / inventory.ARTWORK_PATH).write_bytes(artwork)
            offline = root / 'assets/release-notices'
            offline.mkdir(parents=True)
            for kind, prefix in [('portable', 'data/'), ('apk', 'assets/')]:
                base = prefix + 'flutter_assets/'
                files = {'LICENSE.txt': code,
                         'RUNTIME_USE_TERMS.txt': b'LicenseRef-CrossAmp-2.0 CrossAmp-source.zip',
                         'licenses/crossamp/CrossAmp-artwork.txt': artwork,
                         base + 'LICENSE': code, base + inventory.ARTWORK_PATH: artwork,
                         base + 'NOTICES.Z': gzip.compress(b'cross_amp\n' + code)}
                for name, contents in [('THIRD_PARTY_NOTICES.txt', b'Symphonia MPL-2.0'),
                                       ('LICENSE_TEXTS.txt', code + artwork + b'Mozilla Public License Version 2.0')]:
                    (offline / name).write_bytes(contents)
                    files[base + 'assets/release-notices/' + name] = contents
                archive = Mock()
                archive.read.side_effect = files.__getitem__
                package.verify_application_notices(archive, kind)
                for path, stale in [(base + inventory.ARTWORK_PATH, b'MIT License'),
                                    (base + 'NOTICES.Z', gzip.compress(b'cross_amp\nCrossAmp Code License 1.0')),
                                    (base + 'NOTICES.Z', gzip.compress(b'cross_amp\nMozilla Public License Version 2.0'))]:
                    with self.subTest(kind=kind, path=path), patch.dict(files, {path: stale}):
                        with self.assertRaises(RuntimeError):
                            package.verify_application_notices(archive, kind)

    def test_windows_projectm_notices_ignore_cached_assets_and_reject_extra_files(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(package, 'ROOT', Path(folder)):
            root = Path(folder)
            cache = root / 'build/projectm-4.1.8/install/share/source/projectM'
            for path in ('build/archive', 'tests/recipe', 'assets/visualizations/NOTICE.md',
                         'assets/visualizations/licenses/CrossAmp-MIT.txt'):
                (cache / path).parent.mkdir(parents=True, exist_ok=True)
                (cache / path).write_bytes(b'cached')
            for path in (inventory.ARTWORK_PATH, 'assets/visualizations/NOTICE.md',
                         'assets/visualizations/licenses/SOURCE_MANIFEST.json',
                         'assets/visualizations/licenses/projectM-COPYING.txt'):
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).write_bytes((ROOT / path).read_bytes())
            staging = root / 'portable'
            package.stage_projectm_materials(staging)
            target = root / 'portable.zip'
            package.zip_tree(staging, target)
            with ZipFile(target) as archive:
                package.verify_projectm_notices(archive)
                self.assertEqual(archive.read('data/projectM-source/tests/recipe'), b'cached')
                self.assertFalse(any(name.endswith('/CrossAmp-MIT.txt') for name in archive.namelist()))
            for path in ('data/projectM/NOTICE.md', inventory.ARTWORK_PATH,
                         'data/projectM-source/assets/visualizations/licenses/CrossAmp-MIT.txt'):
                with self.subTest(path=path):
                    (staging / path).write_bytes(b'cached')
                    package.zip_tree(staging, target)
                    with ZipFile(target) as archive, self.assertRaisesRegex(RuntimeError, 'projectM (artwork )?notice'):
                        package.verify_projectm_notices(archive)
                    package.stage_projectm_materials(staging)

    def test_dependency_only_kit_preserves_legacy_and_excludes_own_notices(self):
        for version in ('0.1.0-rc.2', '0.1.0-rc.3'):
            self.assertIn('old application MIT', dependencies.dependency_readme(version))
            with self.assertRaisesRegex(RuntimeError, 'Frozen version'):
                package.require_new_release(version)
        self.assertIn('(MPL-2.0)', dependencies.dependency_readme('0.1.0-rc.4'))
        for version in ('0.1.0-rc.5', '0.1.0-rc.6'):
            self.assertIn('CrossAmp Code License 1.0', dependencies.dependency_readme(version))
            with self.assertRaisesRegex(RuntimeError, 'Frozen version'):
                package.require_new_release(version)
        current = dependencies.dependency_readme('0.2.0')
        self.assertIn('CrossAmp Code License 2.0', current)
        self.assertFalse(dependencies.selected('notices/crossamp/CrossAmp-artwork.txt'))
        self.assertIn('CrossAmp-source.zip', current)
        self.assertNotIn('private CrossAmp', current)
        self.assertNotIn('old application MIT', current)
        self.assertFalse(dependencies.selected('notices/cargo-skin_engine-0.2.1/LICENSE'))
        self.assertTrue(dependencies.selected('notices/cargo-symphonia-0.5.5/LICENSE'))

    def test_source_must_match_verified_binary_and_pass_export_review(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(beta, 'ROOT', Path(folder)), \
                patch.object(beta, 'run', return_value='head'), patch.object(beta, 'source_digest', return_value='digest'):
            record = {'applicationLicense': 'LicenseRef-CrossAmp-2.0', 'applicationSourceRequired': 'CrossAmp-source.zip',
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
