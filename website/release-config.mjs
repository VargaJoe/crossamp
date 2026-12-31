import {CROSSAMP_CODE_LICENSE_V1, validateManifest} from './release-contract.mjs';

// Opt in each release explicitly. Older records keep their original hosting,
// licence and artifact selection even if built with today's configuration.
const githubReleases = new Map([
  ['0.1.0-rc.4', {build:19, license:'MPL-2.0'}],
  ['0.1.0-rc.5', {build:20, license:CROSSAMP_CODE_LICENSE_V1}],
  ['0.1.0-rc.6', {build:21, license:CROSSAMP_CODE_LICENSE_V1, linux:true}],
]);

export function githubRelease(version) {
  const release = githubReleases.get(version);
  if (!release) return null;
  const repository = 'https://github.com/VargaJoe/crossamp';
  const prefix = 'CrossAmp-' + version;
  const files = {
    'windows-x64': prefix + '-windows-x64-portable.zip',
    'windows-installer': prefix + '-windows-x64-setup.exe',
    'android-arm64': prefix + '-android-arm64.apk',
    ...(release.linux ? {
      'linux-amd64': prefix + '-linux-amd64.deb',
      'linux-dependency-materials': prefix + '-linux-dependency-materials.zip',
    } : {}),
    'corresponding-source': 'CrossAmp-source.zip',
    'dependency-materials': prefix + '-dependency-materials.zip',
    checksums: 'SHA256SUMS.txt',
  };
  return {
    files, label: version + '+' + release.build, license: release.license,
    document: name => repository + '/blob/v' + version + '/' + name,
    tag: repository + '/releases/tag/v' + version,
    download: kind => repository + '/releases/download/v' + version + '/' + files[kind],
  };
}

export const DOWNLOAD_PAGE_ENV = Object.freeze({
  'windows-x64': 'CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL',
  'android-arm64': 'CROSSAMP_DOWNLOAD_ANDROID_APK_URL',
  'windows-installer': 'CROSSAMP_DOWNLOAD_WINDOWS_SETUP_URL',
  'corresponding-source': 'CROSSAMP_DOWNLOAD_APP_SOURCE_URL',
  'third-party-notices': 'CROSSAMP_DOWNLOAD_NOTICES_URL',
  'checksums': 'CROSSAMP_DOWNLOAD_CHECKSUMS_URL',
});

// Only the vetted application export belongs here. Historical audit companions
// and their legacy URL must never be treated as application source.
export function applicationDownloads(input) {
  const manifest = validateManifest(input);
  const license = manifest.applicationLicense;
  const github = githubRelease(manifest.version);
  if (github && license !== github.license) throw new Error('GitHub release requires application licence ' + github.license);
  const source = manifest.supplements.find(entry => entry.kind === 'corresponding-source');
  if (license && (['0.1.0-rc.2','0.1.0-rc.3'].includes(manifest.version) ||
      manifest.qualification !== 'qualified' || source?.qualification !== 'qualified' ||
      source.filename !== 'CrossAmp-source.zip')) {
    throw new Error(license + ' requires the reviewed application source for this release');
  }
  const linux = manifest.artifacts.find(entry => entry.platform === 'linux-amd64');
  if (linux && !github?.files['linux-amd64']) throw new Error('Unsupported Linux release');
  if (github) {
    const entries = [...manifest.artifacts, ...manifest.supplements];
    const required = ['windows-x64','android-arm64','windows-installer','corresponding-source'];
    if (linux) required.push('linux-amd64');
    if (entries.length !== required.length) throw new Error('Unexpected GitHub release manifest size');
    for (const kind of required) {
      if (!entries.some(entry => (entry.platform ?? entry.kind) === kind)) {
        throw new Error('Missing GitHub release file: ' + kind);
      }
    }
    for (const entry of entries) {
      const kind = entry.platform ?? entry.kind;
      const qualification = kind === 'linux-amd64' ? 'partial' : 'qualified';
      if (entry.status !== 'available' || entry.qualification !== qualification ||
          entry.filename !== github.files[kind] ||
          (entry.downloadPage !== undefined && entry.downloadPage !== github.download(kind))) {
        throw new Error('Unexpected GitHub release file or URL: ' + kind);
      }
    }
  } else {
    manifest.supplements = manifest.supplements.filter(entry =>
      entry.kind === 'windows-installer' || (license && entry === source));
  }
  return manifest;
}

// Only these public link values enter the generated manifest. Other environment
// values are never copied into website output or printed in diagnostics.
export function applyDownloadPageEnvironment(input, environment) {
  const allowed = new Set(Object.values(DOWNLOAD_PAGE_ENV));
  allowed.add('CROSSAMP_DOWNLOAD_SOURCE_URL'); // obsolete, deliberately ignored
  for (const key of Object.keys(environment)) {
    if (key.startsWith('CROSSAMP_DOWNLOAD_') && !allowed.has(key)) {
      throw new Error(`Unknown download environment variable: ${key}`);
    }
  }
  const manifest = applicationDownloads(input);
  const github = githubRelease(manifest.version);
  for (const entry of [...manifest.artifacts, ...manifest.supplements]) {
    if (entry.status !== 'available') continue;
    if (github) {
      entry.downloadPage = github.download(entry.platform ?? entry.kind);
      continue;
    }
    const key = DOWNLOAD_PAGE_ENV[entry.platform ?? entry.kind];
    if (!Object.hasOwn(environment, key)) continue;
    if (typeof environment[key] !== 'string' || !environment[key].trim()) {
      throw new Error(`Empty download environment variable: ${key}`);
    }
    entry.downloadPage = environment[key];
  }
  return validateManifest(manifest);
}
