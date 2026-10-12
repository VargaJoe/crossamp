import { validateManifest } from './release-contract.mjs';

const english = {
  skip:'Skip to content', preparation:'Local preparation · Release qualification in progress · Not published',
  menu:'Menu', navigation:'Main navigation', language:'Language', homeLink:'CrossAmp home', navDownloads:'Downloads', navCompatibility:'Compatibility', navImport:'Import', navInstall:'Install',
  heroEyebrow:'Classic player feel, new platforms.', heroLine1:'Classic.', heroLine2:'Back.', heroLine3:'With you.',
  heroIntro:'The old Winamp feel on today’s devices. Your own music, original .wsz skins and .milk visualizations — an independent hobby project for Windows and Android.',
  heroAction:'Release & downloads', heroSecondary:'What to expect', heroNote:'The first release will be free · Currently a local release candidate.',
  artLocal:'YOUR MUSIC', artSkins:'CLASSIC SKINS', artVisuals:'VISUALIZATIONS', introDivider:'Start with what you already love.',
  featuresEyebrow:'The player', featuresTitle:'Familiar roots. Room to explore.',
  featureLocalTitle:'Your own music library', featureLocalCopy:'MP3, FLAC, WAV and OGG Vorbis. A playlist, ten-band EQ and selectable transitions between tracks.', featureLocalTag:'LOCAL FILES',
  featureSkinTitle:'Classic skins, personal character', featureSkinCopy:'Import original .wsz skins. Separate windows are part of the Windows interface; support is limited to verified samples.',
  featureVisualTitle:'Music takes shape', featureVisualCopy:'projectM visualizations with .milk presets and separate textures. Compatibility depends on the preset, device and graphics environment.',
  runtimeEyebrow:'From the player', runtimeTitle:'Music visualizations, rendered for real.', runtimeIntro:'An original CrossAmp MIT-licensed preset and texture, rendered on Windows. The image is shown without alteration.',
  runtimeImageAlt:'Purple and green lattice from the original CrossAmp texture lattice preset rendered on Windows. Open full-size image.',
  runtimeCaption:'Fresh Windows native integration capture during playback of normally decoded audio. Original CrossAmp preset and crossamp_grid.png texture. One frame; no compatibility guarantee for every preset or device.', runtimeRights:'Image source & MIT license ↗',
  downloadsEyebrow:'Release preparation', downloadsTitle:'Choose your platform.',
  downloadsIntro:'Candidate files become downloadable only with a verified package, size and SHA-256 checksum. An available file does not imply universal device compatibility.',
  manifestLoading:'Checking the release manifest…', artifactPending:'Awaiting verification', downloadUnavailable:'Download not available yet',
  windowsDetail:'64-bit Windows · ZIP package', windowsCopy:'Classic windowed interface and qualified remote audio paths. Extract the complete package; the EXE alone is not sufficient.',
  androidDetail:'ARM64 · Android 10+ / API 29 · APK', androidCopy:'OpenGL ES 3 required. Limited physical test scope: moto g72, Android 13 / API 33. Remote audio sources are unsupported on this platform.',
  checksum:'SHA-256 checksum', releaseFootnote:'Version 0.1.0-rc.1 is a release candidate. The first release will be free. Final qualification, name-rights checks for CrossAmp and a support contact remain open.',
  supplementsTitle:'Additional release files', supplementsIntro:'Separately verified files for the local candidate. Availability does not mean complete release qualification of the installer, corresponding source or license compliance.',
  installerTitle:'Windows installer', installerCopy:'Installs for your Windows user account, with a Start menu entry. The current package is unsigned; clean-machine and operating-system warning checks remain open.',
  installerAlternative:'Looking for setup? Windows installer ↓',
  sourceTitle:'Corresponding source', sourceCopy:'Source and rebuild materials prepared for bundled components. Completeness and relinking checks are separate release gates.',
  noticesTitle:'Third-party notices', noticesCopy:'License texts and attribution notices for the package. This file does not replace the required source or rebuild materials.',
  compatibilityEyebrow:'Know what to expect', compatibilityTitle:'Verified boundaries.',
  compatibilityIntro:'These are support boundaries. Release qualification is a separate process; this table does not replace test evidence for a particular file.', compatibilityCaption:'Platforms and support boundaries',
  tableFeature:'Area', tableLocal:'Local audio', tableRemote:'Remote audio', tableRemoteWindows:'Qualified HTTP/HTTPS, ICY and HLS paths', unsupported:'Unsupported',
  tableSkin:'Classic skins', tableSkinWindows:'.wsz · verified samples; separate windows', tableSkinAndroid:'.wsz · limited verified subset', tablePreset:'Visualizations',
  tablePresetWindows:'.milk + textures · varies by preset', tablePresetAndroid:'OpenGL ES 3 · varies by device and preset', tableEvidence:'Physical test scope',
  tableEvidenceWindows:'Windows test environment; no universal hardware guarantee', tableEvidenceAndroid:'Historical subset: moto g72 / Android 13 (API 33)', tableModernSkins:'Modern .wal skins',
  otherPlatforms:'Linux, iOS and macOS are future-only directions, without download files or qualified support here. No universal skin, preset or device compatibility is claimed.',
  importEyebrow:'Make it personal', importTitle:'Bring your own world.', importSkinTitle:'Skins',
  importSkinCopy:'Choose a classic .wsz file and import it in the player. Preserve the original archive. The .wal format cannot be used.', skinDocs:'Webamp skin documentation ↗',
  importPresetTitle:'Presets & textures', importPresetCopy:'Import .milk files, or choose folder import. Put the required PNG/JPEG textures in the preset folder, for example in its textures subfolder, then import that folder together. On Android, the .milk file picker does not copy accompanying textures. Keep the original files and licenses.',
  communityNotice:'These are external community sources. A link is neither a license grant nor a compatibility guarantee. This site does not mirror or repackage these collections.',
  installEyebrow:'From download to your first track', installTitle:'Start here.',
  installIntro:'Choose the package that fits your device and compare its checksum. These steps apply to the current, partly qualified release candidate.',
  installWindowsLabel:'Windows x64', installWindowsTitle:'Installer or portable?',
  installSetupName:'Installer · .exe', installSetupCopy:'Installs for your own Windows user account and adds a Start menu entry. Choose this for a regular installation.',
  installPortableName:'Portable · .zip', installPortableCopy:'Extract the entire folder, then run cross_amp.exe. Keep the DLLs and data folder beside it. The portable package also saves local settings.',
  installWindowsStep1:'Download the selected file and compare its SHA-256 checksum.',
  installWindowsStep2:'Install or extract it, then start CrossAmp.',
  installWindowsStep3:'Choose your own music from Open audio files. Your chosen add mode determines whether the queue is preserved and whether playback starts.',
  installWindowsNote:'The Windows package is currently unsigned. Clean-machine validation remains open; pay attention to operating-system warnings.',
  installAndroidLabel:'Android ARM64', installAndroidTitle:'An APK. Then your music.',
  installAndroidStep1:'Check Android 10 or newer, ARM64 and OpenGL ES 3. Device acceptance of the final candidate remains open.',
  installAndroidStep2:'Download the APK and compare its SHA-256 checksum. Open the file; your system may request permission for the installation source you use.',
  installAndroidStep3:'Use CrossAmp’s Open audio files menu and select your own music in the system file picker. The app makes local copies of the selected files.',
  installAndroidStep4:'You choose the add mode. Preserve-mode import does not start playback automatically; use Play to start the music.',
  installAndroidNote:'This uses direct APK installation. The earlier development test app is separate: its queue and file permissions do not migrate automatically.',
  updateEyebrow:'Already listening?', updateTitle:'Keep your data when updating.',
  updateWindows:'Windows: close the player. Use the installer for the same user account. For portable, extract the new package into a new folder and keep your settings folder. Cross-version updates are not yet fully verified.',
  updateAndroid:'Android: install an APK with the same application ID and signing key, and a higher version code over the existing app. Keep the app installed and preserve its data. The earlier v1→v2 trial retained the queue and checked settings; acceptance of the current APK is a separate, open trial.',
  installHelp:'Questions and known limitations ↓',
  helpEyebrow:'Before you start', helpTitle:'A few useful details.', faqWindowsQuestion:'How do I start on Windows?',
  faqWindowsAnswer:'The installer installs for your Windows user account with a Start menu entry. Extract the entire portable ZIP and run cross_amp.exe from that folder. Both need the supplied DLLs and data files. The portable version also saves settings on your computer.',
  faqAndroidQuestion:'How do I install on Android?', faqAndroidAnswer:'When a verified APK is available, check the ARM64, Android 10+ and OpenGL ES 3 requirements. Your system may require permission for manual APK installation. This preparation is not a Play Store release; broad device testing remains incomplete.',
  faqIssuesQuestion:'What are the known limitations?', faqIssuesAnswer:'Remote audio is unsupported on Android. Verified skins and visualizations cover a finite set; missing textures, graphics limits or another device can cause rendering problems. .wal skins and account-based streaming services are unsupported. Full release qualification is still in progress.',
  faqChecksumQuestion:'What does SHA-256 tell me?', faqChecksumAnswer:"Compare the downloaded file with the release manifest checksum. In Windows PowerShell: Get-FileHash -Algorithm SHA256 -LiteralPath 'CrossAmp-file.zip'. A match verifies file identity, not publisher authenticity or complete release qualification.",
  faqSupportQuestion:'Where can I get help?', faqSupportAnswer:'A public support channel has not been chosen. CrossAmp is the approved product and publisher brand; name-rights checks remain open. This local site does not accept bug reports or collect contact details. Useful information for a future report: version, system, device, steps and time of failure. Do not share private files or passwords.',
  changesEyebrow:'Changelog · 0.1.0-rc.1', changesTitle:'In the current candidate.',
  changesIdentity:'Signal gate identity: one mark across the website, Windows and Android icons, and the Android startup screen.',
  changesOffline:'The app’s About page, privacy information and bundled license texts are available offline.',
  changesAndroid:'Android build 3 uses system Back on the About and legal pages. Earlier device tests belong to builds 1 and 2.',
  changesLimits:'This is a partly qualified local release candidate. Device testing of the final Android package, clean-machine Windows checks and complete license and source-package verification remain open. There is no published release yet.',
  changesHelp:'Known limits and help ↑',
  closingEyebrow:'Independent hobby project', closingTitle:'Music. Character. Your own space.', closingCopy:'CrossAmp is an independent hobby project with a free first release and an approved identity. Publication, the support model and final rights checks remain in preparation.',
  brandLink:'Brand & original concepts ↗', privacyLink:'Privacy', legalLink:'Licenses & legal information', conceptsLink:'Brand', footerNote:'MIT · VargaJoe · Independent of the Winamp, MilkDrop and projectM projects.', backHome:'Back to the player ↗',
  privacyEyebrow:'Clear boundaries', privacyTitle:'Privacy, without the small print.',
  privacyLead:'This is a local, static website preparation. Hosting and public support are not configured. The statements below describe this website and the relevant music-player data flows separately.',
  privacySiteTitle:'This website', privacySiteCopy:'This source contains no cookies, analytics, advertising, accounts, payment systems, donations, contact forms, external fonts or embedded third-party media. Language selection lives in the current page URL and memory, without browser storage.',
  privacyRequestsTitle:'Requests and external links', privacyRequestsCopy:'Opening the site requests its HTML, styles, scripts, local SVGs and release manifest. Download checks request file headers from the same origin; choosing a download requests that package. External community links open only when you select them. Those providers have their own privacy rules.',
  privacyHostingTitle:'Before public hosting', privacyHostingCopy:'A hosting provider may process connection data such as IP addresses and access logs. No provider or retention policy has been selected. A final publisher notice and the actual hosting data flow must be reviewed before publication.',
  privacyAppTitle:'The music player', privacyAppCopy:'The player reads files you choose and stores local playback preferences and queue state. Remote audio on Windows connects to the address you supply and can contact the provider, including addresses in a playlist. File import, system permissions and platform behavior should be checked for the selected release. This site does not upload your library.',
  privacySupportTitle:'Support and diagnostics', privacySupportCopy:'No public support contact has been chosen, and this site collects no diagnostics. Before sharing a future report or log, review it for local paths, private URLs, credentials and personal information. A complete publisher privacy notice remains a publication prerequisite.',
  legalEyebrow:'Attribution & independence', legalTitle:'Licenses and legal information.', legalLead:'CrossAmp is the approved product and publisher brand for a personal hobby project, with the Signal gate mark. The first release will be free. The name and mark have not passed final rights review.',
  legalCodeTitle:'Project code', legalCodeCopy:'The root project license is MIT, attributed to VargaJoe. The attribution below follows the repository license; it has not been replaced with the working publisher brand. Third-party components retain their own licenses.',
  legalThirdTitle:'Third-party components and imported content', legalThirdCopy:'Flutter, Rust libraries, projectM and other bundled components retain their respective license terms and notices. The selected release package must include its applicable notices. Classic skins, presets and textures can have separate authors, terms and redistribution rules; a community link does not grant permission to distribute them.',
  legalIndependentTitle:'Independent project', legalIndependentCopy:'CrossAmp is independent of, and is not endorsed by, the Winamp, MilkDrop or projectM projects. Those names identify compatibility references or components. No third-party brand marks are used as the CrossAmp identity.',
  legalBrandTitle:'Approved identity and original concepts', legalBrandCopy:'The approved Signal gate SVG and three preserved original concepts are original vector artwork. Web and native icons derive from the same master. No copied Winamp lightning mark or external font files are distributed. Original geometry and owner approval do not establish trademark clearance. CrossAmp has known existing uses; jurisdiction-specific trademark and domain checks remain open.',
  legalPublisherTitle:'Publisher and support', legalPublisherCopy:'CrossAmp is the approved publisher brand, not a claim of incorporation or legal name clearance. Public contact details and the complete publisher notice remain pending. This local preparation has not been published and does not sell anything.',
  conceptsEyebrow:'Approved identity · Original concepts', conceptsTitle:'One identity. Across platforms.', conceptsLead:'CrossAmp is the selected brand, with the approved Signal gate mark. The final master refines the open frame and the same three signal bars for small-size legibility. All three original concepts remain here as an archive.',
  approvedLabel:'OWNER APPROVAL · 11 OCTOBER 2026', approvedTagline:'Classic player feel, new platforms.', approvedScope:'The brand choice is approved. Release qualification is partial; hosting and a public support channel have not been selected.', approvedSvgDownload:'Approved SVG master ↗',
  concept1Label:'ARCHIVED CONCEPT 01', concept1Copy:'Two independent, rounded audio paths meet. The open curves suggest movement and a shared listening space without a lightning motif.',
  concept2Label:'ARCHIVED CONCEPT 02', concept2Copy:'Two circular tracks share a centre. Calm, connected and suited to music; deliberately separate from the angular classic-player visual language.',
  concept3Label:'SELECTED CONCEPT 03', concept3Copy:'An open frame holds three signal bars. A compact, technical direction that stays simple in monochrome and small interface contexts.',
  dark:'Dark', light:'Light', mono:'Mono', svgDownload:'Original concept SVG ↗', conceptsNote:'The original 48/32/24/16-pixel concept examples are preserved for comparison. The refined approved Signal gate master now supplies web, Windows and Android icons, the adaptive and monochrome icon, and Android startup artwork. Complete platform release qualification remains a separate task.',
  namesEyebrow:'Naming decision · CrossAmp approved', namesTitle:'CrossAmp, with classic roots.', namesIntro:'The owner selected CrossAmp and the tagline emphasizing a classic player experience. The earlier three alternatives remain as an archive and are not part of the active identity.',
  nameRecallAmp:'A familiar player brought back: recall the classic controls, skins and atmosphere on today’s platforms. Hungarian pronunciation: ri-kól-emp.',
  nameCarryAmp:'Carry the classic listening experience from desktop to phone. The name puts continuity across platforms first. Hungarian pronunciation: ke-ri-emp.',
  nameYesterAmp:'A direct nod to yesterday’s music-player era, with room for a present-day app. The most nostalgic direction. Hungarian pronunciation: jesz-ter-emp.',
  nameCrossAmp:'Classic player feel, new platforms.', nameCrossStatus:'Approved product & publisher brand',
  nameStatus:'Archived alternative · Not selected', namesNote:'Preliminary exact-name web searches were performed on 11 October 2026. No directly relevant audio-software use was observed in the returned results for RecallAmp, CarryAmp or YesterAmp. CrossAmp has known existing uses. Neither finding is trademark clearance: domain, store, similarity and trademark checks remain open.',
  rightsLink:'View the brand rights registry ↗'
};

