// Execute the shipped UI script with a minimal DOM boundary. This is not browser QA.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import vm from 'node:vm';

const args = process.argv.slice(2);
if (args.length && (args.length !== 2 || args[0] !== '--manifest')) throw new Error('Usage: node website/test-release-ui.mjs [--manifest PATH]');
const script = await fs.readFile(new URL('./site.js', import.meta.url), 'utf8');
class Element {
  constructor() {
    this.attributes = new Map(); this.textContent = ''; this.dataset = {};
    this.classList = {toggle() {}};
    for (const name of ['href','download','target','rel']) Object.defineProperty(this, name, {
      get: () => this.attributes.get(name), set: value => this.attributes.set(name,value)});
  }
  setAttribute(name,value) { this.attributes.set(name,value); }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  removeAttribute(name) { this.attributes.delete(name); }
}
const parts = ['download','artifact-state','download-label','artifact-info','artifact-meta','artifact-hash','artifact-evidence'];
const fixtureIdentities = [{platform:'windows-x64'}, {platform:'android-arm64'},
  {kind:'windows-installer'}];
const extensions = ['zip','apk','exe','zip','zip','txt'];
const fixtureEntries = fixtureIdentities.map((identity, n) => ({...identity,status:'available',artifactVerified:true,
  qualification:'qualified',file:`downloads/test-${n}.${extensions[n]}`,filename:`test-${n}.${extensions[n]}`,
  bytes:[100,2048,1048576,56171030,500,545][n],sha256:String(n + 1).repeat(64),downloadPage:`https://example.org/release/${n}#public-file-key`,
  evidence:{testedAt:'2026-10-25T12:00:00Z',summary:{hu:'Helyi teszt',en:'Local test'}}}));
const manifest = args.length ? JSON.parse(await fs.readFile(args[1],'utf8')) :
  {schemaVersion:1,version:'0.1.0-rc.2',channel:'release-candidate',qualification:'qualified',
  generatedAt:'2026-10-25T12:00:00Z',artifacts:fixtureEntries.slice(0,2),supplements:fixtureEntries.slice(2)};
