"""Prepare an explicit public beta upload set; never publish or deploy.

The ordinary packager also writes private source evidence. This tool selects
only the three application files, a freshly pinned dependency-only kit and its
checksums. The complete artifacts/downloads directories are not public inputs.
"""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import shutil

from package_dependency_materials import assemble
from package_release import ROOT, OUT, sha, version, write_json


def checked_artifact(entry):
    path = ROOT / entry['path']
    if (not path.resolve().is_relative_to((ROOT / 'build').resolve()) or
            path.is_symlink() or path.is_junction() or not path.is_file() or
            path.name != entry['filename'] or path.stat().st_size != entry['bytes'] or
            sha(path) != entry['sha256']):
        raise RuntimeError('Changed or unsafe release artifact: ' + entry['filename'])
    return path


def prepare(output):
    manifest = json.loads((OUT / 'release-manifest.json').read_text(encoding='utf8'))
    verification = json.loads((OUT / 'verification.json').read_text(encoding='utf8'))
    ver = version()
    if (manifest['version'] != ver or manifest['qualification'] != 'qualified' or
            manifest['sourceCompleteness'] != 'complete-audited-scope' or manifest['blockers']):
        raise RuntimeError('Current source/package assessment must pass before public selection')
    if (manifest.get('verification') != verification or
            verification.get('artifactsSha256') != {
                entry['filename']: entry['sha256'] for entry in manifest['artifacts']}):
        raise RuntimeError('Verification must bind the current package manifest and artifact hashes')
    android = verification['android']
    if not (android['versionName'] == ver and android['signatureVerified'] and android['zip16KiBAligned']):
        raise RuntimeError('Current production APK verification is missing')
    output = output.absolute()
    if not output.resolve().is_relative_to((ROOT / 'build').resolve()):
        raise RuntimeError('Public staging must stay inside workspace build/')
    if any(p.is_symlink() or p.is_junction() for p in [output, *output.parents]):
        raise RuntimeError('Public output must not traverse links/junctions')
    if output.exists():
        raise RuntimeError('Choose a new public output directory; existing outputs are preserved')
    receipt_path = output.with_name(output.name + '.json')
    if receipt_path.exists() or receipt_path.is_symlink() or receipt_path.is_junction():
        raise RuntimeError('Existing or linked public receipt is preserved')
    selected = [a for a in manifest['artifacts'] if a['kind'] in ('portable', 'installer', 'apk')]
    if sorted(a['kind'] for a in selected) != ['apk', 'installer', 'portable']:
        raise RuntimeError('Exactly one portable, installer and APK are required')
    patterns = {'portable': '-windows-x64-portable.zip', 'installer': '-windows-x64-setup.exe',
                'apk': '-android-arm64.apk'}
    sources = [a for a in manifest['artifacts'] if a['kind'] == 'source-companion']
    if len(sources) != 1:
        raise RuntimeError('Exactly one freshly qualified private source companion is required')
    source = sources[0]
    if (source['filename'] != 'CrossAmp-' + ver + '-source-companion.zip' or
            source['platform'] != 'all'):
        raise RuntimeError('Source companion must match the current release version')
    source_path = checked_artifact(source)
    for entry in selected:
        platform = 'android-arm64' if entry['kind'] == 'apk' else 'windows-x64'
        if (entry['filename'] != 'CrossAmp-' + ver + patterns[entry['kind']] or
                entry['platform'] != platform):
            raise RuntimeError('Unexpected application artifact filename')
        checked_artifact(entry)
    web_path = ROOT / 'website/releases' / (ver + '.json')
    if web_path.exists():
        raise RuntimeError('Versioned release manifest already exists; preserve its original bytes')
    output.mkdir(parents=True)
    for entry in selected:
        shutil.copyfile(checked_artifact(entry), output / entry['filename'])
    kit_name = 'CrossAmp-' + ver + '-dependency-materials.zip'
    kit = assemble(source_path, output / kit_name,
                   expected_input_sha256=source['sha256'], release_version=ver)
    metadata = {'schemaVersion': 1, 'version': ver, 'filename': kit_name,
                'bytes': kit['bytes'], 'sha256': kit['sha256']}
    write_json(ROOT / 'website/dependency-materials.json', metadata)
    stamp = datetime.now(timezone.utc).isoformat()
    artifacts, supplements = [], []
    for entry in selected:
        web = {'status': 'available', 'artifactVerified': True, 'qualification': 'qualified',
               'file': 'downloads/' + entry['filename'], 'filename': entry['filename'],
               'bytes': entry['bytes'], 'sha256': entry['sha256'],
               'evidence': {'testedAt': stamp, 'summary': {
                   'hu': 'A helyi béta csomagjának azonossága ellenőrzött. Letöltés után hasonlítsd össze az SHA-256 értéket; a szélesebb készülékes próba még nyitott.',
                   'en': 'Local beta package identity verified. Compare SHA-256 after downloading; broader device acceptance remains open.'}}}
        if entry['kind'] == 'installer':
            web['kind'] = 'windows-installer'
            supplements.append(web)
        else:
            web['platform'] = entry['platform']
            artifacts.append(web)
    write_json(web_path, {'schemaVersion': 1, 'version': ver, 'channel': 'release-candidate',
                          'qualification': 'qualified', 'generatedAt': stamp,
                          'artifacts': artifacts, 'supplements': supplements})
    files = [*selected, {'kind': 'dependency-materials', 'filename': kit_name,
                        'bytes': kit['bytes'], 'sha256': kit['sha256']}]
    sums = ''.join(a['sha256'] + '  ' + a['filename'] + '\n' for a in files)
    (output / 'SHA256SUMS.txt').write_text(sums, encoding='utf8')
    expected = {a['filename'] for a in files} | {'SHA256SUMS.txt'}
    if {p.name for p in output.iterdir()} != expected:
        raise RuntimeError('Public staging differs from the five-file allowlist')
    for entry in files:
        path = output / entry['filename']
        if path.stat().st_size != entry['bytes'] or sha(path) != entry['sha256']:
            raise RuntimeError('Public output changed: ' + entry['filename'])
    receipt = {'version': ver, 'androidVersionCode': android['versionCode'],
               'sourceCommit': manifest['sourceCommit'], 'sourceDigest': manifest['sourceDigest'],
               'publication': 'not-published', 'applicationSource': 'private and excluded',
               'directory': output.relative_to(ROOT).as_posix(),
               'files': [{'filename': p.name, 'bytes': p.stat().st_size, 'sha256': sha(p)}
                         for p in sorted(output.iterdir())],
               'dependencyKit': kit, 'websiteManifest': web_path.relative_to(ROOT).as_posix(),
               'externalWebsiteNeeds': ['CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL',
                   'CROSSAMP_DOWNLOAD_WINDOWS_SETUP_URL', 'CROSSAMP_DOWNLOAD_ANDROID_APK_URL',
                   'CROSSAMP_DEPENDENCY_MATERIALS_URL'],
               'remoteDownloadIdentityVerified': False}
    write_json(receipt_path, receipt)
    print(json.dumps(receipt, indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    prepare(parser.parse_args().output)
