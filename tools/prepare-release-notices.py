"""Copy generated notices and complete licence texts into ignored offline assets."""
from pathlib import Path
import hashlib
import json
import sys

root = Path(__file__).resolve().parent.parent
audit = root / (sys.argv[1] if len(sys.argv) > 1 else 'build/release-readiness/audit')
destination = root / 'assets/release-notices'
destination.mkdir(parents=True, exist_ok=True)
evidence = json.loads((audit / 'source-obligations.json').read_text(encoding='utf8'))
components = [item for item in evidence['components'] if 'runtime' in item['scopes']]
# This index is independent of existing/final binary inventory, timestamps and
# stale build blockers. The final companion separately reports artifact evidence.
index = ['CrossAmp runtime dependency notices', '',
         'Licence evidence; this is not a compliance certification.',
         'Complete copied licence texts can be read offline in About.',
         'Exact library source/patch/build materials accompany the release separately.',
         'Symphonia/MPL source is supplied as checksum-verified .crate archives in',
         'source/materials/cargo/ in the companion. projectM source/recipes are included.',
         'The source companion and final artifact qualification are recorded separately.',
         'See the matching release inventory for unresolved distribution obligations.', '']
notice_paths = set()
for item in components:
    index += [item['name'] + ' ' + item['version'],
              'Licence: ' + item.get('declared_license', 'NOASSERTION'),
              'Origin: ' + item.get('source_url', 'unresolved')]
    for notice in item['notices']:
        index.append('Full companion notice: ' + notice['path'])
        notice_paths.add(notice['path'])
    if item.get('source_material'):
        index.append('Companion source: ' + item['source_material']['path'])
    index.append('')
(destination / 'THIRD_PARTY_NOTICES.txt').write_text('\n'.join(index) + '\n', encoding='utf8')
parts = ['CrossAmp release dependency licence texts\n\n']
seen = set()
for name in sorted(notice_paths):
    source = audit / name
    if source.is_file():
        data = source.read_bytes()
        fingerprint = hashlib.sha256(data).hexdigest()
        if fingerprint in seen:
            continue
        seen.add(fingerprint)
        parts += ['\n' + '=' * 72 + '\n' + source.relative_to(audit).as_posix() + '\n' + '=' * 72 + '\n',
                  source.read_text(encoding='utf8', errors='replace'), '\n']
(destination / 'LICENSE_TEXTS.txt').write_text(''.join(parts), encoding='utf8')
print('Generated two offline notice assets; no source archives or credentials embedded.')
