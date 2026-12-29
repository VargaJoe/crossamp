import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { CROSSAMP_CODE_LICENSE, CROSSAMP_CODE_LICENSE_V1, publicDownloadPage } from './release-contract.mjs';
import { applicationDownloads, applyDownloadPageEnvironment, DOWNLOAD_PAGE_ENV, githubRelease } from './release-config.mjs';
import { crawlerFiles } from './seo.mjs';
import { siteRedirects } from './site-routing.mjs';
import { localizePage, pageNames } from './localization.mjs';
import { analyticsConfig, analyticsMarkup } from './analytics-config.mjs';

const root = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const externalDownloads = args[0] === '--external-downloads';
if (!(args.length === 0 || (args.length === 1 && ['--site-only','--external-downloads'].includes(args[0])) ||
      (externalDownloads && args.length === 3 && args[1] === '--manifest'))) {
  throw new Error('Usage: node website/build.mjs [--site-only | --external-downloads [--manifest PATH]]');
}
const siteOnly = args[0] === '--site-only';
const analytics = siteOnly ? null : analyticsConfig(process.env);
// Validate public routing settings before reading inputs or replacing old output.
// Presentation previews intentionally ignore all release/hosting environment.
const redirectRules = siteOnly ? '' : siteRedirects(process.env);
const outputName = siteOnly ? 'dist-site' : externalDownloads ? 'dist-external' : 'dist';
const dist = path.join(root, outputName);
const publicRoot = path.join(root, 'public');
const manifestPath = externalDownloads && args[2] ? path.resolve(root, '..', args[2]) : path.join(publicRoot, 'release-manifest.json');
const sourceFiles = [...pageNames, 'styles.css', 'site.js', 'release-contract.mjs', 'consent.js', 'analytics.js', 'analytics.css'];
const brandRoot = path.join(root, '..', 'assets', 'branding');
// Public identity assets only. Concept/name archives and internal brand records
// remain in the repository and never enter either website output mode.
const brandFiles = ['crossamp-mark.svg','crossamp-mark.png','crossamp-mark-mono.svg','crossamp-app-icon.svg','crossamp-app-icon.png','favicon.ico','apple-touch-icon.png','crossamp-social-en.svg', 'crossamp-social-en.png', 'crossamp-social-hu.svg', 'crossamp-social-hu.png'];
const mediaRoot = path.join(root, 'media');
const localShowcase = ['windows-player.png', 'crossamp.mp4', 'silkwave.webp'];
const mediaFiles = ['stereo-aurora.png', 'rights.json', ...localShowcase];
// Reuse the canonical inputs. The public manifest never chooses a source path.
const originals = {
  'android-player.png': 'docs/screenshots/android-player.png',
  'night-shift.wsz': 'extras/night-shift/CrossAmp - Night Shift.wsz',
  'halo-drift.milk': 'extras/showcase/CrossAmp - Halo Drift.milk',
  'silkwave.milk': 'extras/showcase/CrossAmp - Silkwave.milk'
};
async function regularFile(file) {
  const stat = await fs.lstat(file);
  if (!stat.isFile() || stat.isSymbolicLink()) throw new Error(`Nonregular input file: ${path.basename(file)}`);
  return stat;
}
async function regularDirectory(directory) {
  const stat = await fs.lstat(directory);
  if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error(`Symlink/nonregular directory: ${path.basename(directory)}`);
}
async function digest(file) {
  const hash = createHash('sha256');
  for await (const chunk of createReadStream(file)) hash.update(chunk);
  return hash.digest('hex');
}
let manifest = null;
if (!siteOnly) try {
  if (!externalDownloads || !args[2]) await regularDirectory(publicRoot);
  await regularFile(manifestPath);
  const input = JSON.parse(await fs.readFile(manifestPath, 'utf8'));
  manifest = externalDownloads ? applyDownloadPageEnvironment(input, process.env) : applicationDownloads(input);
}
catch (error) { if (error.code !== 'ENOENT' || externalDownloads) throw error; }
const availableFiles = [...(manifest?.artifacts ?? []), ...(manifest?.supplements ?? [])].filter(item => item.status === 'available');
const github = githubRelease(manifest?.version);
const linux = availableFiles.find(item => item.platform === 'linux-amd64');
const missingPages = availableFiles.filter(item => !item.downloadPage);
if (externalDownloads && (!availableFiles.length || missingPages.length)) {
  const missing = missingPages.map(item => DOWNLOAD_PAGE_ENV[item.platform ?? item.kind]).join(', ');
  throw new Error('External-download build requires a public downloadPage for every available file; configure ' + missing);
}

