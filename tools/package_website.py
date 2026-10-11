"""Build/check and archive the local bilingual site with verified partial downloads."""
import json
import subprocess

from package_release import OUT, ROOT, sha, version, write_json, zip_tree

for script in ('website/build.mjs', 'website/verify.mjs'):
    subprocess.run(['node', script], cwd=ROOT, check=True)

dist = ROOT / 'website/dist'
manifest = json.loads((dist / 'release-manifest.json').read_text(encoding='utf8'))
expected = set(('index.html', 'privacy.html', 'legal.html', 'brand-concepts.html',
                'styles.css', 'site.js', 'release-contract.mjs', 'LICENSE.txt',
                'release-manifest.json'))
expected.update('brand/' + name for name in (
    'crossamp-mark.svg', 'crossamp-mark.png', 'crossamp-mark-mono.svg',
    'crossamp-app-icon.svg', 'crossamp-app-icon.png', 'favicon.ico',
    'apple-touch-icon.png', 'crossamp-social.svg', 'crossamp-social.png',
    'brand-guide.md', 'rights-registry.md'))
expected.update('brand/concepts/' + name for name in
                ('crossflow.svg', 'dual-orbit.svg', 'signal-gate.svg'))
expected.update(('media/texture.png', 'media/rights.json'))
for entry in manifest['artifacts'] + manifest.get('supplements', []):
    if entry['status'] != 'available':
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

archive = OUT / ('CrossAmp-' + version() + '-website-local.zip')
zip_tree(dist, archive)
receipt = {'qualification': 'partial', 'publication': 'local-only',
           'path': archive.relative_to(ROOT).as_posix(),
           'bytes': archive.stat().st_size, 'sha256': sha(archive),
           'files': sorted(actual)}
write_json(OUT / 'website-package.json', receipt)
print(json.dumps({key: value for key, value in receipt.items() if key != 'files'}))
