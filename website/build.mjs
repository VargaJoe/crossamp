import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { validateManifest } from './release-contract.mjs';

const root = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
if (args.length > 1 || (args.length === 1 && args[0] !== '--site-only')) {
  throw new Error('Usage: node website/build.mjs [--site-only]');
}
const siteOnly = args[0] === '--site-only';
const outputName = siteOnly ? 'dist-netlify' : 'dist';
const dist = path.join(root, outputName);
const publicRoot = path.join(root, 'public');
const sourceFiles = ['index.html', 'privacy.html', 'legal.html', 'brand-concepts.html', 'styles.css', 'site.js', 'release-contract.mjs'];
const brandRoot = path.join(root, '..', 'assets', 'branding');
const brandFiles = ['crossamp-mark.svg','crossamp-mark.png','crossamp-mark-mono.svg','crossamp-app-icon.svg','crossamp-app-icon.png','favicon.ico','apple-touch-icon.png','crossamp-social.svg','crossamp-social.png','brand-guide.md','rights-registry.md'];
const conceptRoot = path.join(brandRoot, 'concepts');
const conceptFiles = ['crossflow.svg','dual-orbit.svg','signal-gate.svg'];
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
  await regularDirectory(publicRoot);
  await regularFile(path.join(publicRoot, 'release-manifest.json'));
  manifest = validateManifest(JSON.parse(await fs.readFile(path.join(publicRoot, 'release-manifest.json'), 'utf8')));
}
catch (error) { if (error.code !== 'ENOENT') throw error; }
const availableFiles = [...(manifest?.artifacts ?? []), ...(manifest?.supplements ?? [])].filter(item => item.status === 'available');

// Fail before writing output if an advertised package is missing or changed.
for (const artifact of availableFiles) {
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
await regularDirectory(conceptRoot);
for (const file of conceptFiles) await regularFile(path.join(conceptRoot, file));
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
for (const artifact of availableFiles) {
  await fs.mkdir(path.join(dist, 'downloads'), {recursive:true});
  await fs.copyFile(path.join(publicRoot, artifact.file), path.join(dist, artifact.file));
  if ((await fs.stat(path.join(dist, artifact.file))).size !== artifact.bytes || await digest(path.join(dist, artifact.file)) !== artifact.sha256) {
    throw new Error(`Copied file changed or failed verification: ${artifact.filename}`);
  }
}
await fs.mkdir(path.join(dist, 'brand'), {recursive:true});
for (const file of brandFiles) await fs.copyFile(path.join(brandRoot, file), path.join(dist, 'brand', file));
await fs.mkdir(path.join(dist, 'brand', 'concepts'), {recursive:true});
for (const file of conceptFiles) await fs.copyFile(path.join(conceptRoot, file), path.join(dist, 'brand', 'concepts', file));
await fs.mkdir(path.join(dist, 'media'), {recursive:true});
for (const file of mediaFiles) await fs.copyFile(path.join(mediaRoot, file), path.join(dist, 'media', file));
const license = await fs.readFile(path.join(root, '..', 'LICENSE'), 'utf8');
const escape = value => value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
const legalPath = path.join(dist, 'legal.html');
await fs.writeFile(legalPath, (await fs.readFile(legalPath, 'utf8')).replace(/(<pre class="license-text" id="project-license">)[\s\S]*?(<\/pre>)/, `$1${escape(license)}$2`));
await fs.writeFile(path.join(dist, 'LICENSE.txt'), license);
// Write the sanitized allowlist of fields only after all copied files verify.
if (manifest) await fs.writeFile(path.join(dist, 'release-manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
console.log(JSON.stringify({output:`website/${outputName}`, pages:4, verifiedDownloadFiles:availableFiles.length,
  verifiedPrimaryFiles:manifest?.artifacts.filter(item => item.status === 'available').length ?? 0,
  verifiedSupplementFiles:manifest?.supplements.filter(item => item.status === 'available').length ?? 0,
  qualification:manifest?.qualification ?? 'pending', manifest:manifest ? 'validated' : 'absent; downloads disabled',
  publication:siteOnly ? 'presentation-preview; downloads disabled' : 'local-only'}, null, 2));
