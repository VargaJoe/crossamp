"""Copy generated notices and complete licence texts into ignored offline assets."""
from pathlib import Path
import hashlib
import json
import sys
from release_inventory import (APPLICATION_ARCHIVE, APPLICATION_LICENSE, ARTWORK_LICENSE,
                               ARTWORK_PATH, application_license, application_source, checked_license)

root = Path(__file__).resolve().parent.parent
audit = root / (sys.argv[1] if len(sys.argv) > 1 else 'build/release-readiness/audit')
destination = root / 'assets/release-notices'
destination.mkdir(parents=True, exist_ok=True)
evidence = json.loads((audit / 'source-obligations.json').read_text(encoding='utf8'))
components = [item for item in evidence['components'] if 'runtime' in item['scopes']]
if not any(item['id'] == 'crossamp' and item.get('declared_license') == APPLICATION_LICENSE
           for item in components) or (audit / 'notices/crossamp/LICENSE').read_bytes() != application_license(root):
    raise SystemExit('Regenerate the inventory for this CrossAmp source tree first.')
artwork_notice = 'notices/crossamp/CrossAmp-artwork.txt'
if (audit / artwork_notice).read_bytes() != checked_license(root, ARTWORK_PATH):
    raise SystemExit('Regenerate the inventory for the current artwork license first.')
# This index is independent of existing/final binary inventory, timestamps and
# stale build blockers. The final companion separately reports artifact evidence.
index = [f'CrossAmp application: {APPLICATION_LICENSE}',
         f'Application source: {APPLICATION_ARCHIVE} alongside the matching release.',
         '', 'CrossAmp runtime dependency notices', '',
         'Licence evidence; this is not a compliance certification.',
         'Complete copied licence texts can be read offline in About.',
         'Exact library source/patch/build materials accompany the release separately.',
         'Symphonia/MPL source is supplied as checksum-verified .crate archives in',
         'source/materials/cargo/ in the companion. projectM source/recipes are included.',
         'The source companion and final artifact qualification are recorded separately.',
         'See the matching release inventory for unresolved distribution obligations.', '']
source = application_source(evidence['platforms'], evidence['commit'])
if evidence['platforms'] == ['linux']:
    index = [f'CrossAmp application: {APPLICATION_LICENSE}',
             f'CrossAmp artwork, skins and visualizations: {ARTWORK_LICENSE}',
             f'Artwork license: {artwork_notice}',
             f'Local Linux build based on {source}',
             '', 'CrossAmp runtime dependency notices', '',
             'Local dependency inventory. System libraries and FFmpeg are supplied by the distribution.',
             'Run bash tools/linux/build.sh in the matching checkout to regenerate build/linux/notices.', '']
notice_paths = {artwork_notice}
for item in components:
    index += [item['name'] + ' ' + item['version'],
              'Licence: ' + item.get('declared_license', 'NOASSERTION'),
              'Origin: ' + (source + ' / ' + item['source_path']
                            if item.get('first_party') else item.get('source_url', 'unresolved'))]
    for notice in item['notices']:
        if notice['path'].startswith('notices/flutter-generated/'):
            # A pre-build audit may describe the previous signed release.
            # About opens the actual Flutter bundle's NOTICES.Z directly.
            continue
        index.append('Full companion notice: ' + notice['path'])
        notice_paths.add(notice['path'])
    if item.get('source_material'):
        index.append('Companion source: ' + item['source_material']['path'])
    index.append('')
(destination / 'THIRD_PARTY_NOTICES.txt').write_text('\n'.join(index) + '\n', encoding='utf8')
parts = ['CrossAmp release dependency licence texts\n\n']
seen = set()
for name in sorted(notice_paths):
    notice_file = audit / name
    if notice_file.is_file():
        data = notice_file.read_bytes()
        fingerprint = hashlib.sha256(data).hexdigest()
        if fingerprint in seen:
            continue
        seen.add(fingerprint)
        parts += ['\n' + '=' * 72 + '\n' + notice_file.relative_to(audit).as_posix() + '\n' + '=' * 72 + '\n',
                  notice_file.read_text(encoding='utf8', errors='replace'), '\n']
(destination / 'LICENSE_TEXTS.txt').write_text(''.join(parts), encoding='utf8')
print('Generated two offline notice assets; no source archives or credentials embedded.')
