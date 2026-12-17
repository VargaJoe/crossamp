import { validateManifest } from './release-contract.mjs';

const language = document.documentElement.lang === 'hu' ? 'hu' : 'en';
let releaseState = { state: 'loading', manifest: null, artifacts: new Map(), supplements: new Map() };

const dynamic = {
  hu: { missing:'Részleges előkészítés: nincs elérhető kiadási jegyzék. A letöltések le vannak tiltva.', invalid:'Részleges előkészítés: a kiadási jegyzék vagy a fájl ellenőrzése sikertelen. Az érintett letöltések le vannak tiltva.',
    pending:'Minősítésre vár', partial:'Részben minősített', qualified:'Minősített tesztkör', available:'Ellenőrzött fájl', unavailable:'Letöltés még nem elérhető', download:'Letöltés',
    external:'Külső letöltési oldal', externalDownload:'Letöltési oldal', externalInfo:'A külső oldalon indítható a letöltés. Ellenőrizd a fájl nevét és az SHA-256 összeget.',
    direct:'Letöltés a GitHubról',
    release:(version, qualification, count) => `${version} · ${qualification} · ${count} alkalmazáscsomag. Nyilvános béta.`,
    evidence:(qualification, text) => `${qualification}: ${text}`, localSupplement:'Kiegészítő fájl a kiadásjelölthöz.' },
  en: { missing:'Partial preparation: no release manifest is available. Downloads are disabled.', invalid:'Partial preparation: release-manifest or file verification failed. Affected downloads are disabled.',
    pending:'Qualification pending', partial:'Partly qualified', qualified:'Qualified test scope', available:'Verified file', unavailable:'Download not available yet', download:'Download',
    external:'External download page', externalDownload:'Download page', externalInfo:'Start the download on the external page. Check the filename and SHA-256 checksum.',
    direct:'Download from GitHub',
    release:(version, qualification, count) => `${version} · ${qualification} · ${count} application package${count === 1 ? '' : 's'}. Public beta.`,
    evidence:(qualification, text) => `${qualification}: ${text}`, localSupplement:'Supplementary release-candidate file.' }
};

function renderRelease() {
  const status = document.querySelector('#release-status-text');
  if (!status) return;
  const copy = dynamic[language];
  if (releaseState.state === 'loading') status.textContent = language === 'hu' ? 'A kiadási jegyzék ellenőrzése…' : 'Checking the release manifest…';
  else if (releaseState.state === 'missing') status.textContent = copy.missing;
  else if (releaseState.state === 'invalid') status.textContent = copy.invalid;
  else {
    const packages = releaseState.artifacts.size + Number(releaseState.supplements.has('windows-installer'));
    status.textContent = copy.release(releaseState.manifest.version, copy[releaseState.manifest.qualification], packages) + (releaseState.fileError ? ` ${copy.invalid}` : '');
  }
  for (const card of document.querySelectorAll('article[data-platform], article[data-supplement]')) {
    const artifact = card.dataset.platform ? releaseState.artifacts.get(card.dataset.platform) : releaseState.supplements.get(card.dataset.supplement);
    const link = card.querySelector('[data-download]');
    const state = card.querySelector('[data-artifact-state]');
    const direct = artifact?.downloadPage?.startsWith('https://github.com/VargaJoe/crossamp/releases/download/');
    const landingPage = artifact?.downloadPage && !direct;
    state.textContent = artifact ? (landingPage ? copy.external : copy.available) : copy.pending;
    state.classList.toggle('available', Boolean(artifact));
    const extension = artifact?.filename.toLowerCase().endsWith('.tar.gz') ? 'TAR.GZ' : artifact?.filename.split('.').at(-1).toUpperCase();
    const label = direct ? copy.direct : landingPage ? copy.externalDownload : copy.download;
    card.querySelector('[data-download-label]').textContent = artifact ? `${label} · ${extension}` : copy.unavailable;
    card.querySelector('[data-artifact-info]').hidden = !artifact;
    if (!artifact) {
      link.removeAttribute('href'); link.removeAttribute('download'); link.removeAttribute('target'); link.removeAttribute('rel'); link.removeAttribute('data-platform'); link.removeAttribute('data-version'); link.setAttribute('aria-disabled', 'true'); link.setAttribute('tabindex', '-1');
      continue;
    }
    link.href = artifact.downloadPage ?? "/" + artifact.file;
    if (artifact.downloadPage) {
      link.removeAttribute('download'); link.target = '_blank'; link.rel = 'noopener noreferrer';
    } else {
      link.download = artifact.filename; link.removeAttribute('target'); link.removeAttribute('rel');
    }
    link.removeAttribute('aria-disabled'); link.removeAttribute('tabindex');
    link.setAttribute('data-platform', artifact.platform ?? artifact.kind);
    link.setAttribute('data-version', releaseState.manifest.version);
    const unit = artifact.bytes < 1024 ? 'B' : artifact.bytes < 1024 * 1024 ? 'KiB' : 'MiB';
    const divisor = unit === 'B' ? 1 : unit === 'KiB' ? 1024 : 1024 * 1024;
    const size = new Intl.NumberFormat(language === 'hu' ? 'hu-HU' : 'en-GB', {maximumFractionDigits:1}).format(artifact.bytes / divisor);
    card.querySelector('[data-artifact-meta]').textContent = `${releaseState.manifest.version} · ${size} ${unit} · ${artifact.filename}`;
    card.querySelector('[data-artifact-hash]').textContent = artifact.sha256;
    card.querySelector('[data-artifact-evidence]').textContent = (landingPage ? `${copy.externalInfo} ` : '') + (card.dataset.supplement ? `${copy.localSupplement} ` : '') + copy.evidence(copy[artifact.qualification], artifact.evidence.summary[language]);
  }
}