async function prepareDependencyMaterials() {
  if (!availableFiles.length) return null;
  // The dependency kit has its own reviewed metadata and download target.
  const metadata = JSON.parse(await fs.readFile(path.join(root, 'dependency-materials.json'), 'utf8'));
  const validKit = kit => typeof kit?.filename === 'string' &&
    /^CrossAmp-[A-Za-z0-9.-]+-dependency-materials\.zip$/.test(kit.filename) &&
    Number.isSafeInteger(kit.bytes) && kit.bytes > 0 &&
    typeof kit.sha256 === 'string' && /^[a-f0-9]{64}$/.test(kit.sha256);
  if (metadata.schemaVersion !== 1 || metadata.version !== manifest.version || !validKit(metadata)) {
    throw new Error('Invalid reviewed dependency-materials metadata');
  }
  if (github && metadata.filename !== github.files['dependency-materials']) {
    throw new Error('Expected the dependency-materials archive for this GitHub release');
  }
  if (linux ? !validKit(metadata.linux) || metadata.linux.filename !== github.files['linux-dependency-materials']
            : metadata.linux !== undefined) {
    throw new Error('Linux dependency-materials must match the selected release and platform');
  }
  const external = github ? github.download('dependency-materials') : process.env.CROSSAMP_DEPENDENCY_MATERIALS_URL;
  let href;
  let archive = null;
  if (external !== undefined) {
    if (!publicDownloadPage(external)) throw new Error('Invalid public dependency-materials URL');
    href = external;
  } else {
    archive = path.join(root, 'compliance', metadata.filename);
    const stat = await regularFile(archive);
    if (stat.size !== metadata.bytes || await digest(archive) !== metadata.sha256) {
      throw new Error('Dependency-materials archive differs from its reviewed size/hash');
    }
    href = 'compliance/' + metadata.filename;
  }
  return {...metadata, href, archive};
}
const dependency = await prepareDependencyMaterials();

// Fail before writing output if an advertised package is missing or changed.
for (const artifact of externalDownloads ? [] : availableFiles) {
  await regularDirectory(path.join(publicRoot, 'downloads'));
  const target = path.resolve(publicRoot, artifact.file);
  if (!target.startsWith(`${publicRoot}${path.sep}`)) throw new Error('Artifact path leaves public root');
  const stat = await regularFile(target);
  if (stat.size !== artifact.bytes) throw new Error(`Artifact size/type mismatch: ${artifact.filename}`);
  const hash = await digest(target);
  if (hash !== artifact.sha256) throw new Error(`Artifact hash mismatch: ${artifact.filename}`);
}