const defaultText = new Map([...document.querySelectorAll('[data-i18n]')].map(el => [el.dataset.i18n, el.textContent]));
const defaultAria = new Map([...document.querySelectorAll('[data-i18n-aria]')].map(el => [el.dataset.i18nAria, el.getAttribute('aria-label')]));
const defaultAlt = new Map([...document.querySelectorAll('[data-i18n-alt]')].map(el => [el.dataset.i18nAlt, el.getAttribute('alt')]));
let language = new URLSearchParams(location.search).get('lang') === 'en' ? 'en' : 'hu';
let releaseState = { state: 'loading', manifest: null, artifacts: new Map(), supplements: new Map() };

const dynamic = {
  hu: { missing:'Részleges előkészítés: nincs elérhető kiadási jegyzék. A letöltések le vannak tiltva.', invalid:'Részleges előkészítés: a kiadási jegyzék vagy a fájl ellenőrzése sikertelen. Az érintett letöltések le vannak tiltva.',
    pending:'Minősítésre vár', partial:'Részben minősített', qualified:'Minősített tesztkör', available:'Ellenőrzött fájl', unavailable:'Letöltés még nem elérhető', download:'Letöltés',
    release:(version, qualification, count) => `${version} · ${qualification} · ${count} ellenőrzött letöltési fájl. Kiadásjelölt; helyi előkészítés.`,
    evidence:(qualification, text) => `${qualification}: ${text}`, localSupplement:'Helyi kiadásjelölt; a nyilvános kiadás minősítése még hiányos.' },
  en: { missing:'Partial preparation: no release manifest is available. Downloads are disabled.', invalid:'Partial preparation: release-manifest or file verification failed. Affected downloads are disabled.',
    pending:'Qualification pending', partial:'Partly qualified', qualified:'Qualified test scope', available:'Verified file', unavailable:'Download not available yet', download:'Download',
    release:(version, qualification, count) => `${version} · ${qualification} · ${count} verified download file(s). Release candidate; local preparation.`,
    evidence:(qualification, text) => `${qualification}: ${text}`, localSupplement:'Local candidate preparation; public-release qualification remains incomplete.' }
};

