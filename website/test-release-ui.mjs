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
const entries = [...manifest.artifacts,...manifest.supplements];
const identities = entries.map(entry=>entry.platform ? {platform:entry.platform} : {kind:entry.kind});
const cards = identities.map(identity => {
  const children = Object.fromEntries(parts.map(name => [`[data-${name}]`,new Element()]));
  return {dataset:identity.platform ? {platform:identity.platform} : {supplement:identity.kind},
    querySelector: selector => children[selector], children};
});
const status = new Element(), calls = [];
let missing = false;
const document = {title:'',body:{dataset:{page:'home'}},documentElement:{lang:''},addEventListener() {},
  querySelector: selector => selector === '#release-status-text' ? status : selector === '#downloads' ? {} : null,
  querySelectorAll: selector => selector === '[data-platform], [data-supplement]' ? cards : []};
const {validateManifest} = await import('./release-contract.mjs');
const context = vm.createContext({document,URL,URLSearchParams,Intl,AbortSignal,validateManifest,
  location:{href:'https://example.org/'}, history:{replaceState() {}},
  fetch:async (url,options) => {
    calls.push({url,method:options?.method ?? 'GET'});
    if (url === 'release-manifest.json') return {status:missing ? 404 : 200,ok:!missing,json:async()=>manifest};
    return {ok:false,headers:{get:()=>null}};
  }});
// site.js is a module in production; its sole import is supplied above in this VM.
await vm.runInContext(script.replace(/^import .*?;\r?\n/, ''),context);
assert.deepEqual(calls,[{url:'release-manifest.json',method:'GET'}]);
for (const [n,card] of cards.entries()) {
  const link = card.children['[data-download]'];
  assert.equal(link.href,entries[n].downloadPage);
  assert.equal(link.download,undefined);
  assert.equal(link.target,'_blank'); assert.equal(link.rel,'noopener noreferrer');
  assert.match(card.children['[data-download-label]'].textContent,/Download page/);
  assert.equal(card.children['[data-artifact-hash]'].textContent,entries[n].sha256);
}
if (!args.length) {
  assert.match(cards[1].children['[data-artifact-meta]'].textContent, /2 KiB/);
  assert.match(cards[2].children['[data-artifact-meta]'].textContent, /1 MiB/);
}
assert.equal(document.documentElement.lang,'en');
vm.runInContext("setLanguage('hu',false)",context);
assert.ok(cards.every(card=>card.children['[data-download-label]'].textContent.startsWith('Letöltési oldal')));
vm.runInContext("setLanguage('en',false)",context);
if (!args.length) assert.match(cards[2].children['[data-artifact-meta]'].textContent, /1 MiB/);
assert.ok(cards.every(card=>card.children['[data-download-label]'].textContent.startsWith('Download page')));
// A broken local file disables that button while external pages remain usable.
delete entries[0].downloadPage;
calls.length = 0;
await vm.runInContext('loadRelease()',context);
assert.deepEqual(calls,[{url:'release-manifest.json',method:'GET'},{url:entries[0].file,method:'HEAD'}]);
assert.equal(cards[0].children['[data-download]'].href,undefined);
assert.ok(cards.slice(1).every(card=>card.children['[data-download]'].target === '_blank'));
missing = true;
await vm.runInContext('loadRelease()',context);
for (const card of cards) {
  const link = card.children['[data-download]'];
  for (const name of ['href','download','target','rel']) assert.equal(link.attributes.has(name),false);
  assert.equal(link.attributes.get('aria-disabled'),'true');
}
console.log(JSON.stringify({uiLogicVm:'passed',externalButtons:cards.length,externalBackgroundRequests:0,
  filenamesAndHashesRetained:true,huEnLabels:true,brokenLocalFileDisabled:true,staleLinksCleared:true,
  actualBrowserQa:'not performed by this VM test'}));
