// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0
import fs from 'node:fs/promises';
import path from 'node:path';
import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import { once } from 'node:events';
import { createHash } from 'node:crypto';
import { validateManifest } from './release-contract.mjs';
import { applicationDownloads, DOWNLOAD_PAGE_ENV } from './release-config.mjs';
import { languageRedirects, siteRedirects } from './site-routing.mjs';
import { english, pageNames } from './localization.mjs';
import { analyticsConfig } from './analytics-config.mjs';

const root = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
if (args.length > 1 || (args.length === 1 && !['--site-only','--external-downloads'].includes(args[0]))) throw new Error('Usage: node website/verify.mjs [--site-only | --external-downloads]');
const siteOnly = args[0] === '--site-only';
const externalDownloads = args[0] === '--external-downloads';
const dist = path.join(root, siteOnly ? 'dist-site' : externalDownloads ? 'dist-external' : 'dist');
const analytics = siteOnly ? null : analyticsConfig(process.env);
assert.deepEqual(await fs.readFile(path.join(dist, 'consent.js')), await fs.readFile(path.join(root, 'consent.js')),
  'The build must copy the shared consent module without transformations.');
async function verifyRedirects(directory, expected) {
  if (expected) assert.equal(await fs.readFile(path.join(directory, '_redirects'), 'utf8'), expected);
  else await assert.rejects(fs.access(path.join(directory, '_redirects')), {code:'ENOENT'});
}
await verifyRedirects(dist, siteOnly ? '' : siteRedirects(process.env));
async function verifyGithubRelease(directory, manifest, dependency) {
  const project = 'https://github.com/VargaJoe/crossamp';
  const {version} = manifest;
  const legacy = version === '0.1.0-rc.4';
  const linux = manifest.artifacts.find(item => item.platform === 'linux-amd64');
  const label = version + {'0.1.0-rc.4':'+19', '0.1.0-rc.5':'+20', '0.1.0-rc.6':'+21'}[version];
  if (linux) {
    assert.equal(version, '0.1.0-rc.6');
    assert.equal(linux.qualification, 'partial');
    assert.equal(dependency.linux.filename, 'CrossAmp-' + version + '-linux-dependency-materials.zip');
  } else assert.equal(dependency.linux, undefined);
  const base = project + '/releases/download/v' + version + '/';
  const prefix = 'CrossAmp-' + version;
  const source = manifest.supplements.find(item => item.kind === 'corresponding-source');
  const entries = [...manifest.artifacts, ...manifest.supplements];
  assert.equal(manifest.applicationLicense, legacy ? 'MPL-2.0' : 'LicenseRef-CrossAmp-1.0');
  assert.equal(dependency.version, version);
  assert.deepEqual(applicationDownloads(manifest), manifest);
  assert.equal(source?.filename, 'CrossAmp-source.zip');
  assert.equal(dependency.filename, prefix + '-dependency-materials.zip');
  assert.ok(entries.every(entry => entry.downloadPage === base + entry.filename));
  assert.deepEqual(entries.filter(entry => entry.platform || entry.kind === 'windows-installer')
    .map(entry => entry.filename).sort(), [prefix + '-android-arm64.apk',
    ...(linux ? [prefix + '-linux-amd64.deb'] : []),
    prefix + '-windows-x64-portable.zip',prefix + '-windows-x64-setup.exe']);
  await assert.rejects(fs.access(path.join(directory, 'compliance')), {code:'ENOENT'});
  for (const language of ['en','hu']) {
    const [home, legal, privacy] = await Promise.all(['index','legal','privacy'].map(page =>
      fs.readFile(path.join(directory, language, page + '.html'), 'utf8')));
    assert.doesNotMatch(home + legal + privacy, /mega\.(?:nz|io)|\bMEGA\b|source-companion|data-release-link=|0\.1\.0-rc\.3\+16/);
    for (const href of [project, project + '/blob/main/HISTORY.md', project + '/releases/tag/v' + version,
        base + 'CrossAmp-source.zip', base + 'SHA256SUMS.txt', '/legal#dependency-materials']) {
      assert.ok(home.includes('href="' + href + '"'), 'Missing GitHub release information: ' + href);
    }
    for (const file of [source, dependency, ...(linux ? [dependency.linux] : [])]) {
      assert.ok(legal.includes('href="' + base + file.filename + '"') && legal.includes(file.sha256)
        && legal.includes(file.bytes + ' B'), 'Missing legal metadata: ' + file.filename);
    }
    const notes = home.match(/<section\b[^>]*\bid="release-notes"[^>]*>[\s\S]*?<\/section>/)?.[0];
    assert.ok(notes?.includes(label));
    if (version === '0.1.0-rc.6') {
      assert.match(notes, language === 'hu' ? /Újdonságok/ : /What’s new/);
      assert.match(notes, /Halo Drift.*Silkwave/);
      assert.match(notes, language === 'hu' ? /angol nyelvű/ : /in English/);
      assert.doesNotMatch(home + legal + privacy, /0\.1\.0-rc\.5/);
    }
    const app = JSON.parse(home.match(/<script type="application\/ld\+json">(.*?)<\/script>/)[1]);
    assert.deepEqual(app.operatingSystem, ['Windows x64', 'Android ARM64', ...(linux ? ['Debian 12 amd64'] : [])]);
    if (linux) {
      assert.match(notes, language === 'hu' ? /kísérleti Linux/ : /experimental Linux/);
      assert.match(home, /id="linux-amd64" data-platform="linux-amd64"/);
      assert.ok(home.includes('sudo apt install ./' + linux.filename + '</code>'));
      assert.match(home, /XWayland.*OpenGL 3\.3/);
      assert.match(legal, /data-i18n="linuxMaterialsLink"/);
    } else {
      assert.doesNotMatch(home, /linux-amd64|Debian 12|linuxInstall|linuxLimits|linuxHero|sudo apt install/i);
      assert.doesNotMatch(legal, /linuxMaterialsLink|linux-dependency-materials/);
    }
    if (legacy) {
      assert.match(notes, language === 'hu' ? /navigációs sávot/ : /navigation bar/);
      assert.match(legal, /data-i18n="mplSource">[^<]*MPL-2\.0/);
      assert.doesNotMatch(legal, /data-i18n="crossampSource(?:V1)?"/);
    } else {
      if (version === '0.1.0-rc.5') assert.match(notes, language === 'hu' ? /Fő funkciók/ : /Highlights/);
      assert.doesNotMatch(notes, /licen[cs]|\bMPL\b/i);
      assert.match(legal, /data-i18n="crossampSourceV1">[^<]*CrossAmp Code License 1\.0/);
      assert.doesNotMatch(legal, /data-i18n="crossampSource"/);
      assert.ok(legal.includes(project + '/blob/v' + version + '/licenses/CrossAmp-artwork.txt'));
      assert.doesNotMatch(home + legal + privacy + JSON.stringify(manifest), /mplSource|\bMPL[ -]2\.0\b|0\.1\.0-rc\.4/);
    }
    const sourceSection = home.match(/<section\b[^>]*\bid="source"[^>]*>[\s\S]*?<\/section>/)?.[0];
    assert.ok(sourceSection?.includes('href="/legal"'), 'Missing link to licences in the source section');
    assert.match(sourceSection, language === 'hu' ? />Fejlesztés</ : />Development</);
    assert.doesNotMatch(home, /\bMPL[ -]2\.0\b/);
    assert.match(legal, /data-i18n="currentCodeCopy">[^<]*CrossAmp Code License 2\.0/);
    assert.match(sourceSection, /CrossAmp Code License 2\.0/);
    assert.match(privacy, /GitHub Releases/);
    assert.match(privacy, /data-i18n="privacyDiscoveryCopy">[^<]*QR[^<]*multicast[^<]*12/);
    assert.match(privacy, /data-i18n="privacyTrustCopy">[^<]*DPAPI[^<]*Android Keystore/);
    for (const document of ['LICENSE','NOTICE.md']) assert.ok(legal.includes(project + '/blob/v' + version + '/' + document));
  }
  const ui = await promisify(execFile)(process.execPath, [path.join(root, 'test-release-ui.mjs'),
    '--manifest', path.join(directory, 'release-manifest.json')], {windowsHide:true});
  assert.equal(JSON.parse(ui.stdout).externalButtons, linux ? 4 : 3);
}
if (externalDownloads) {
  await assert.rejects(fs.access(path.join(dist,'downloads')),{code:'ENOENT'});
  const externalManifest = validateManifest(JSON.parse(await fs.readFile(path.join(dist,'release-manifest.json'),'utf8')));
  const entries = [...externalManifest.artifacts,...externalManifest.supplements].filter(item=>item.status === 'available');
  assert.ok(entries.length && entries.every(item=>item.downloadPage));
  if (['0.1.0-rc.4','0.1.0-rc.5','0.1.0-rc.6'].includes(externalManifest.version)) {
    await verifyGithubRelease(dist, externalManifest, JSON.parse(await fs.readFile(path.join(root, 'dependency-materials.json'), 'utf8')));
  }
}
if (siteOnly) {
  await assert.rejects(fs.access(path.join(dist,'downloads')),{code:'ENOENT'});
  await assert.rejects(fs.access(path.join(dist,'release-manifest.json')),{code:'ENOENT'});
}
const pages = pageNames.flatMap(page => [page, `en/${page}`, `hu/${page}`]);
const archivedBrandPaths = ['brand-concepts.html', 'brand/concepts', 'brand/brand-guide.md', 'brand/rights-registry.md',
  'brand/crossamp-github.png', 'brand/crossamp-social.png', 'brand/crossamp-social.svg'];