function renderRelease() {
  const status = document.querySelector('#release-status-text');
  if (!status) return;
  const copy = dynamic[language];
  if (releaseState.state === 'loading') status.textContent = language === 'hu' ? 'A kiadási jegyzék ellenőrzése…' : english.manifestLoading;
  else if (releaseState.state === 'missing') status.textContent = copy.missing;
  else if (releaseState.state === 'invalid') status.textContent = copy.invalid;
  else status.textContent = copy.release(releaseState.manifest.version, copy[releaseState.manifest.qualification], releaseState.artifacts.size + releaseState.supplements.size) + (releaseState.fileError ? ` ${copy.invalid}` : '');
  for (const card of document.querySelectorAll('[data-platform], [data-supplement]')) {
    const artifact = card.dataset.platform ? releaseState.artifacts.get(card.dataset.platform) : releaseState.supplements.get(card.dataset.supplement);
    const link = card.querySelector('[data-download]');
    const state = card.querySelector('[data-artifact-state]');
    state.textContent = artifact ? copy.available : copy.pending;
    state.classList.toggle('available', Boolean(artifact));
    const extension = artifact?.filename.toLowerCase().endsWith('.tar.gz') ? 'TAR.GZ' : artifact?.filename.split('.').at(-1).toUpperCase();
    card.querySelector('[data-download-label]').textContent = artifact ? `${copy.download} · ${extension}` : copy.unavailable;
    card.querySelector('[data-artifact-info]').hidden = !artifact;
    if (!artifact) {
      link.removeAttribute('href'); link.removeAttribute('download'); link.setAttribute('aria-disabled', 'true'); link.setAttribute('tabindex', '-1');
      continue;
    }
    link.href = artifact.file; link.download = artifact.filename; link.removeAttribute('aria-disabled'); link.removeAttribute('tabindex');
    const size = new Intl.NumberFormat(language === 'hu' ? 'hu-HU' : 'en-GB', {maximumFractionDigits:1}).format(artifact.bytes / 1024 / 1024);
    card.querySelector('[data-artifact-meta]').textContent = `${releaseState.manifest.version} · ${size} MiB · ${artifact.filename}`;
    card.querySelector('[data-artifact-hash]').textContent = artifact.sha256;
    card.querySelector('[data-artifact-evidence]').textContent = (card.dataset.supplement ? `${copy.localSupplement} ` : '') + copy.evidence(copy[artifact.qualification], artifact.evidence.summary[language]);
  }
}

