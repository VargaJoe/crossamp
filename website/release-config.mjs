import {validateManifest} from './release-contract.mjs';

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
  const mpl = input.applicationLicense === 'MPL-2.0';
  const source = manifest.supplements.find(entry => entry.kind === 'corresponding-source');
  if (mpl && (['0.1.0-rc.2','0.1.0-rc.3'].includes(manifest.version) ||
      manifest.qualification !== 'qualified' || source?.qualification !== 'qualified' ||
      source.filename !== 'CrossAmp-source.zip')) {
    throw new Error('MPL-2.0 requires the reviewed application source for this release');
  }
  manifest.supplements = manifest.supplements.filter(entry =>
    entry.kind === 'windows-installer' || (mpl && entry === source));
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
  for (const entry of [...manifest.artifacts, ...manifest.supplements]) {
    if (entry.status !== 'available') continue;
    const key = DOWNLOAD_PAGE_ENV[entry.platform ?? entry.kind];
    if (!Object.hasOwn(environment, key)) continue;
    if (typeof environment[key] !== 'string' || !environment[key].trim()) {
      throw new Error(`Empty download environment variable: ${key}`);
    }
    entry.downloadPage = environment[key];
  }
  return validateManifest(manifest);
}
