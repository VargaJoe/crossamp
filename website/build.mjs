import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { validateManifest } from './release-contract.mjs';
import { applyDownloadPageEnvironment, DOWNLOAD_PAGE_ENV } from './release-config.mjs';
import { siteRedirects } from './site-routing.mjs';

const root = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const externalDownloads = args[0] === '--external-downloads';
if (!(args.length === 0 || (args.length === 1 && ['--site-only','--external-downloads'].includes(args[0])) ||
      (externalDownloads && args.length === 3 && args[1] === '--manifest'))) {
  throw new Error('Usage: node website/build.mjs [--site-only | --external-downloads [--manifest PATH]]');
}
const siteOnly = args[0] === '--site-only';
// Validate public routing settings before reading inputs or replacing old output.
// Presentation previews intentionally ignore all release/hosting environment.
const redirectRules = siteOnly ? '' : siteRedirects(process.env);
const outputName = siteOnly ? 'dist-site' : externalDownloads ? 'dist-external' : 'dist';
const dist = path.join(root, outputName);
const publicRoot = path.join(root, 'public');
const manifestPath = externalDownloads && args[2] ? path.resolve(root, '..', args[2]) : path.join(publicRoot, 'release-manifest.json');
const sourceFiles = ['index.html', 'privacy.html', 'legal.html', 'brand.html', 'styles.css', 'site.js', 'release-contract.mjs'];
const brandRoot = path.join(root, '..', 'assets', 'branding');
// Public identity assets only. Concept/name archives and internal brand records
// remain in the repository and never enter either website output mode.
const brandFiles = ['crossamp-mark.svg','crossamp-mark.png','crossamp-mark-mono.svg','crossamp-app-icon.svg','crossamp-app-icon.png','favicon.ico','apple-touch-icon.png','crossamp-social.svg','crossamp-social.png'];
const mediaRoot = path.join(root, 'media');
const mediaFiles = ['texture.png', 'rights.json'];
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
  manifest = externalDownloads ? applyDownloadPageEnvironment(input, process.env) : validateManifest(input);
}
catch (error) { if (error.code !== 'ENOENT' || externalDownloads) throw error; }
const availableFiles = [...(manifest?.artifacts ?? []), ...(manifest?.supplements ?? [])].filter(item => item.status === 'available');
const missingPages = availableFiles.filter(item => !item.downloadPage);
if (externalDownloads && (!availableFiles.length || missingPages.length)) {
  const missing = missingPages.map(item => DOWNLOAD_PAGE_ENV[item.platform ?? item.kind]).join(', ');
  throw new Error('External-download build requires a public downloadPage for every available file; configure ' + missing);
}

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
if (mediaRights.schemaVersion !== 1 || mediaRights.images?.length !== 1 ||
    mediaRights.images[0].file !== 'texture.png' || mediaRights.images[0].license !== 'MIT' ||
    await digest(path.join(mediaRoot, 'texture.png')) !== mediaRights.images[0].pngSha256) {
  throw new Error('Runtime image provenance/hash mismatch');
}
await regularFile(path.join(root, '..', 'LICENSE'));
if (path.dirname(dist) !== root || path.basename(dist) !== outputName) throw new Error('Unsafe generated-output path');
try {
  await rejectOutputSymlinks(dist);
} catch (error) { if (error.code !== 'ENOENT') throw error; }
await fs.rm(dist, {recursive:true, force:true});
await fs.mkdir(dist, {recursive:true});
for (const file of sourceFiles) await fs.copyFile(path.join(root, file), path.join(dist, file));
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
const license = await fs.readFile(path.join(root, '..', 'LICENSE'), 'utf8');
const escape = value => value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
const legalPath = path.join(dist, 'legal.html');
await fs.writeFile(legalPath, (await fs.readFile(legalPath, 'utf8')).replace(/(<pre class="license-text" id="project-license">)[\s\S]*?(<\/pre>)/, `$1${escape(license)}$2`));
await fs.writeFile(path.join(dist, 'LICENSE.txt'), license);
if (redirectRules) await fs.writeFile(path.join(dist, '_redirects'), redirectRules);
// Write the sanitized allowlist of fields only after all copied files verify.
if (manifest) await fs.writeFile(path.join(dist, 'release-manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
console.log(JSON.stringify({output:`website/${outputName}`, pages:4, verifiedDownloadFiles:externalDownloads ? 0 : availableFiles.length,
  linkedDownloadPages:externalDownloads ? availableFiles.length : 0,
  hostRedirectRules:redirectRules ? redirectRules.trim().split('\n').length : 0,
  verifiedPrimaryFiles:externalDownloads ? 0 : manifest?.artifacts.filter(item => item.status === 'available').length ?? 0,
  verifiedSupplementFiles:externalDownloads ? 0 : manifest?.supplements.filter(item => item.status === 'available').length ?? 0,
  qualification:manifest?.qualification ?? 'pending', manifest:manifest ? 'validated' : 'absent; downloads disabled',
  publication:siteOnly ? 'presentation-preview; downloads disabled' : 'local-only'}, null, 2));