function setLanguage(next, updateUrl = true) {
  language = next;
  document.documentElement.lang = next;
  for (const el of document.querySelectorAll('[data-i18n]')) {
    const key = el.dataset.i18n;
    el.textContent = next === 'en' ? (english[key] ?? defaultText.get(key)) : defaultText.get(key);
  }
  for (const el of document.querySelectorAll('[data-i18n-aria]')) {
    const key = el.dataset.i18nAria;
    el.setAttribute('aria-label', next === 'en' ? (english[key] ?? defaultAria.get(key)) : defaultAria.get(key));
  }
  for (const el of document.querySelectorAll('[data-i18n-alt]')) {
    const key = el.dataset.i18nAlt;
    el.setAttribute('alt', next === 'en' ? (english[key] ?? defaultAlt.get(key)) : defaultAlt.get(key));
  }
  for (const button of document.querySelectorAll('[data-language]')) button.setAttribute('aria-pressed', String(button.dataset.language === next));
  for (const link of document.querySelectorAll('[data-preserve-language]')) {
    const url = new URL(link.getAttribute('href'), location.href);
    if (next === 'en') url.searchParams.set('lang', 'en'); else url.searchParams.delete('lang');
    link.href = `${url.pathname}${url.search}${url.hash}`;
  }
  const titles = { home: ['CrossAmp — Klasszikus lejátszóélmény, új platformokon.', 'CrossAmp — Classic player feel, new platforms.'], privacy:['CrossAmp — Adatkezelés', 'CrossAmp — Privacy'], legal:['CrossAmp — Licencek és jogi tudnivalók', 'CrossAmp — Licenses & legal information'], concepts:['CrossAmp — Jóváhagyott arculat', 'CrossAmp — Approved identity'] };
  document.title = titles[document.body.dataset.page]?.[next === 'en' ? 1 : 0] ?? 'CrossAmp';
  if (updateUrl) {
    const url = new URL(location.href);
    if (next === 'en') url.searchParams.set('lang', 'en'); else url.searchParams.delete('lang');
    history.replaceState(null, '', url);
  }
  renderRelease();
}