async function rejectOutputSymlinks(directory) {
  await regularDirectory(directory);
  for (const entry of await fs.readdir(directory, {withFileTypes:true})) {
    if (entry.isSymbolicLink()) throw new Error('Generated output contains a symlink; refusing recursive replacement');
    if (entry.isDirectory()) await rejectOutputSymlinks(path.join(directory, entry.name));
  }
}
for (const file of sourceFiles) await regularFile(path.join(root, file));
await regularDirectory(path.join(root, '..', 'assets'));
await regularDirectory(path.join(root, '..', 'assets', 'branding'));
await regularDirectory(brandRoot);
for (const file of brandFiles) await regularFile(path.join(brandRoot, file));
await regularDirectory(mediaRoot);
for (const file of mediaFiles) await regularFile(path.join(mediaRoot, file));
const mediaRights = JSON.parse(await fs.readFile(path.join(mediaRoot, 'rights.json'), 'utf8'));
const artworkId = 'LicenseRef-CrossAmp-Artwork-1.1';
const showcase = new Map(localShowcase.map(file => [file, path.join(mediaRoot, file)]));
for (const [file, source] of Object.entries(originals)) {
  const input = path.join(root, '..', source);
  await regularDirectory(path.dirname(path.dirname(input)));
  await regularDirectory(path.dirname(input));
  await regularFile(input);
  showcase.set(file, input);
}
for (const [file, input] of showcase) {
  const record = mediaRights.showcase?.[file];
  if (!record?.source || record.license !== artworkId || record.sha256 !== await digest(input)) {
    throw new Error(`Showcase provenance/hash mismatch: ${file}`);
  }
}
// Keep the current licenses separate from the terms of a specific release.
async function licenseText(relativePath, title) {
  const file = path.join(root, '..', relativePath);
  await regularFile(file);
  const text = (await fs.readFile(file, 'utf8')).replaceAll('\r\n', '\n').trim();
  if (!text.startsWith(title + '\n') || !text.includes('Copyright (c) 2026 VargaJoe')) {
    throw new Error('Unexpected license text: ' + relativePath);
  }
  return text;
}
await regularDirectory(path.join(root, '..', 'licenses'));
const codeText = await licenseText('LICENSE', 'CrossAmp Code License 2.0');
const artworkText = await licenseText('licenses/CrossAmp-artwork.txt', 'CrossAmp Artwork, Skins and Visualizations License 1.1');
if (mediaRights.licenseText !== artworkText) throw new Error('Artwork license mismatch');
if (mediaRights.schemaVersion !== 1 || mediaRights.images?.length !== 1 ||
    mediaRights.images[0].file !== 'stereo-aurora.png' || mediaRights.images[0].license !== artworkId ||
    await digest(path.join(mediaRoot, 'stereo-aurora.png')) !== mediaRights.images[0].pngSha256) {
  throw new Error('Runtime image provenance/hash mismatch');
}
const escape = value => value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
const renderedPages = [];
const appSource = manifest?.supplements.find(entry => entry.kind === 'corresponding-source');
const sourceHref = appSource && escape(appSource.downloadPage ?? appSource.file).replaceAll('"', '&quot;');
const historicalBuilds = {'0.1.0-rc.2':'0.1.0-rc.2+4', '0.1.0-rc.3':'0.1.0-rc.3+16'};
const releaseLabel = github?.label ?? historicalBuilds[manifest?.version] ?? manifest?.version;
for (const page of pageNames) {
  let template = await fs.readFile(path.join(root, page), 'utf8');
  // Keep the GitHub downloads and license terms tied to the selected release.
  // The presentation preview has neither a manifest nor release download links.
  template = template.replace(/<!-- github -->([\s\S]*?)<!-- \/github -->/g, github ? '$1' : '');
  template = template.replace(/<!-- linux -->([\s\S]*?)<!-- \/linux -->/g, linux ? '$1' : '');
  if (page === 'index.html' && github) {
    if (linux) template = template.replace('<!-- deb-package -->', linux.filename);
    template = template.replace(/<!-- changes ([\w.-]+) -->([\s\S]*?)<!-- \/changes -->/g,
      (_, version, copy) => version === manifest.version ? copy : '');
    template = template.replace('data-release-link="source"', 'href="' + sourceHref + '"')
      .replace('data-release-link="checksums"', 'href="' + github.download('checksums') + '"')
      .replace('data-release-link="release"', 'href="' + github.tag + '"');
  }
  if (page === 'legal.html') {
    if (github) {
      template = template.replace('data-release-link="license"', 'href="' + github.document('LICENSE') + '"')
        .replace('<!-- release-artwork -->', github.license === 'MPL-2.0' ? '' :
          '<a href="' + github.document('licenses/CrossAmp-artwork.txt') + '" data-i18n="releaseArtwork">A kiadás grafikai licence ↗</a>')
        .replace('data-release-link="notices"', 'href="' + github.document('NOTICE.md') + '"');
    }
    template = template.replace('<!-- code-license -->', () => escape(codeText))
      .replace('<!-- artwork-license -->', () => escape(artworkText));
  }
  if (page === 'legal.html' && appSource) {
    const anchor = '<a class="text-link" href="' + sourceHref + '" data-download>CrossAmp-source.zip ↗</a>';
    const notice = {
      [CROSSAMP_CODE_LICENSE]: '<p data-i18n="crossampSource">A kiadás alkalmazáskódjára a CrossAmp Code License 2.0 vonatkozik.</p>',
      [CROSSAMP_CODE_LICENSE_V1]: '<p data-i18n="crossampSourceV1">A kiadás alkalmazáskódjára a CrossAmp Code License 1.0 vonatkozik.</p>',
      'MPL-2.0': '<p data-i18n="mplSource">A kiadáshoz tartozó CrossAmp alkalmazáskód az MPL-2.0 licenc alatt érhető el.</p>',
    }[manifest.applicationLicense] ?? '';
    const previous = '<!-- release-source -->';
    if (!template.includes(previous)) throw new Error('Missing application source section');
    template = template.replace(previous, () => notice + anchor + '<p>' + appSource.bytes + ' B · SHA-256: <code>' + appSource.sha256 + '</code></p>');
  }
  if (page === 'legal.html' && dependency) {
    const kitLink = (kit, href, key, label) =>
      `<a class="text-link" href="${escape(href).replaceAll('"', '&quot;')}" target="_blank" rel="noopener noreferrer" data-download data-i18n="${key}">${label}</a><p>${escape(kit.filename)} · ${kit.bytes} B</p><p>SHA-256: <code>${kit.sha256}</code></p>`;
    const links = linux
      ? kitLink(dependency, dependency.href, 'windowsAndroidMaterialsLink', 'Windows és Android – a könyvtárak forrásai és licencei ↗') +
        kitLink(dependency.linux, github.download('linux-dependency-materials'), 'linuxMaterialsLink', 'A Linux-csomag könyvtárainak forrásai és licencei ↗')
      : kitLink(dependency, dependency.href, 'dependencyMaterialsLink', 'Könyvtárak forrásai és licencei ↗');
    template = template.replace('<!-- dependency-materials -->', links);
  }
  const render = language => {
    const {head, banner, footer} = analyticsMarkup(analytics, page, language);
    return localizePage(template, page, language, {linux:!!linux})
      .replace('data-i18n="preparation">', releaseLabel ? '$&' + releaseLabel + ' · ' : '$&')
      .replace('</head>', head + '</head>')
      .replace('<div class="footer-links">', '$&' + footer)
      .replace('</body>', banner + '</body>');
  };
  const english = render('en');
  renderedPages.push([page, english], [`en/${page}`, english], [`hu/${page}`, render('hu')]);
}
if (path.dirname(dist) !== root || path.basename(dist) !== outputName) throw new Error('Unsafe generated-output path');
try {
  await rejectOutputSymlinks(dist);
} catch (error) { if (error.code !== 'ENOENT') throw error; }
await fs.rm(dist, {recursive:true, force:true});
await fs.mkdir(dist, {recursive:true});
for (const language of ['en', 'hu']) await fs.mkdir(path.join(dist, language));
for (const file of sourceFiles.filter(file => !pageNames.includes(file))) await fs.copyFile(path.join(root, file), path.join(dist, file));
for (const [file, html] of renderedPages) await fs.writeFile(path.join(dist, file), html);
for (const language of ['en', 'hu']) {
  for (const [name, content] of Object.entries(crawlerFiles(language))) {
    await fs.writeFile(path.join(dist, language === 'hu' ? 'hu' : '', name), content);
  }
}
// Copy only manifest-listed verified artifacts, never unrelated ignored data or
// stale/unqualified files that happen to be present in the staging directory.
for (const artifact of externalDownloads ? [] : availableFiles) {
  await fs.mkdir(path.join(dist, 'downloads'), {recursive:true});
  await fs.copyFile(path.join(publicRoot, artifact.file), path.join(dist, artifact.file));
  if ((await fs.stat(path.join(dist, artifact.file))).size !== artifact.bytes || await digest(path.join(dist, artifact.file)) !== artifact.sha256) {
    throw new Error(`Copied file changed or failed verification: ${artifact.filename}`);
  }
}
await fs.mkdir(path.join(dist, 'brand'), {recursive:true});
for (const file of brandFiles) await fs.copyFile(path.join(brandRoot, file), path.join(dist, 'brand', file));
await fs.mkdir(path.join(dist, 'media'), {recursive:true});
for (const file of mediaFiles) await fs.copyFile(path.join(mediaRoot, file), path.join(dist, 'media', file));
for (const file of Object.keys(originals)) await fs.copyFile(showcase.get(file), path.join(dist, 'media', file));
if (dependency?.archive) {
  await fs.mkdir(path.join(dist, 'compliance'), {recursive:true});
  await fs.copyFile(dependency.archive, path.join(dist, dependency.href));
  if (await digest(path.join(dist, dependency.href)) !== dependency.sha256) throw new Error('Copied dependency archive changed');
}
if (redirectRules) await fs.writeFile(path.join(dist, '_redirects'), redirectRules);
// Write the sanitized allowlist of fields only after all copied files verify.
if (manifest) await fs.writeFile(path.join(dist, 'release-manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
console.log(JSON.stringify({output:`website/${outputName}`, pages:renderedPages.length, verifiedDownloadFiles:externalDownloads ? 0 : availableFiles.length,
  analytics:analytics ? 'configured; consent required on approved hosts/pages' : 'disabled',
  linkedDownloadPages:externalDownloads ? availableFiles.length : 0,
  hostRedirectRules:redirectRules ? redirectRules.trim().split('\n').length : 0,
  verifiedPrimaryFiles:externalDownloads ? 0 : manifest?.artifacts.filter(item => item.status === 'available').length ?? 0,
  verifiedSupplementFiles:externalDownloads ? 0 : manifest?.supplements.filter(item => item.status === 'available').length ?? 0,
  qualification:manifest?.qualification ?? 'pending', manifest:manifest ? 'validated' : 'absent; downloads disabled',
  publication:siteOnly ? 'presentation-preview; downloads disabled' : 'local-only'}, null, 2));