const {validateManifest} = await import('./release-contract.mjs');
for (const language of ['en','hu']) {
  // The browser starts with already localized HTML. Conflicting legacy queries
  // must not override the language selected by that document.
  const activeManifest = structuredClone(manifest);
  // Source and checksums are static links, outside the application cards.
  const entries = [...activeManifest.artifacts,...activeManifest.supplements.filter(entry => entry.kind === 'windows-installer')];
  const cards = entries.map(entry => {
    const children = Object.fromEntries(parts.map(name => [`[data-${name}]`,new Element()]));
    return {dataset:entry.platform ? {platform:entry.platform} : {supplement:entry.kind},
      querySelector: selector => children[selector], children};
  });
  const status = new Element(), calls = [];
  const languageLinks = ['en','hu'].map(target => {
    const link = new Element();
    link.href = `https://crossamp.vargajoe.${target === 'hu' ? 'hu' : 'eu'}/`;
    return link;
  });
  let missing = false, localAvailable = false;
  const document = {title:'Static page title',body:{dataset:{page:'home'}},documentElement:{lang:language},addEventListener() {},
    querySelector: selector => selector === '#release-status-text' ? status : selector === '#downloads' ? {} : null,
    querySelectorAll: selector => selector === 'article[data-platform], article[data-supplement]' ? cards : selector === '[data-language]' ? languageLinks : []};
  const location = new URL(`https://crossamp.vargajoe.${language === 'hu' ? 'hu' : 'eu'}/?lang=${language === 'en' ? 'hu' : 'en'}&source=smoke&vj_consent=granted&_gl=old-linker#downloads`);
  const context = vm.createContext({document,URL,URLSearchParams,Intl,AbortSignal,validateManifest,location,
    fetch:async (url,options) => {
      calls.push({url,method:options?.method ?? 'GET'});
      if (url === '/release-manifest.json') return {status:missing ? 404 : 200,ok:!missing,json:async()=>activeManifest};
      return {ok:localAvailable,headers:{get:name => name === 'Content-Length' ? String(entries[0].bytes) : 'application/octet-stream'}};
    }});
  // site.js is a module in production; its sole import is supplied above in this VM.
  await vm.runInContext(script.replace(/^import .*?;\r?\n/, ''),context);
  assert.deepEqual(languageLinks.map(link => link.href),[
    'https://crossamp.vargajoe.eu/?source=smoke#downloads',
    'https://crossamp.vargajoe.hu/?source=smoke#downloads',
  ],'Language enhancement keeps unrelated query values and the section without copying incoming consent or linker markers');
  assert.deepEqual(calls,[{url:'/release-manifest.json',method:'GET'}]);
  assert.ok(status.textContent.includes(entries.length + (language === 'hu' ? ' alkalmazáscsomag' : ' application package')));
  for (const [n,card] of cards.entries()) {
    const link = card.children['[data-download]'];
    assert.equal(link.href,entries[n].downloadPage);
    assert.equal(link.download,undefined);
    assert.equal(link.target,'_blank'); assert.equal(link.rel,'noopener noreferrer');
    assert.equal(link.getAttribute('data-platform'), entries[n].platform ?? entries[n].kind);
    assert.equal(link.getAttribute('data-version'), manifest.version);
    const direct = entries[n].downloadPage.startsWith('https://github.com/VargaJoe/crossamp/releases/download/');
    const expected = direct ? (language === 'hu' ? 'Letöltés a GitHubról' : 'Download from GitHub')
      : (language === 'hu' ? 'Letöltési oldal' : 'Download page');
    assert.ok(card.children['[data-download-label]'].textContent.startsWith(expected));
    if (entries[n].platform === 'linux-amd64') {
      assert.equal(card.children['[data-download-label]'].textContent, expected + ' · DEB');
      assert.match(card.children['[data-artifact-evidence]'].textContent,
        language === 'hu' ? /Részben minősített/ : /Partly qualified/);
    }
    if (direct) assert.doesNotMatch(card.children['[data-artifact-evidence]'].textContent, /external page|külső oldalon/i);
    assert.equal(card.children['[data-artifact-hash]'].textContent,entries[n].sha256);
    assert.ok(card.children['[data-artifact-evidence]'].textContent.includes(entries[n].evidence.summary[language]));
  }
  if (!args.length) {
    assert.match(cards[1].children['[data-artifact-meta]'].textContent, /2 KiB/);
    assert.match(cards[2].children['[data-artifact-meta]'].textContent, /1 MiB/);
  }
  assert.equal(document.documentElement.lang,language);
  assert.equal(document.title,'Static page title');
  // A broken local file disables that button while external pages remain usable.
  delete entries[0].downloadPage;
  calls.length = 0;
  await vm.runInContext('loadRelease()',context);
  const localPath = `/${entries[0].file}`;
  assert.deepEqual(calls,[{url:'/release-manifest.json',method:'GET'},{url:localPath,method:'HEAD'}]);
  assert.equal(cards[0].children['[data-download]'].href,undefined);
  assert.ok(cards.slice(1).every(card=>card.children['[data-download]'].target === '_blank'));
  localAvailable = true;
  await vm.runInContext('loadRelease()',context);
  const localLink = cards[0].children['[data-download]'];
  assert.equal(localLink.href,localPath);
  assert.equal(localLink.download,entries[0].filename);
  assert.equal(localLink.target,undefined);
  assert.equal(localLink.rel,undefined);
  missing = true;
  await vm.runInContext('loadRelease()',context);
  for (const card of cards) {
    const link = card.children['[data-download]'];
    for (const name of ['href','download','target','rel','data-platform','data-version']) assert.equal(link.attributes.has(name),false);
    assert.equal(link.attributes.get('aria-disabled'),'true');
  }
}
console.log(JSON.stringify({uiLogicVm:'passed',externalButtons:manifest.artifacts.length + manifest.supplements.filter(entry => entry.kind === 'windows-installer').length,externalBackgroundRequests:0,
  filenamesAndHashesRetained:true,freshHuEnDocuments:true,rootManifestAndLocalFilePaths:true,
  brokenLocalFileDisabled:true,verifiedLocalFileEnabled:true,staleLinksCleared:true,
  actualBrowserQa:'not performed by this VM test'}));