for (const button of document.querySelectorAll('[data-language]')) button.addEventListener('click', () => setLanguage(button.dataset.language));
const menu = document.querySelector('.menu-toggle');
const nav = document.querySelector('#main-nav');
function closeMenu() { if (!menu || !nav) return; menu.setAttribute('aria-expanded', 'false'); nav.dataset.open = 'false'; }
menu?.addEventListener('click', () => { const open = menu.getAttribute('aria-expanded') !== 'true'; menu.setAttribute('aria-expanded', String(open)); nav.dataset.open = String(open); });
nav?.addEventListener('click', event => { if (event.target.closest('a')) closeMenu(); });
document.addEventListener('keydown', event => { if (event.key === 'Escape' && menu?.getAttribute('aria-expanded') === 'true') { closeMenu(); menu.focus(); } });
setLanguage(language, false);

async function loadRelease() {
  if (!document.querySelector('#downloads')) return;
  try {
    const response = await fetch('release-manifest.json', {cache:'no-store', signal:AbortSignal.timeout(10000)});
    if (response.status === 404) { releaseState.state = 'missing'; renderRelease(); return; }
    if (!response.ok) throw new Error('Manifest request failed');
    const manifest = validateManifest(await response.json());
    const artifacts = new Map();
    const supplements = new Map();
    let fileError = false;
    await Promise.all([...manifest.artifacts, ...manifest.supplements].filter(item => item.status === 'available').map(async artifact => {
      try {
        const file = await fetch(artifact.file, {method:'HEAD', cache:'no-store', signal:AbortSignal.timeout(10000)});
        if (!file.ok || Number(file.headers.get('Content-Length')) !== artifact.bytes || /text\/html/i.test(file.headers.get('Content-Type') ?? '')) throw new Error('Artifact header mismatch');
        if (artifact.platform) artifacts.set(artifact.platform, artifact); else supplements.set(artifact.kind, artifact);
      } catch { fileError = true; }
    }));
    releaseState = {state:'loaded', manifest, artifacts, supplements, fileError};
  } catch { releaseState = {state:'invalid', manifest:null, artifacts:new Map(), supplements:new Map()}; }
  renderRelease();
}
loadRelease();
