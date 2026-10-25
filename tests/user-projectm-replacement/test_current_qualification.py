"""Current evidence must match every source pin before closing a platform gate."""
from copy import deepcopy
import hashlib
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / 'tools'))
import release_inventory

QUALIFICATION = REPO / 'tests/user-projectm-replacement/qualification.json'


class EndNativeEvidencePhase(Exception):
    pass


class EvidenceInventory(release_inventory.Inventory):
    def __init__(self):
        self.root, self.platforms = REPO, ['windows', 'android']
        self.components, self.blockers = {}, []

    def component(self, ident, *args, **kwargs):
        if ident not in ('projectm', 'glew'):
            raise EndNativeEvidencePhase()
        return super().component(ident, *args, **kwargs)

    def copy(self, source, relative):
        return {'path': relative, 'sha256': hashlib.sha256(source.read_bytes()).hexdigest()}

    def projectm_vendors(self, *args):
        pass


class CurrentQualificationTests(unittest.TestCase):
    def setUp(self):
        self.proof = json.loads(QUALIFICATION.read_text(encoding='utf8'))
        self.proof['current_source']['windows']['rebuild_replacement_verified'] = True
        self.proof['current_source']['android']['rebuild_replacement_verified'] = False

    def inventory(self):
        proof = deepcopy(self.proof)
        original = release_inventory.json_file
        def read(path):
            return deepcopy(proof) if path == QUALIFICATION else original(path)
        inventory = EvidenceInventory()
        with patch.object(release_inventory, 'json_file', side_effect=read), \
                patch.object(release_inventory, 'clean_projectm_files', return_value={}):
            with self.assertRaises(EndNativeEvidencePhase):
                inventory.native()
        blocked = {row['platform'] for row in inventory.blockers if row['code'] == 'projectm-replacement-unverified'}
        return blocked, inventory.components['projectm']['replacement_verification']

    def test_only_verified_platform_closes(self):
        blocked, details = self.inventory()
        self.assertEqual(blocked, {'android'})
        self.assertIs(details['windows']['verified'], True)
        self.assertIs(details['android']['verified'], False)

    def test_every_current_source_pin_is_required_and_must_match(self):
        for key in ('projectm_revision', 'source_archive_sha256', 'strict_patch_sha256',
                    'strict_source_sha256', 'sanitizer_manifest_sha256'):
            original = self.proof['current_source'][key]
            for replacement in (None, 'wrong source'):
                with self.subTest(pin=key, value=replacement):
                    self.proof['current_source'][key] = replacement
                    blocked, details = self.inventory()
                    self.assertEqual(blocked, {'windows', 'android'})
                    self.assertIs(details['windows']['source_pins_match'], False)
            self.proof['current_source'][key] = original

    def test_false_missing_or_truthy_non_boolean_is_not_verification(self):
        for value in (False, None, 'true', 1):
            with self.subTest(value=value):
                self.proof['current_source']['windows']['rebuild_replacement_verified'] = value
                self.assertEqual(self.inventory()[0], {'windows', 'android'})
        del self.proof['current_source']['windows']['rebuild_replacement_verified']
        self.assertEqual(self.inventory()[0], {'windows', 'android'})

    def test_unknown_schema_cannot_close_current_gate(self):
        for value in (None, 1, 3, '2'):
            with self.subTest(schema=value):
                self.proof['schema_version'] = value
                self.assertEqual(self.inventory()[0], {'windows', 'android'})

    def test_missing_current_record_cannot_inherit_historical_success(self):
        self.proof['windows']['rebuild_replacement_verified'] = True
        for value in (None, {}, []):
            with self.subTest(current=value):
                self.proof['current_source'] = value
                self.assertEqual(self.inventory()[0], {'windows', 'android'})
        del self.proof['current_source']
        self.assertEqual(self.inventory()[0], {'windows', 'android'})


if __name__ == '__main__':
    unittest.main()