async function verifyPublicBrand(directory) {
  for (const file of archivedBrandPaths) await assert.rejects(fs.access(path.join(directory, file)), {code:'ENOENT'});
  for (const file of [...pages, 'site.js']) {
    assert.doesNotMatch(await fs.readFile(path.join(directory, file), 'utf8'), /Crossflow|Dual orbit|RecallAmp|CarryAmp|YesterAmp/i, `Archived brand content in ${file}`);
  }
  const brandHtml = await fs.readFile(path.join(directory, 'brand.html'), 'utf8');
  assert.match(brandHtml, /Signal gate/);
  for (const file of ['crossamp-mark.svg', 'crossamp-mark.png', 'crossamp-mark-mono.svg', 'crossamp-app-icon.png']) {
    assert.ok(brandHtml.includes(`download="${file}"`), `Missing final logo download: ${file}`);
    assert.equal(await fs.readFile(path.join(directory, 'brand', file), 'hex'), await fs.readFile(path.join(root, '..', 'assets', 'branding', file), 'hex'));
  }
}
await verifyPublicBrand(dist);
for (const language of ['en','hu']) {
  const folder = language === 'hu' ? 'hu' : '';
  const origin = language === 'hu' ? 'https://crossamp.vargajoe.hu' : 'https://crossamp.vargajoe.eu';
  const robots = await fs.readFile(path.join(dist,folder,'robots.txt'),'utf8');
  assert.equal(robots,`User-agent: *\nAllow: /\n\nSitemap: ${origin}/sitemap.xml\n`);
  const sitemap = await fs.readFile(path.join(dist,folder,'sitemap.xml'),'utf8');
  assert.ok(sitemap.includes('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'));
  assert.deepEqual([...sitemap.matchAll(/<loc>(.*?)<\/loc>/g)].map(m=>m[1]),
    ['/','/privacy','/legal','/brand'].map(route=>origin + route));
  for (const ext of ['png','svg']) {
    const file = `crossamp-social-${language}.${ext}`;
    assert.deepEqual(await fs.readFile(path.join(dist,'brand',file)),
      await fs.readFile(path.join(root,'..','assets','branding',file)));
  }
}
let translationCount = 0;
for (const page of pages) {
  const html = await fs.readFile(path.join(dist, page), 'utf8');
  const language = page.startsWith('hu/') ? 'hu' : 'en';
  const publicPath = path.basename(page) === 'index.html' ? '/' : '/' + path.basename(page, '.html');
  const origin = language === 'hu' ? 'https://crossamp.vargajoe.hu' : 'https://crossamp.vargajoe.eu';
  assert.ok(html.includes(`<link rel="canonical" href="${origin}${publicPath}">`));
  assert.ok(html.includes(`<meta property="og:image" content="${origin}/brand/crossamp-social-${language}.png">`));
  assert.doesNotMatch(html, /href="\/(?:index|legal|brand|privacy)\.html/);
  const measured = !!analytics?.pages.some(candidate => candidate.path === publicPath && candidate.lang === language);
  if (measured) assert.match(html, /src="\/consent\.js" defer><\/script><script src="\/analytics\.js"/);
  else assert.doesNotMatch(html, /<script src="\/(?:consent|analytics)\.js"/,
    'Disabled and presentation builds must omit both scripts: ' + page);
  assert.ok(html.includes(`<html lang="${language}">`), `Wrong static language in ${page}`);
  if (!page.includes('/')) assert.equal(html, await fs.readFile(path.join(dist, 'en', page), 'utf8'), `Default English page differs from /en/: ${page}`);
  assert.match(html, /name="viewport"/);
  const languageLinks = [...html.matchAll(/<a\b([^>]*\bdata-language="(en|hu)"[^>]*)>/g)];
  assert.equal(languageLinks.length, 2, `Native language links missing in ${page}`);
  for (const [, attributes, targetLanguage] of languageLinks) {
    const targetPage = path.basename(page) === 'index.html' ? '' : path.basename(page, '.html');
    const targetHost = targetLanguage === 'hu' ? 'crossamp.vargajoe.hu' : 'crossamp.vargajoe.eu';
    assert.ok(attributes.includes(`href="https://${targetHost}/${targetPage}"`), `Wrong language destination in ${page}`);
    assert.equal(attributes.includes('aria-current="page"'), targetLanguage === language, `Wrong active language in ${page}`);
  }
  assert.doesNotMatch(html, /<button\b[^>]*data-language=|\baria-pressed=/);
  for (const [,attributes] of html.matchAll(/<a\b([^>]*\bdata-preserve-language[^>]*)>/g)) {
    const href = /\bhref="([^"]*)"/.exec(attributes)?.[1];
    assert.match(href,/^\/(?!\/)/,`Non-local page link in ${page}`);
    assert.doesNotMatch(href,/^\/(?:en|hu)(?:\/|$)/,`Language prefix in public page link: ${page}`);
  }
  const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map(match => match[1]);
  assert.equal(new Set(ids).size, ids.length, `Duplicate IDs in ${page}`);
  for (const match of html.matchAll(/data-i18n(?:-aria|-alt)?="([^"]+)"/g)) {
    assert.equal(typeof english[match[1]], 'string', `Missing EN text: ${page} / ${match[1]}`);
    assert.ok(english[match[1]].trim());
    translationCount++;
  }
  for (const match of html.matchAll(/(?:href|src)="([^"]+)"/g)) {
    const value = match[1];
    if (/^(?:https?:|#)/.test(value)) {
      if (value.startsWith('#')) assert.ok(ids.includes(value.slice(1)), `Broken fragment in ${page}: ${value}`);
      continue;
    }
    assert.ok(value.startsWith('/'), `Non-root resource/link in ${page}: ${value}`);
    const [pathname, fragment] = value.split('?')[0].split('#');
    const targetPath = pathname.endsWith('/') ? `${pathname}index.html`
      : pageNames.includes(pathname.slice(1) + '.html') ? pathname + '.html' : pathname;
    const target = path.join(dist, targetPath.replace(/^\//, ''));
    await fs.access(target);
    if (fragment && targetPath.endsWith('.html')) {
      const targetHtml = await fs.readFile(target, 'utf8');
      assert.ok(targetHtml.includes(`id="${fragment}"`), `Broken cross-page fragment: ${value}`);
    }
  }
}
await assert.rejects(fs.access(path.join(dist, 'LICENSE.txt')), {code:'ENOENT'});
const noticePath = path.join('licenses', 'CrossAmp-artwork.txt');
const notice = await fs.readFile(path.join(root, '..', noticePath));
const codeLicense = await fs.readFile(path.join(root, '..', 'LICENSE'));
const artworkId = 'LicenseRef-CrossAmp-Artwork-1.1';
for (const language of ['en', 'hu']) {
  const legal = await fs.readFile(path.join(dist, language, 'legal.html'), 'utf8');
  assert.match(legal, /data-i18n="legalBrandCopy">[^<]*VargaJoe/);
  assert.match(legal, /data-i18n="artworkTerms">[^<]+/);
  assert.doesNotMatch(legal, /\bMIT\b/);
  const embedded = [...legal.matchAll(/<pre class="license-text" lang="en">([^<]+)<\/pre>/g)]
    .map(([, text]) => text.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&'));
  assert.deepEqual(embedded, [codeLicense, notice].map(bytes => bytes.toString('utf8').replaceAll('\r\n','\n').trim()));
}
const mediaNames = ['android-player.png', 'crossamp.mp4', 'halo-drift.milk', 'night-shift.wsz',
  'rights.json', 'silkwave.milk', 'silkwave.webp', 'stereo-aurora.png', 'windows-player.png'];
assert.deepEqual((await fs.readdir(path.join(dist, 'media'))).sort(), mediaNames);
const rights = JSON.parse(await fs.readFile(path.join(dist, 'media', 'rights.json'), 'utf8'));
assert.equal(rights.schemaVersion, 1);
assert.equal(rights.images.length, 1);
const imageRights = rights.images[0];
assert.equal(imageRights.file, 'stereo-aurora.png');
assert.equal(imageRights.preset, 'CrossAmp - stereo aurora.milk');
assert.equal(Object.hasOwn(imageRights,'texture'),false);
assert.equal(imageRights.license, artworkId);
assert.equal(imageRights.copyright, 'Copyright (c) 2026 VargaJoe');
const runtimeImage = await fs.readFile(path.join(dist, 'media', imageRights.file));
assert.equal(runtimeImage.subarray(0, 8).toString('hex'), '89504e470d0a1a0a');
assert.equal(runtimeImage.readUInt32BE(16), imageRights.width);
assert.equal(runtimeImage.readUInt32BE(20), imageRights.height);
assert.equal(createHash('sha256').update(runtimeImage).digest('hex'), imageRights.pngSha256);
assert.equal(await fs.readFile(path.join(dist, 'media', 'rights.json'), 'utf8'), await fs.readFile(path.join(root, 'media', 'rights.json'), 'utf8'));
const presetRoot = path.join(root, '..', 'assets', 'visualizations');
const sources = JSON.parse(await fs.readFile(path.join(presetRoot, 'licenses', 'SOURCE_MANIFEST.json'), 'utf8'));
const pinned = sources.find(entry => entry.file === 'presets/' + imageRights.preset);
assert.equal(pinned?.license, artworkId);
const preset = await fs.readFile(path.join(presetRoot, pinned.file));
assert.equal(createHash('sha256').update(preset).digest('hex'), pinned.sha256);
assert.equal(rights.licenseText, notice.toString('utf8').replaceAll('\r\n','\n').trim());
// Inspect decoded strings: JSON-escaped newlines after a colon are not drive paths.
function verifyPublicMetadata(value) {
  if (typeof value === 'string') {
    assert.doesNotMatch(value, /(?:[A-Za-z]:[\\/]|\\\\[^\\\s]+\\|\/(?:Users|home|private)\/|Authorization\s*:|Bearer\s+)/i);
  } else if (value && typeof value === 'object') {
    for (const [key, entry] of Object.entries(value)) {
      verifyPublicMetadata(key); verifyPublicMetadata(entry);
    }
  }
}
verifyPublicMetadata(rights);
assert.deepEqual(Object.keys(rights.showcase).sort(), mediaNames.filter(name => !['rights.json','stereo-aurora.png'].includes(name)));
for (const [file, record] of Object.entries(rights.showcase)) {
  const bytes = await fs.readFile(path.join(dist, 'media', file));
  assert.equal(createHash('sha256').update(bytes).digest('hex'), record.sha256);
  assert.equal(record.license, artworkId);
  assert.equal(record.copyright, 'Copyright (c) 2026 VargaJoe');
  if (file.endsWith('.png')) {
    assert.equal(bytes.readUInt32BE(16), record.width);
    assert.equal(bytes.readUInt32BE(20), record.height);
  } else if (file.endsWith('.webp')) {
    assert.equal(bytes.toString('ascii', 8, 12), 'WEBP');
  } else if (file.endsWith('.mp4')) {
    assert.equal(bytes.toString('ascii', 4, 8), 'ftyp');
  } else if (file.endsWith('.milk')) {
    const preset = bytes.toString();
    assert.match(preset, /\[preset00\]/);
    const licenses = preset.split(/\r?\n/).filter(line => line.includes('SPDX-License-Identifier:'));
    assert.deepEqual(licenses, [`// SPDX-License-Identifier: ${record.license}`], file);
  } else {
    assert.equal(bytes.toString('ascii', 0, 2), 'PK');
  }
}
const galleryHtml = await fs.readFile(path.join(dist, 'index.html'), 'utf8');
assert.match(galleryHtml, /aria-labelledby="runtime-title"/);
assert.match(galleryHtml, new RegExp(`src="/media/stereo-aurora\\.png"[^>]*width="${imageRights.width}"[^>]*height="${imageRights.height}"[^>]*data-i18n-alt="runtimeImageAlt"`));
assert.doesNotMatch(galleryHtml, /media\/(?:tone|external|imported)[^"\s]*/);
assert.deepEqual([...galleryHtml.matchAll(/data-supplement="([^"]+)"/g)].map(match=>match[1]).sort(), ['windows-installer']);

// In-memory examples test the boundary contract; no sample download is created.
const base = {schemaVersion:1, version:'0.1.0-rc.1', channel:'release-candidate', qualification:'partial', generatedAt:'2026-10-11T00:00:00Z', artifacts:[]};
const good = {platform:'windows-x64', status:'available', file:'downloads/CrossAmp-0.1.0-rc.1-windows-x64.zip', filename:'CrossAmp-0.1.0-rc.1-windows-x64.zip', bytes:100, sha256:'a'.repeat(64), artifactVerified:true, qualification:'partial', evidence:{testedAt:'2026-10-11T00:00:00Z', summary:{hu:'Tesztkör', en:'Test scope'}}};
assert.equal(validateManifest({...base, artifacts:[good]}).artifacts.length, 1);
const externalPage = 'https://example.org/file/public-release#public-file-key';
assert.equal(validateManifest({...base, artifacts:[{...good,downloadPage:externalPage}]}).artifacts[0].downloadPage, externalPage);
const invalid = [
  {...good, file:'downloads/../private.zip'}, {...good, file:'https://example.org/fake.zip'},
  {...good, artifactVerified:false}, {...good, bytes:0}, {...good, sha256:'missing'},
  {...good, qualification:'pending'}, {...good, evidence:{testedAt:'2026-10-11', summary:{hu:'',en:'Only English'}}},
  {...good, filename:'wrong.zip'}, {...good, filename:'fake.apk',file:'downloads/fake.apk'}
];
for (const downloadPage of ['', null, 'http://example.org/release', 'javascript:alert(1)',
    '//example.org/release', 'https://user:password@example.org/release',
    'https://localhost/release', 'https://127.0.0.1/release', 'https://[::1]/release',
    'https://192.168.1.4/release', 'https://example.local/release',
    'https://example.org/release?access_token=secret', 'https://example.org/release#access_token=secret',
    'https://example.org/release?%61ccess_token=secret', 'https://example.org:8443/release']) {
  invalid.push({...good,downloadPage});
}
for (const item of invalid) assert.throws(() => validateManifest({...base, artifacts:[item]}));
assert.throws(() => validateManifest({...base, artifacts:[good,good]}));
assert.throws(() => validateManifest({...base, version:'release-ready'}));
const supplement = { ...good, kind:'windows-installer', file:'downloads/fixture-installer.exe', filename:'fixture-installer.exe' };
delete supplement.platform;
assert.equal(validateManifest({...base, artifacts:[good], supplements:[supplement]}).supplements.length, 1);
const checksums = {...supplement,kind:'checksums',filename:'SHA256SUMS.txt',file:'downloads/SHA256SUMS.txt'};
assert.equal(validateManifest({...base,artifacts:[],supplements:[checksums]}).supplements[0].kind,'checksums');
assert.throws(()=>validateManifest({...base,artifacts:[],supplements:[{...checksums,filename:'wrong.apk',file:'downloads/wrong.apk'}]}));
const invalidSupplements = [
  {...supplement, kind:'unknown'}, {...supplement, filename:'bad.zip',file:'downloads/bad.zip'},
  {...supplement, artifactVerified:false}, {...supplement, file:'downloads/../escape.exe'},
  {...supplement, evidence:{testedAt:'2026-10-11T00:00:00Z',summary:{hu:'C:\\Users\\private\\file',en:'Test'}}}
];
for (const item of invalidSupplements) assert.throws(() => validateManifest({...base, artifacts:[], supplements:[item]}));
assert.throws(() => validateManifest({...base, artifacts:[], supplements:[supplement,supplement]}));
assert.throws(() => validateManifest({...base, artifacts:[good], supplements:[{...good, kind:'corresponding-source'}]}));
const sanitized = validateManifest({...base, buildReceipt:{privatePath:'fixture'}, artifacts:[{...good, receiptToken:'fixture'}], supplements:[supplement]});
assert.equal(sanitized.publication, 'local-only');
assert.equal('buildReceipt' in sanitized, false);
assert.equal('receiptToken' in sanitized.artifacts[0], false);

// Use a separate owned loopback preview process and always tear it down.
const port = 44173;
const child = spawn(process.execPath, [path.join(root, 'preview.mjs'), String(port), ...(siteOnly ? ['--site-only'] : externalDownloads ? ['--external-downloads'] : [])], {stdio:['ignore','pipe','pipe'], windowsHide:true});
let startup = '';
child.stdout.on('data', chunk => { startup += chunk; });
let stderr = '';
child.stderr.on('data', chunk => { stderr += chunk; });
try {
  await new Promise((resolve, reject) => {
    const timeout = setTimeout(() => reject(new Error(`Preview startup timed out: ${stderr}`)), 5000);
    child.once('exit', code => { clearTimeout(timeout); reject(new Error(`Preview exited ${code}: ${stderr}`)); });
    child.stdout.on('data', () => { if (startup.includes('Local:')) { clearTimeout(timeout); resolve(); } });
  });
  const origin = `http://127.0.0.1:${port}`;
  const index = await fetch(`${origin}/`);
  assert.equal(index.status, 200);
  assert.ok(index.headers.get('Content-Security-Policy').includes("default-src 'self'"));
  const body = await index.text();
  assert.match(body, /data-page="home"/);
  const head = await fetch(`${origin}/index.html`, {method:'HEAD'});
  assert.equal(head.status, 200);
  assert.equal(Number(head.headers.get('Content-Length')), (await fs.stat(path.join(dist, 'index.html'))).size);
  assert.equal((await fetch(`${origin}/.git/config`)).status, 404);
  assert.equal((await fetch(`${origin}/%2e%2e%2fREADME.md`)).status, 404);
  assert.equal((await fetch(`${origin}/`, {method:'POST'})).status, 405);
  for (const file of [...pages, 'en/', 'hu/', 'robots.txt', 'hu/robots.txt', 'sitemap.xml', 'hu/sitemap.xml',
    'brand/crossamp-social-en.png', 'brand/crossamp-social-hu.png', 'brand/crossamp-mark.svg', 'brand/crossamp-mark.png', 'brand/crossamp-mark-mono.svg', 'brand/crossamp-app-icon.png']) {
    assert.equal((await fetch(`${origin}/${file}`)).status, 200, file);
  }
  for (const page of ['privacy', 'legal', 'brand']) {
    assert.equal(await (await fetch(`${origin}/${page}`)).text(), await fs.readFile(path.join(dist, page + '.html'), 'utf8'));
  }
  for (const file of [...archivedBrandPaths, 'brand/concepts/crossflow.svg', 'brand/concepts/dual-orbit.svg', 'brand/concepts/signal-gate.svg']) {
    assert.equal((await fetch(`${origin}/${file}`)).status, 404, file);
  }
  if (siteOnly) {
    assert.equal((await fetch(`${origin}/release-manifest.json`)).status,404);
    assert.equal((await fetch(`${origin}/downloads/`)).status,404);
  }
  if (externalDownloads) {
    const served = validateManifest(await (await fetch(`${origin}/release-manifest.json`)).json());
    assert.ok([...served.artifacts,...served.supplements].filter(item=>item.status === 'available').every(item=>item.downloadPage));
    assert.equal((await fetch(`${origin}/downloads/`)).status,404);
  }
  console.log(JSON.stringify({output:path.basename(dist), pages:pages.length, translatedElements:translationCount, unsafeManifestCasesRejected:invalid.length + invalidSupplements.length + 4, localLinkAndLicenseChecks:'passed', previewHttpChecks:'passed', browserVisualQA:'not performed by this check'}, null, 2));
} finally {
  if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; }
}

// A disposable replica exercises package whitelisting and checksum gates without
// writing a sample manifest or fake download into the real website staging area.
const temporary = await fs.mkdtemp(path.join(root, '.verify-'));
const replica = path.join(temporary, 'website');
const analyticsFixture = {
  GA4_STREAM_CONFIGURED:'true', GA4_MEASUREMENT_ID:'G-SYNTHETIC01', GA4_APP_NAME:'synthetic-crossamp',
  GA4_LINKER_DOMAINS:'vargajoe.hu,vargajoe.eu',
  GA4_APP_HOSTS_JSON:JSON.stringify({'crossamp.vargajoe.hu':'synthetic-crossamp','crossamp.vargajoe.eu':'synthetic-crossamp'}),
  CROSSAMP_ANALYTICS_PUBLIC_PAGES_JSON:JSON.stringify([{path:'/',lang:'en',title:'Synthetic CrossAmp'}])
};
const runBuild = (args = [], overrides = {}, inherited = process.env) => new Promise((resolve, reject) => {
  const environment = {...inherited, CROSSAMP_DEPENDENCY_MATERIALS_URL:'https://example.org/dependency-materials#public-file-key'};
  for (const key of Object.keys(environment)) if (/^CROSSAMP_(?:DOWNLOAD|SITE)_/.test(key)) delete environment[key];
  const build = spawn(process.execPath, [path.join(replica, 'build.mjs'), ...args], {env:{...environment,...overrides},stdio:['ignore','pipe','pipe'], windowsHide:true});
  let stdout = '', errors = '';
  build.stdout.on('data', chunk => { stdout += chunk; });
  build.stderr.on('data', chunk => { errors += chunk; });
  build.once('error', reject);
  build.once('exit', code => resolve({code, stdout, errors}));
});
try {
  await fs.mkdir(replica, {recursive:true});
  for (const file of ['build.mjs','release-contract.mjs','release-config.mjs','site-routing.mjs','seo.mjs','localization.mjs','analytics-config.mjs','consent.js','analytics.js','analytics.css','index.html','privacy.html','legal.html','brand.html','styles.css','site.js']) {
    await fs.copyFile(path.join(root,file), path.join(replica,file));
  }
  const dependencyFixture = JSON.parse(await fs.readFile(path.join(root, 'dependency-materials.json'), 'utf8'));
  delete dependencyFixture.linux;
  await fs.writeFile(path.join(replica, 'dependency-materials.json'), JSON.stringify({...dependencyFixture, version:base.version}));
  const replicaMedia = path.join(replica, 'media');
  await fs.mkdir(replicaMedia);
  for (const file of ['rights.json','stereo-aurora.png','windows-player.png','crossamp.mp4','silkwave.webp']) {
    await fs.copyFile(path.join(root, 'media', file), path.join(replicaMedia, file));
  }
  for (const source of ['docs/screenshots/android-player.png', 'extras/night-shift/CrossAmp - Night Shift.wsz',
    'extras/showcase/CrossAmp - Halo Drift.milk', 'extras/showcase/CrossAmp - Silkwave.milk']) {
    const target = path.join(temporary, source);
    await fs.mkdir(path.dirname(target), {recursive:true});
    await fs.copyFile(path.join(root, '..', source), target);
  }
  await fs.writeFile(path.join(replicaMedia, 'unlisted-screen.png'), 'Unapproved image fixture; must not be copied');
  await fs.writeFile(path.join(replicaMedia, 'README.md'), 'Source documentation; must not be copied');
  const brand = path.join(temporary,'assets','branding');
  await fs.mkdir(brand, {recursive:true});
  for (const file of ['crossamp-mark.svg','crossamp-mark.png','crossamp-mark-mono.svg','crossamp-app-icon.svg','crossamp-app-icon.png','favicon.ico','apple-touch-icon.png','crossamp-social-en.svg', 'crossamp-social-en.png', 'crossamp-social-hu.svg', 'crossamp-social-hu.png','brand-guide.md','rights-registry.md']) await fs.copyFile(path.join(root,'..','assets','branding',file),path.join(brand,file));
  await fs.mkdir(path.join(brand,'concepts'),{recursive:true});
  for (const file of ['crossflow.svg','dual-orbit.svg','signal-gate.svg']) await fs.copyFile(path.join(root,'..','assets','branding','concepts',file),path.join(brand,'concepts',file));
  await fs.mkdir(path.join(temporary, path.dirname(noticePath)), {recursive:true});
  await fs.writeFile(path.join(temporary, noticePath), notice);
  await fs.writeFile(path.join(temporary, 'LICENSE'), codeLicense);
  const staging = path.join(replica,'public','downloads');
  await fs.mkdir(staging, {recursive:true});
  const files = [
    {platform:'windows-x64', filename:'fixture-windows.zip'},
    {kind:'windows-installer', filename:'fixture-installer.exe'},
    {kind:'corresponding-source', filename:'fixture-source.zip'},
    {kind:'third-party-notices', filename:'fixture-notices.txt'}
  ];
  const entries = [];
  for (const item of files) {
    const content = Buffer.from(`Isolated verification fixture only: ${item.filename}`);
    await fs.writeFile(path.join(staging,item.filename),content);
    entries.push({...good,...item,file:`downloads/${item.filename}`,bytes:content.length,sha256:createHash('sha256').update(content).digest('hex'),internalReceipt:{privatePath:'fixture'}});
  }
  for (const entry of entries.filter(item => item.kind)) delete entry.platform;
  const fixture = {...base,buildReceipt:{privatePath:'fixture'},artifacts:[entries[0]],supplements:entries.slice(1)};
  const manifestFile = path.join(replica,'public','release-manifest.json');
  await fs.writeFile(manifestFile,JSON.stringify(fixture));
  await fs.writeFile(path.join(staging,'unlisted-sample.zip'),'Must not be copied');
  await fs.writeFile(path.join(replica,'public','sample-output.txt'),'Must not be copied');
  // Replica fixtures must be independent of the caller's production routing.
  const built = await runBuild([], {}, {...process.env,
    CROSSAMP_SITE_CANONICAL_URL:'invalid-ambient-canonical',
    CROSSAMP_SITE_UNRECOGNIZED:'do-not-publish-ambient-routing'});
  assert.equal(built.code,0,built.errors);
  await verifyRedirects(path.join(replica, 'dist'), languageRedirects());
  await verifyPublicBrand(path.join(replica, 'dist'));
  assert.deepEqual((await fs.readdir(path.join(replica, 'dist', 'media'))).sort(), mediaNames);
  const served = JSON.parse(await fs.readFile(path.join(replica,'dist','release-manifest.json'),'utf8'));
  assert.equal(served.supplements.length,1);
  assert.equal(served.publication,'local-only');
  assert.equal(JSON.stringify(served).includes('privatePath'),false);
  for (const entry of entries.slice(0,2)) await fs.access(path.join(replica,'dist',entry.file));
  for (const entry of entries.slice(2)) {
    await assert.rejects(fs.access(path.join(replica,'dist',entry.file)), {code:'ENOENT'});
    assert.equal(JSON.stringify(served).includes(entry.filename), false);
  }
  await assert.rejects(fs.access(path.join(replica,'dist','downloads','unlisted-sample.zip')),{code:'ENOENT'});
  await assert.rejects(fs.access(path.join(replica,'dist','sample-output.txt')),{code:'ENOENT'});
  const originalServedManifest = await fs.readFile(path.join(replica,'dist','release-manifest.json'),'utf8');
  const siteOnly = await runBuild(['--site-only'], analyticsFixture);
  assert.equal(siteOnly.code,0,siteOnly.errors);
  assert.equal(JSON.parse(siteOnly.stdout).verifiedDownloadFiles,0);
  const siteOutput = path.join(replica,'dist-site');
  await fs.access(path.join(siteOutput,'index.html'));
  assert.doesNotMatch(await fs.readFile(path.join(siteOutput,'index.html'),'utf8'), /<script src="\/(?:consent|analytics)\.js"/,
    'Presentation mode must ignore complete ambient analytics settings.');
  await verifyPublicBrand(siteOutput);
  assert.deepEqual((await fs.readdir(path.join(siteOutput,'media'))).sort(),mediaNames);
  await assert.rejects(fs.access(path.join(siteOutput,'downloads')),{code:'ENOENT'});
  await assert.rejects(fs.access(path.join(siteOutput,'release-manifest.json')),{code:'ENOENT'});
  assert.equal(await fs.readFile(path.join(replica,'dist','release-manifest.json'),'utf8'),originalServedManifest);
  // External-page output has no native downloads and works without local staged binaries.
  // Keep the test-only URLs in this disposable replica, never in real release staging.
  const linkedFixture = structuredClone(fixture);
  for (const [number, entry] of [...linkedFixture.artifacts, ...linkedFixture.supplements].entries()) {
    entry.downloadPage = `https://example.org/file/release-${number}#public-file-key`;
  }
  const linkedManifest = path.join(temporary, 'linked-fixture.json');
  await fs.writeFile(linkedManifest, JSON.stringify(linkedFixture));
  const heldStaging = path.join(replica,'held-download-fixtures');
  assert.ok(staging.startsWith(temporary + path.sep) && heldStaging.startsWith(temporary + path.sep));
  await fs.rename(staging,heldStaging);
  let external;
  try { external = await runBuild(['--external-downloads','--manifest',linkedManifest], analyticsFixture); }
  finally { await fs.rename(heldStaging,staging); }
  assert.equal(external.code,0,external.errors);
  assert.equal(JSON.parse(external.stdout).verifiedDownloadFiles,0);
  assert.equal(JSON.parse(external.stdout).linkedDownloadPages,2);
  const externalOutput = path.join(replica,'dist-external');
  assert.deepEqual(await fs.readFile(path.join(externalOutput,'consent.js')), await fs.readFile(path.join(root,'consent.js')));
  assert.match(await fs.readFile(path.join(externalOutput,'index.html'),'utf8'), /src="\/consent\.js" defer><\/script><script src="\/analytics\.js"/);
  for (const file of ['hu/index.html','privacy.html']) {
    assert.doesNotMatch(await fs.readFile(path.join(externalOutput,file),'utf8'), /<script src="\/(?:consent|analytics)\.js"/);
  }
  await assert.rejects(fs.access(path.join(externalOutput,'downloads')),{code:'ENOENT'});
  await verifyPublicBrand(externalOutput);
  const externalServed = await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8');
  assert.equal(JSON.parse(externalServed).artifacts[0].downloadPage,linkedFixture.artifacts[0].downloadPage);
  assert.equal(externalServed.includes('privatePath'),false);
  assert.equal(await fs.readFile(path.join(replica,'dist','release-manifest.json'),'utf8'),originalServedManifest);
  const routingEnvironment = {
    CROSSAMP_SITE_CANONICAL_URL:'https://Example.org/',
    CROSSAMP_SITE_REDIRECT_HOSTS:'EXAMPLE.net, www.example.net, example.NET',
  };
  const expectedRules = languageRedirects() + 'http://example.net/* https://example.org/:splat 301!\n' +
    'https://example.net/* https://example.org/:splat 301!\n' +
    'http://www.example.net/* https://example.org/:splat 301!\n' +
    'https://www.example.net/* https://example.org/:splat 301!\n';
  assert.equal(siteRedirects({}), languageRedirects());
  assert.equal(siteRedirects({CROSSAMP_SITE_CANONICAL_URL:'https://example.org'}), languageRedirects());
  assert.equal(siteRedirects(routingEnvironment), expectedRules);
  for (const [mode, output] of [
    [[],path.join(replica,'dist')],
    [['--external-downloads','--manifest',linkedManifest],externalOutput],
  ]) {
    const routed = await runBuild(mode, routingEnvironment);
    assert.equal(routed.code,0,routed.errors);
    assert.equal(JSON.parse(routed.stdout).hostRedirectRules, expectedRules.trim().split('\n').length);
    await verifyRedirects(output,expectedRules);
  }
  const invalidRouting = [
    [{CROSSAMP_SITE_REDIRECT_HOSTS:'example.net'},'CROSSAMP_SITE_CANONICAL_URL'],
    [{CROSSAMP_SITE_UNKNOWN:'do-not-print-this-setting-value'},'CROSSAMP_SITE_UNKNOWN'],
    ...['', 'http://example.org', 'https://example.org/path', 'https://example.org?lang=en',
      'https://example.org#fragment', 'https://user:password@example.org', 'https://example.org:8443',
      'https://127.0.0.1', 'https://0x7f.0x0.0x0.0x1', 'https://[::1]', 'https://localhost',
      'https://example.local', 'https://example.internal', 'https://example.test',
      'https://example.org\nhttps://example.net', 'https://https://example.org',
      'https://-bad.example.org', 'https://example..org', `https://${'a'.repeat(64)}.org`,
    ].map(value => [{CROSSAMP_SITE_CANONICAL_URL:value},'CROSSAMP_SITE_CANONICAL_URL']),
    ...['', ' ', 'example.net,', 'example.net,,www.example.net', 'https://example.net',
      'user:password@example.net', 'example.net/path', 'example.net?lang=en',
      'example.net#fragment', 'example.net:443', '*.example.net', '127.0.0.1', '[::1]',
      'localhost', 'example.localhost', 'example.home.arpa', 'example.invalid',
      'example.net\r\nhttps://example.com', 'example.net\t', 'EXAMPLE.ORG',
    ].map(value => [{...routingEnvironment,CROSSAMP_SITE_REDIRECT_HOSTS:value},'CROSSAMP_SITE_REDIRECT_HOSTS']),
  ];
  const preservedPage = await fs.readFile(path.join(externalOutput,'index.html'),'utf8');
  for (const [environment, key] of invalidRouting) {
    assert.throws(() => siteRedirects(environment), {message:`Invalid site environment variable: ${key}`});
    const rejectedRouting = await runBuild(['--external-downloads','--manifest',linkedManifest],environment);
    assert.notEqual(rejectedRouting.code,0);
    assert.match(rejectedRouting.errors,new RegExp(`Invalid site environment variable: ${key}`));
    assert.equal(rejectedRouting.stdout,'');
    assert.equal(await fs.readFile(path.join(externalOutput,'index.html'),'utf8'),preservedPage);
    assert.equal(await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8'),externalServed);
    await verifyRedirects(externalOutput,expectedRules);
  }
  const rejectedBundledRouting = await runBuild([],{CROSSAMP_SITE_REDIRECT_HOSTS:'example.net'});
  assert.notEqual(rejectedBundledRouting.code,0);
  await verifyRedirects(path.join(replica,'dist'),expectedRules);
  const presentationRouting = await runBuild(['--site-only'],{
    CROSSAMP_SITE_CANONICAL_URL:'invalid-canonical',
    CROSSAMP_SITE_REDIRECT_HOSTS:'invalid-alias',
    CROSSAMP_SITE_UNKNOWN:'do-not-publish-presentation-routing',
  });
  assert.equal(presentationRouting.code,0,presentationRouting.errors);
  await verifyRedirects(siteOutput,'');
  for (const [mode, output] of [
    [[],path.join(replica,'dist')],
    [['--external-downloads','--manifest',linkedManifest],externalOutput],
  ]) {
    const unrouted = await runBuild(mode,{CROSSAMP_SITE_CANONICAL_URL:'https://example.org'});
    assert.equal(unrouted.code,0,unrouted.errors);
    await verifyRedirects(output,languageRedirects());
    assert.equal((await fs.readFile(path.join(output,'site.js'),'utf8')).includes('do-not-publish-ambient-routing'),false);
  }
  console.log(JSON.stringify({hostRedirectRules:'passed',exactForcedHttpAndHttpsRules:true,
    normalizedAndDeduplicatedHosts:true,unsafeRoutingConfigurationsRejected:invalidRouting.length,
    rejectedRoutingPreservesOutput:true,replicaIgnoresAmbientRouting:true,
    presentationIgnoresAllRoutingEnvironment:true,unconfiguredRoutingHasLanguageDefaults:true},null,2));
  const envOverride = 'https://example.net/relocated-release#replacement-public-key';
  const envBuilt = await runBuild(['--external-downloads','--manifest',linkedManifest], {
    CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL:envOverride,
    CROSSAMP_PRIVATE_BUILD_SECRET:'do-not-publish-this-fixture-value'});
  assert.equal(envBuilt.code,0,envBuilt.errors);
  const envServed = await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8');
  const envManifest = JSON.parse(envServed);
  assert.equal(envManifest.artifacts[0].downloadPage,envOverride);
  assert.equal(envManifest.artifacts[0].sha256,linkedFixture.artifacts[0].sha256);
  assert.equal(envManifest.supplements[0].downloadPage,linkedFixture.supplements[0].downloadPage);
  assert.equal(envServed.includes('do-not-publish-this-fixture-value'),false);
  assert.equal(envBuilt.stdout.includes(envOverride),false);
  assert.equal(envBuilt.stdout.includes('do-not-publish-this-fixture-value'),false);
  for (const overrides of [
    {CROSSAMP_DEPENDENCY_MATERIALS_URL:'http://example.org/insecure'},
    {CROSSAMP_DEPENDENCY_MATERIALS_URL:'https://user:password@example.org/private'},
    {CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL:''},
    {CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL:'http://example.org/insecure'},
    {CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL:'https://user:password@example.org/private'},
    {CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL_TYPO:envOverride},
  ]) {
    const rejectedEnv = await runBuild(['--external-downloads','--manifest',linkedManifest],overrides);
    assert.notEqual(rejectedEnv.code,0);
    assert.equal(await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8'),envServed);
    assert.equal(rejectedEnv.errors.includes('user:password'),false);
  }
  const manifestWithoutLinks = structuredClone(linkedFixture);
  for (const entry of [...manifestWithoutLinks.artifacts,...manifestWithoutLinks.supplements]) delete entry.downloadPage;
  await fs.writeFile(linkedManifest,JSON.stringify(manifestWithoutLinks));
  const allEnvPages = {
    CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL:'https://example.net/portable#public-file-key',
    CROSSAMP_DOWNLOAD_WINDOWS_SETUP_URL:'https://example.net/setup#public-file-key',
    CROSSAMP_DOWNLOAD_SOURCE_URL:'https://example.net/source#public-file-key',
    CROSSAMP_DOWNLOAD_NOTICES_URL:'https://example.net/notices#public-file-key',
  };
  const allEnvBuilt = await runBuild(['--external-downloads','--manifest',linkedManifest],allEnvPages);
  assert.equal(allEnvBuilt.code,0,allEnvBuilt.errors);
  const allEnvServed = await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8');
  assert.equal(JSON.parse(allEnvServed).artifacts[0].downloadPage,allEnvPages.CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL);
  assert.equal(allEnvServed.includes('example.net/source'),false);
  assert.equal(allEnvServed.includes('example.net/notices'),false);
  const mpl = structuredClone(manifestWithoutLinks);
  mpl.applicationLicense = 'MPL-2.0';
  mpl.qualification = 'qualified';
  const mplArgs = ['--external-downloads','--manifest',linkedManifest];
  await fs.writeFile(linkedManifest,JSON.stringify(mpl));
  assert.notEqual((await runBuild(mplArgs,allEnvPages)).code,0, 'Reject the private companion');
  const source = mpl.supplements.find(entry => entry.kind === 'corresponding-source');
  Object.assign(source,{filename:'CrossAmp-source.zip',file:'downloads/CrossAmp-source.zip',qualification:'qualified'});
  await fs.writeFile(linkedManifest,JSON.stringify(mpl));
  assert.notEqual((await runBuild(mplArgs,allEnvPages)).code,0, 'Ignore the legacy source URL');
  const sourcePage = 'https://example.net/reviewed-app-source';
  const mplBuild = await runBuild(mplArgs,{...allEnvPages,CROSSAMP_DOWNLOAD_APP_SOURCE_URL:sourcePage});
  assert.equal(mplBuild.code,0,mplBuild.errors);
  for (const language of ['en','hu']) {
    const html = await fs.readFile(path.join(externalOutput,language,'legal.html'),'utf8');
    assert.ok(html.includes(sourcePage) && html.includes(source.sha256) && html.includes('MPL-2.0'));
    assert.ok(html.includes('legalCodeCopy') && !html.includes(allEnvPages.CROSSAMP_DOWNLOAD_SOURCE_URL));
  }
  const custom = {...mpl, applicationLicense:'LicenseRef-CrossAmp-2.0'};
  for (const mutate of [
    input => input.applicationLicense = 'LicenseRef-Unknown',
    input => input.version = '0.1.0-rc.2',
    input => input.version = '0.1.0-rc.3',
    input => input.qualification = 'partial',
    input => input.supplements = [],
    input => input.supplements.find(item => item.kind === 'corresponding-source').qualification = 'partial',
    input => Object.assign(input.supplements.find(item => item.kind === 'corresponding-source'),
      {filename:'audit-companion.zip',file:'downloads/audit-companion.zip'}),
  ]) {
    const bad = structuredClone(custom);
    mutate(bad);
    assert.throws(() => applicationDownloads(bad));
  }
  await fs.writeFile(linkedManifest,JSON.stringify(custom));
  assert.notEqual((await runBuild(mplArgs,allEnvPages)).code,0, 'Legacy URL cannot replace matching source');
  const customBuild = await runBuild(mplArgs,{...allEnvPages,CROSSAMP_DOWNLOAD_APP_SOURCE_URL:sourcePage});
  assert.equal(customBuild.code,0,customBuild.errors);
  const published = JSON.parse(await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8'));
  assert.equal(published.applicationLicense, custom.applicationLicense);
  for (const language of ['en','hu']) {
    const html = await fs.readFile(path.join(externalOutput,language,'legal.html'),'utf8');
    assert.match(html, /data-i18n="crossampSource">[^<]*CrossAmp Code License 2\.0/);
    assert.ok(html.includes(sourcePage) && html.includes(source.sha256));
    assert.doesNotMatch(html, /data-i18n="mplSource"|blob\/v0\.1\.0-rc\.4/);
  }
  await fs.writeFile(linkedManifest,JSON.stringify(manifestWithoutLinks));
  assert.equal((await runBuild(mplArgs,allEnvPages)).code,0);
  const missingEnvPage = {...allEnvPages}; delete missingEnvPage.CROSSAMP_DOWNLOAD_WINDOWS_SETUP_URL;
  const missingEnvBuild = await runBuild(['--external-downloads','--manifest',linkedManifest],missingEnvPage);
  assert.notEqual(missingEnvBuild.code,0);
  assert.match(missingEnvBuild.errors,/CROSSAMP_DOWNLOAD_WINDOWS_SETUP_URL/);
  assert.equal(await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8'),allEnvServed);
  const presentationEnv = await runBuild(['--site-only'],{CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL:'invalid'});
  assert.equal(presentationEnv.code,0,presentationEnv.errors);
  await fs.writeFile(linkedManifest,JSON.stringify(linkedFixture));
  const restoredLinks = await runBuild(['--external-downloads','--manifest',linkedManifest]);
  assert.equal(restoredLinks.code,0,restoredLinks.errors);
  assert.equal(await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8'),externalServed);
  console.log(JSON.stringify({environmentDownloadUrls:'passed',envOverridesManifest:true,
    metadataOnlyManifestSupported:true,missingEmptyUnsafeAndUnknownEnvRejected:true,
    unrelatedEnvironmentNotPublished:true,presentationIgnoresDownloadEnvironment:true,
    rejectedBuildRetainsPreviousOutput:true},null,2));
  delete linkedFixture.supplements[0].downloadPage;
  await fs.writeFile(linkedManifest,JSON.stringify(linkedFixture));
  const incompleteExternal = await runBuild(['--external-downloads','--manifest',linkedManifest]);
  assert.notEqual(incompleteExternal.code,0);
  assert.match(incompleteExternal.errors,/downloadPage/);
  assert.equal(await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8'),externalServed);
  console.log(JSON.stringify({externalDownloadBuild:'passed',localBinariesNotRequired:true,
    binaryDownloadsExcluded:true,publicUrlFragmentsPreserved:true,privateReceiptFieldsStripped:true,
    incompleteExternalManifestRejectedBeforeOutputChange:true},null,2));

  // Build an isolated GitHub release. Hash only the fixture payloads here and
  // leave the real manifests, dependency metadata and staged downloads untouched.
  const metadata = filename => {
    const bytes = Buffer.from('Isolated GitHub release test: ' + filename);
    return {filename, bytes:bytes.length, sha256:createHash('sha256').update(bytes).digest('hex')};
  };
  const releaseFile = (identity, filename) => ({...identity, ...metadata(filename), file:'downloads/' + filename,
    status:'available', qualification:'qualified', artifactVerified:true, evidence:good.evidence});
  for (const [version, applicationLicense, wrongLicense, includeLinux = false] of [
    ['0.1.0-rc.4', mpl.applicationLicense, custom.applicationLicense],
    ['0.1.0-rc.5', 'LicenseRef-CrossAmp-1.0', custom.applicationLicense],
    ['0.1.0-rc.6', 'LicenseRef-CrossAmp-1.0', custom.applicationLicense],
    ['0.1.0-rc.6', 'LicenseRef-CrossAmp-1.0', custom.applicationLicense, true],
  ]) {
    const prefix = 'CrossAmp-' + version;
    const githubFixture = {...base, version, applicationLicense, qualification:'qualified',
      artifacts:[releaseFile({platform:'windows-x64'},prefix + '-windows-x64-portable.zip'),
        releaseFile({platform:'android-arm64'},prefix + '-android-arm64.apk')],
      supplements:[releaseFile({kind:'windows-installer'},prefix + '-windows-x64-setup.exe'),
        releaseFile({kind:'corresponding-source'},'CrossAmp-source.zip')]};
    const pinned = {schemaVersion:1, version, ...metadata(prefix + '-dependency-materials.zip')};
    const linux = {...releaseFile({platform:'linux-amd64'},prefix + '-linux-amd64.deb'), qualification:'partial'};
    const linuxKit = metadata(prefix + '-linux-dependency-materials.zip');
    if (includeLinux) {
      githubFixture.artifacts.push(linux);
      pinned.linux = linuxKit;
    } else if (version !== '0.1.0-rc.6') {
      assert.throws(() => applicationDownloads({...githubFixture, artifacts:[...githubFixture.artifacts, linux]}));
    }
    const pinnedPath = path.join(replica, 'dependency-materials.json');
    const priorMetadata = await fs.readFile(pinnedPath);
    const oldSettings = Object.fromEntries([...Object.values(DOWNLOAD_PAGE_ENV), 'CROSSAMP_DOWNLOAD_SOURCE_URL',
      'CROSSAMP_DEPENDENCY_MATERIALS_URL'].map(name => [name,'https://mega.nz/file/old#never-use']));
    await fs.writeFile(linkedManifest,JSON.stringify(githubFixture));
    await fs.writeFile(pinnedPath,JSON.stringify(pinned));
    const githubBuild = await runBuild(mplArgs,oldSettings);
    assert.equal(githubBuild.code,0,githubBuild.errors);
    const githubOutput = await fs.readFile(path.join(externalOutput, 'release-manifest.json'), 'utf8');
    await verifyGithubRelease(externalOutput, JSON.parse(githubOutput), pinned);
    for (const mutate of [
      input => delete input.applicationLicense,
      input => input.applicationLicense = wrongLicense,
      input => input.artifacts.splice(1,1),
      input => input.artifacts.push({...linux,qualification:'qualified'}),
      input => input.artifacts.push({...linux,filename:'bad.apk',file:'downloads/bad.apk'}),
      input => input.artifacts.push({...linux,filename:'bad.deb',file:'downloads/bad.deb'}),
      input => input.artifacts[0].qualification = 'partial',
      input => input.supplements.pop(),
      input => input.supplements.push(releaseFile({kind:'checksums'},'SHA256SUMS.txt')),
      input => input.supplements[1] = releaseFile({kind:'corresponding-source'}, 'CrossAmp-source-companion.zip'),
      input => input.artifacts[1] = releaseFile({platform:'android-arm64'}, 'CrossAmp-0.1.0-rc.3-android-arm64.apk'),
      input => input.artifacts[0].downloadPage = 'https://mega.nz/file/old#never-use',
      input => input.supplements.push(releaseFile({kind:'third-party-notices'},'unlisted.txt')),
    ]) {
      const bad = structuredClone(githubFixture);
      mutate(bad);
      assert.throws(() => applicationDownloads(bad));
    }
    const mismatchedKits = includeLinux
      ? [undefined, {...linuxKit,sha256:'bad'}, {...linuxKit,bytes:0}, {...linuxKit,filename:pinned.filename}]
      : [linuxKit];
    for (const linux of mismatchedKits) {
      await fs.writeFile(pinnedPath, JSON.stringify({...pinned, linux}));
      const invalidKit = await runBuild(mplArgs, oldSettings);
      assert.notEqual(invalidKit.code, 0);
      assert.match(invalidKit.errors, /Linux dependency-materials/);
    }
    await fs.writeFile(pinnedPath,JSON.stringify({...pinned,filename:'CrossAmp-0.1.0-rc.3-dependency-materials.zip'}));
    const staleKit = await runBuild(mplArgs,oldSettings);
    assert.notEqual(staleKit.code,0);
    assert.match(staleKit.errors,/dependency-materials/);
    assert.equal(await fs.readFile(path.join(externalOutput,'release-manifest.json'),'utf8'),githubOutput);
    await fs.writeFile(pinnedPath,priorMetadata);
    console.log(JSON.stringify({version,githubReleaseFixture:'passed',legacyDownloadSettingsIgnored:true,
      directDownloads:includeLinux ? 8 : 6,applicationCards:includeLinux ? 4 : 3,externalRequests:0,wrongVersionOrMissingSourceRejected:true}));
  }
  // Presentation builds must not even parse the private local release staging.
  await fs.writeFile(manifestFile,'Deliberately invalid private staging fixture');
  const siteWithoutManifest = await runBuild(['--site-only']);
  assert.equal(siteWithoutManifest.code,0,siteWithoutManifest.errors);
  assert.equal(await fs.readFile(manifestFile,'utf8'),'Deliberately invalid private staging fixture');
  const invalidArgs = await runBuild(['--unexpected']);
  assert.notEqual(invalidArgs.code,0);
  assert.match(invalidArgs.errors,/Usage:/);
  await fs.writeFile(manifestFile,JSON.stringify(fixture));
  const originalSupplementHash = fixture.supplements[0].sha256;
  fixture.supplements[0].sha256 = '0'.repeat(64);
  await fs.writeFile(manifestFile,JSON.stringify(fixture));
  const rejected = await runBuild();
  assert.notEqual(rejected.code,0);
  assert.match(rejected.errors,/Artifact hash mismatch/);
  fixture.supplements[0].sha256 = originalSupplementHash;
  await fs.writeFile(manifestFile,JSON.stringify(fixture));
  const replicaRights = path.join(replicaMedia, 'rights.json');
  await fs.writeFile(replicaRights, JSON.stringify({...rights, licenseText:'Mozilla Public License Version 2.0'}));
  const rejectedLicense = await runBuild();
  assert.notEqual(rejectedLicense.code,0);
  assert.match(rejectedLicense.errors,/Artwork license mismatch/);
  const staleRights = structuredClone(rights);
  staleRights.showcase['night-shift.wsz'].license = 'MIT';
  await fs.writeFile(replicaRights, JSON.stringify(staleRights));
  const rejectedGrant = await runBuild(['--site-only']);
  assert.notEqual(rejectedGrant.code,0);
  assert.match(rejectedGrant.errors,/Showcase provenance\/hash mismatch/);
  await fs.copyFile(path.join(root, 'media', 'rights.json'), replicaRights);
  await fs.appendFile(path.join(replicaMedia, 'crossamp.mp4'), 'tampered-movie-fixture');
  const rejectedMovie = await runBuild(['--site-only']);
  assert.notEqual(rejectedMovie.code, 0);
  assert.match(rejectedMovie.errors, /Showcase provenance\/hash mismatch/);
  await fs.copyFile(path.join(root, 'media', 'crossamp.mp4'), path.join(replicaMedia, 'crossamp.mp4'));
  await fs.appendFile(path.join(replicaMedia, 'stereo-aurora.png'), 'tampered-image-fixture');
  const rejectedImage = await runBuild();
  assert.notEqual(rejectedImage.code,0);
  assert.match(rejectedImage.errors,/Runtime image provenance\/hash mismatch/);
  const rejectedSiteImage = await runBuild(['--site-only']);
  assert.notEqual(rejectedSiteImage.code,0);
  assert.match(rejectedSiteImage.errors,/Runtime image provenance\/hash mismatch/);
  console.log(JSON.stringify({siteOnlyBuild:'passed',downloadsAndManifestExcluded:true,privateStagingNotReadOrChanged:true,localReleaseOutputPreserved:true,archivedBrandContentExcludedInBothModes:true,finalLogoDownloadsUnchanged:true,invalidBuildArgumentsRejected:true,tamperedSiteImageRejected:true},null,2));
  console.log(JSON.stringify({isolatedPackageFixture:'passed',advertisedPrimaryAndSupplementFiles:2,unlistedSampleFilesExcluded:true,privateReceiptFieldsStripped:true,tamperedSupplementHashRejected:true,runtimeImageRightsAndDimensions:'passed',unlistedImagesExcluded:true,tamperedRuntimeImageRejected:true},null,2));
} finally {
  if (path.dirname(temporary) !== root || !path.basename(temporary).startsWith('.verify-')) throw new Error('Unsafe verification cleanup path');
  await fs.rm(temporary,{recursive:true,force:true});
}
