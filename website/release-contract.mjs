const platformExtensions = {'windows-x64':['.zip'], 'android-arm64':['.apk'], 'linux-amd64':['.deb']};
export const PLATFORMS = Object.freeze(Object.keys(platformExtensions));
export const SUPPLEMENT_KINDS = Object.freeze(['windows-installer', 'corresponding-source', 'third-party-notices', 'checksums']);
export const CROSSAMP_CODE_LICENSE_V1 = 'LicenseRef-CrossAmp-1.0';
export const CROSSAMP_CODE_LICENSE = 'LicenseRef-CrossAmp-2.0';
const qualifications = new Set(['pending', 'partial', 'qualified']);
const safeFile = /^downloads\/[A-Za-z0-9][A-Za-z0-9._-]{0,179}$/;
const isoTime = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/;
const privateMarkers = /(?:[A-Za-z]:[\\/]|\\\\[^\\\s]+\\|\/(?:Users|home|mnt|private|tmp)\/|Authorization\s*:|Bearer\s+[A-Za-z0-9._-]+|[?&](?:api[_-]?key|access[_-]?token|password)=)/i;
const validTime = value => typeof value === 'string' && isoTime.test(value) && Number.isFinite(Date.parse(value));
const publicSummary = value => typeof value === 'string' && value.trim().length > 0 && value.length <= 1200 && !privateMarkers.test(value);

export function publicDownloadPage(value) {
  if (typeof value !== 'string' || value.length > 2048) return false;
  try {
    const url = new URL(value);
    const host = url.hostname.toLowerCase();
    return url.protocol === 'https:' && !url.username && !url.password && !url.port &&
      !privateMarkers.test(decodeURIComponent(url.search + url.hash)) &&
      !/[?#&](?:api[_-]?key|access[_-]?token|password)=/i.test(decodeURIComponent(url.search + url.hash)) &&
      url.href === value && host.includes('.') && !host.endsWith('.local') && !host.endsWith('.localhost') &&
      !host.endsWith('.internal') && !host.endsWith('.test') && !host.endsWith('.invalid') &&
      !/^\d+(?:\.\d+){3}$/.test(host) && !host.includes(':');
  } catch { return false; }
}

function normalizeEntry(item, identity, extensions, usedFiles) {
  if (!['available', 'pending'].includes(item.status)) throw new Error('Invalid file status');
  if (item.status === 'pending') return { ...identity, status: 'pending' };
  if (item.artifactVerified !== true || !['partial', 'qualified'].includes(item.qualification) ||
      typeof item.file !== 'string' || !safeFile.test(item.file) ||
      typeof item.filename !== 'string' || item.filename !== item.file.slice('downloads/'.length) ||
      !extensions.some(extension => item.filename.toLowerCase().endsWith(extension)) ||
      !Number.isSafeInteger(item.bytes) || item.bytes <= 0 ||
      typeof item.sha256 !== 'string' || !/^[a-f0-9]{64}$/i.test(item.sha256) ||
      !publicSummary(item.evidence?.summary?.hu) || !publicSummary(item.evidence?.summary?.en) ||
      !validTime(item.evidence?.testedAt) || usedFiles.has(item.file.toLowerCase()) ||
      (item.downloadPage !== undefined && !publicDownloadPage(item.downloadPage))) {
    throw new Error('Available file lacks safe verified metadata');
  }
  usedFiles.add(item.file.toLowerCase());
  // Do not retain build receipts, local paths or arbitrary fields from input.
  return { ...identity, status: 'available', file: item.file, filename: item.filename,
    bytes: item.bytes, sha256: item.sha256.toLowerCase(), artifactVerified: true,
    qualification: item.qualification,
    ...(item.downloadPage === undefined ? {} : {downloadPage:item.downloadPage}),
    evidence: { testedAt: item.evidence.testedAt,
      summary: { hu: item.evidence.summary.hu.trim(), en: item.evidence.summary.en.trim() } } };
}

export function validateManifest(input) {
  if (!input || typeof input !== 'object' || Array.isArray(input) ||
      input.schemaVersion !== 1 || typeof input.version !== 'string' ||
      !/^\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?$/.test(input.version) ||
      (input.applicationLicense !== undefined && !['MPL-2.0', CROSSAMP_CODE_LICENSE_V1, CROSSAMP_CODE_LICENSE].includes(input.applicationLicense)) ||
      input.channel !== 'release-candidate' || !qualifications.has(input.qualification) ||
      !validTime(input.generatedAt) || !Array.isArray(input.artifacts) ||
      (input.supplements !== undefined && !Array.isArray(input.supplements))) {
    throw new Error('Invalid release manifest');
  }
  const seen = new Set();
  const usedFiles = new Set();
  const artifacts = input.artifacts.map((item) => {
    if (!item || typeof item !== 'object' || !PLATFORMS.includes(item.platform) ||
        seen.has(item.platform)) {
      throw new Error('Invalid or duplicate platform');
    }
    seen.add(item.platform);
    return normalizeEntry(item, {platform:item.platform}, platformExtensions[item.platform], usedFiles);
  });
  const seenKinds = new Set();
  const extensions = {'windows-installer':['.exe'], 'corresponding-source':['.zip','.tar.gz'], 'third-party-notices':['.txt','.md','.json','.zip'], 'checksums':['.txt']};
  const supplements = (input.supplements ?? []).map(item => {
    if (!item || typeof item !== 'object' || !SUPPLEMENT_KINDS.includes(item.kind) || seenKinds.has(item.kind)) {
      throw new Error('Invalid or duplicate supplement kind');
    }
    seenKinds.add(item.kind);
    return normalizeEntry(item, {kind:item.kind}, extensions[item.kind], usedFiles);
  });
  return { schemaVersion: 1, version: input.version, channel: input.channel,
    ...(input.applicationLicense ? {applicationLicense:input.applicationLicense} : {}),
    qualification: input.qualification, generatedAt: input.generatedAt,
    publication: 'local-only', artifacts, supplements };
}