// Native links select static pages even when JavaScript is disabled.
// When it runs, retain the current section and unrelated query parameters.
for (const link of document.querySelectorAll('[data-language]')) {
  const url = new URL(link.getAttribute('href'), location.href);
  const query = new URLSearchParams(location.search);
  query.delete('lang');
  // Discard obsolete consent markers; each parent domain keeps its own choice.
  query.delete('vj_consent');
  // Let Google generate a fresh linker value for each navigation.
  query.delete('_gl');
  url.search = query.toString(); url.hash = location.hash;
  link.href = url.href;
}
document.body.dataset.enhancedNavigation = 'true';
const menu = document.querySelector('.menu-toggle');
const nav = document.querySelector('#main-nav');
function closeMenu() { if (!menu || !nav) return; menu.setAttribute('aria-expanded', 'false'); nav.dataset.open = 'false'; }
menu?.addEventListener('click', () => { const open = menu.getAttribute('aria-expanded') !== 'true'; menu.setAttribute('aria-expanded', String(open)); nav.dataset.open = String(open); });
nav?.addEventListener('click', event => { if (event.target.closest('a')) closeMenu(); });
document.addEventListener('keydown', event => { if (event.key === 'Escape' && menu?.getAttribute('aria-expanded') === 'true') { closeMenu(); menu.focus(); } });
renderRelease();

async function loadRelease() {
  if (!document.querySelector('#downloads')) return;
  try {
    const response = await fetch('/release-manifest.json', {cache:'no-store', signal:AbortSignal.timeout(10000)});
    if (response.status === 404) {
      releaseState = {state:'missing',manifest:null,artifacts:new Map(),supplements:new Map()};
      renderRelease(); return;
    }
    if (!response.ok) throw new Error('Manifest request failed');
    const manifest = validateManifest(await response.json());
    const artifacts = new Map();
    const supplements = new Map();
    let fileError = false;
    await Promise.all([...manifest.artifacts, ...manifest.supplements].filter(item => item.status === 'available').map(async artifact => {
      try {
        if (!artifact.downloadPage) {
          const file = await fetch("/" + artifact.file, {method:'HEAD', cache:'no-store', signal:AbortSignal.timeout(10000)});
          if (!file.ok || Number(file.headers.get('Content-Length')) !== artifact.bytes || /text\/html/i.test(file.headers.get('Content-Type') ?? '')) throw new Error('Artifact header mismatch');
        }
        if (artifact.platform) artifacts.set(artifact.platform, artifact); else supplements.set(artifact.kind, artifact);
      } catch { fileError = true; }
    }));
    releaseState = {state:'loaded', manifest, artifacts, supplements, fileError};
  } catch { releaseState = {state:'invalid', manifest:null, artifacts:new Map(), supplements:new Map()}; }
  renderRelease();
}
// The plain link also works without scripting. Keep the movie off the
// network until the visitor chooses to watch it.
const reel = document.querySelector('.reel');
const watch = document.querySelector('.watch');
if (watch && reel?.showModal) {
  const film = reel.querySelector('video');
  watch.addEventListener('click', event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey || event.button) return;
    event.preventDefault();
    reel.showModal();
    if (!film.src) film.src = watch.href;
    film.currentTime = 0;
    film.play().catch(() => { /* Native controls remain available. */ });
  });
  reel.addEventListener('close', () => film.pause());
}

loadRelease();
