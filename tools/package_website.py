"""Build/check and archive the local bilingual website; never deploy it."""
import argparse
import json
import subprocess
import uuid

from release_inventory import APPLICATION_LICENSE
from package_release import OUT, ROOT, sha, version, write_json, zip_tree

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--external-downloads', action='store_true')
parser.add_argument('--manifest', help='Reviewed external-link manifest, relative to the repository root or absolute')
args = parser.parse_args()
if args.manifest and not args.external_downloads:
    parser.error('--manifest requires --external-downloads')
mode = ['--external-downloads'] if args.external_downloads else []
subprocess.run(['node', 'website/build.mjs', *mode,
                *(['--manifest', args.manifest] if args.manifest else [])], cwd=ROOT, check=True)
subprocess.run(['node', 'website/verify.mjs', *mode], cwd=ROOT, check=True)

dist = ROOT / 'website' / ('dist-external' if args.external_downloads else 'dist')
manifest = json.loads((dist / 'release-manifest.json').read_text(encoding='utf8'))
expected = set(('index.html', 'privacy.html', 'legal.html', 'brand.html',
                'styles.css', 'site.js', 'release-contract.mjs', 'consent.js', 'analytics.js', 'analytics.css',
                'release-manifest.json', 'sitemap.xml', 'robots.txt', 'hu/sitemap.xml', 'hu/robots.txt'))
expected.update(f'{language}/{page}' for language in ('en', 'hu')
                for page in ('index.html', 'privacy.html', 'legal.html', 'brand.html'))
dependency = json.loads((ROOT / 'website/dependency-materials.json').read_text(encoding='utf8'))
dependency_file = 'compliance/' + dependency['filename']
if (dist / dependency_file).is_file():
    if (dist / dependency_file).stat().st_size != dependency['bytes'] or sha(dist / dependency_file) != dependency['sha256']:
        raise RuntimeError('Dependency materials changed before archival')
    expected.add(dependency_file)
for entry in manifest.get('supplements', []):
    if entry.get('kind') == 'windows-installer':
        continue
    if (entry.get('kind') != 'corresponding-source' or
            manifest.get('applicationLicense') not in {'MPL-2.0', APPLICATION_LICENSE} or
            entry.get('filename') != 'CrossAmp-source.zip' or entry.get('file') != 'downloads/CrossAmp-source.zip'):
        raise RuntimeError('Unexpected public website supplement')
expected.update('brand/' + name for name in (
    'crossamp-mark.svg', 'crossamp-mark.png', 'crossamp-mark-mono.svg',
    'crossamp-app-icon.svg', 'crossamp-app-icon.png', 'favicon.ico',
    'apple-touch-icon.png', 'crossamp-social-en.svg', 'crossamp-social-en.png', 'crossamp-social-hu.svg', 'crossamp-social-hu.png'))
expected.update(('media/stereo-aurora.png', 'media/rights.json', 'media/windows-player.png',
                 'media/android-player.png', 'media/crossamp.mp4', 'media/night-shift.wsz',
                 'media/halo-drift.milk', 'media/silkwave.milk', 'media/silkwave.webp'))
# Admit only the exact routing file derived from validated build configuration.
# Capture these public values; do not print environment contents to the console.
redirects = subprocess.run(['node', '--input-type=module', '--eval',
    "import {siteRedirects} from './website/site-routing.mjs'; process.stdout.write(siteRedirects(process.env));"],
    cwd=ROOT, check=True, stdout=subprocess.PIPE).stdout
if redirects:
    if (dist / '_redirects').read_bytes() != redirects:
        raise RuntimeError('Website host redirects changed before archival')
    expected.add('_redirects')
for entry in manifest['artifacts'] + manifest.get('supplements', []):
    if entry['status'] != 'available':
        continue
    if args.external_downloads:
        if not entry.get('downloadPage'):
            raise RuntimeError('External website contains a file without a public download page')
        continue
    expected.add(entry['file'])
    artifact = dist / entry['file']
    if artifact.stat().st_size != entry['bytes'] or sha(artifact) != entry['sha256']:
        raise RuntimeError('Website download changed before archival')
actual = set()
for path in dist.rglob('*'):
    if path.is_symlink() or path.is_junction():
        raise RuntimeError('Website archive may not contain links/junctions')
    if path.is_file():
        actual.add(path.relative_to(dist).as_posix())
if actual != expected:
    raise RuntimeError('Website output differs from the explicit archive allowlist')

archive_dir = OUT / 'website-packages' / uuid.uuid4().hex
archive_dir.mkdir(parents=True)
archive = archive_dir / ('CrossAmp-' + version() + ('-website-external.zip' if args.external_downloads else '-website-local.zip'))
zip_tree(dist, archive)
receipt = {'qualification': 'partial', 'publication': 'local-only',
           'mode': 'external-download-pages' if args.external_downloads else 'bundled-downloads',
           'remotePayloadVerification': 'not-performed-by-website-packager',
           'externalDownloadPages': sum(e['status'] == 'available' for e in manifest['artifacts'] + manifest.get('supplements', [])) if args.external_downloads else 0,
           'path': archive.relative_to(ROOT).as_posix(),
           'bytes': archive.stat().st_size, 'sha256': sha(archive),
           'files': sorted(actual)}
write_json(archive_dir / 'website-package.json', receipt)
write_json(OUT / ('website-external-package.json' if args.external_downloads else 'website-package.json'), receipt)
print(json.dumps({key: value for key, value in receipt.items() if key != 'files'}))
