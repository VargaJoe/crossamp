import { validateManifest } from './release-contract.mjs';

const english = {
  skip:'Skip to content', preparation:"First public beta · 0.1.0-rc.2 · Free download",
  menu:'Menu', navigation:'Main navigation', language:'Language', homeLink:'CrossAmp home', navDownloads:'Downloads', navCompatibility:'Compatibility', navImport:'Import', navInstall:'Install',
  heroEyebrow:'Classic player feel, new platforms.', heroLine1:'Classic.', heroLine2:'Back.', heroLine3:'With you.',
  heroIntro:'The old Winamp feel on today’s devices. Your own music, original .wsz skins and .milk visualizations — an independent hobby project for Windows and Android.',
  heroOrigin:'CrossAmp was written from scratch. No original Winamp source code was used.',
  heroAction:'Release & downloads', heroSecondary:'What to expect', heroNote:"Free public beta · Windows x64 and Android ARM64.",
  artLocal:'YOUR MUSIC', artSkins:'CLASSIC SKINS', artVisuals:'VISUALIZATIONS', introDivider:'Start with what you already love.',
  featuresEyebrow:'The player', featuresTitle:'Familiar roots. Room to explore.',
  featureLocalTitle:'Your own music library', featureLocalCopy:'MP3, FLAC, WAV and OGG Vorbis. A playlist, ten-band EQ and selectable transitions between tracks.', featureLocalTag:'LOCAL FILES',
  featureSkinTitle:'Classic skins, personal character', featureSkinCopy:'Import original .wsz skins. Separate windows are part of the Windows interface; support is limited to verified samples.',
  featureVisualTitle:'Music takes shape', featureVisualCopy:'projectM visualizations with .milk presets and separate textures. Compatibility depends on the preset, device and graphics environment.',
  runtimeEyebrow:'From the player', runtimeTitle:'Music visualizations, rendered for real.', runtimeIntro:'An original CrossAmp MIT-licensed preset and texture, rendered on Windows. The image is shown without alteration.',
  runtimeImageAlt:'Purple and green lattice from the original CrossAmp texture lattice preset rendered on Windows. Open full-size image.',
  runtimeCaption:'Fresh Windows native integration capture during playback of normally decoded audio. Original CrossAmp preset and crossamp_grid.png texture. One frame; no compatibility guarantee for every preset or device.', runtimeRights:'Image source & MIT license ↗',
  downloadsEyebrow:"First public beta", downloadsTitle:'Choose your platform.',
  downloadsIntro:"Download the package for your device from the external file page. Check the filename and SHA-256 checksum shown here. Compatibility is limited to the tested environments.",
  manifestLoading:'Checking the release manifest…', artifactPending:'Awaiting verification', downloadUnavailable:'Download not available yet',
  windowsDetail:'64-bit Windows · ZIP package', windowsCopy:'Classic windowed interface and qualified remote audio paths. Extract the complete package; the EXE alone is not sufficient.',
  androidDetail:'ARM64 · Android 10+ / API 29 · APK', androidCopy:'OpenGL ES 3 required. Limited physical test scope: moto g72, Android 13 / API 33. Remote audio sources are unsupported on this platform.',
  checksum:'SHA-256 checksum', releaseFootnote:"0.1.0-rc.2 is the first free public beta. Clean-machine Windows testing and broader Android device coverage remain open.",
  supplementsTitle:'Windows installer', supplementsIntro:'You can choose an installer instead of the portable package. Required third-party legal materials are linked from the legal page.',
  installerTitle:'Windows installer', installerCopy:'Installs for your Windows user account, with a Start menu entry. The current package is unsigned; clean-machine and operating-system warning checks remain open.',
  installerAlternative:'Looking for setup? Windows installer ↓',
  sourceTitle:'Corresponding source', sourceCopy:"Matching source and rebuild/relinking materials for the bundled native components, including the no-PVR projectM build.",
  noticesTitle:'Third-party notices', noticesCopy:'License texts and attribution notices for the package. This file does not replace the required source or rebuild materials.',
  checksumsTitle:'SHA-256 checksums', checksumsCopy:'Expected checksums for all five release files. Compare them with your downloads.',
  compatibilityEyebrow:'Know what to expect', compatibilityTitle:'Verified boundaries.',
  compatibilityIntro:'These are support boundaries. Release qualification is a separate process; this table does not replace test evidence for a particular file.', compatibilityCaption:'Platforms and support boundaries',
  tableFeature:'Area', tableLocal:'Local audio', tableRemote:'Remote audio', tableRemoteWindows:'Qualified HTTP/HTTPS, ICY and HLS paths', unsupported:'Unsupported',
  tableSkin:'Classic skins', tableSkinWindows:'.wsz · verified samples; separate windows', tableSkinAndroid:'.wsz · limited verified subset', tablePreset:'Visualizations',
  tablePresetWindows:'.milk + textures · varies by preset', tablePresetAndroid:'OpenGL ES 3 · varies by device and preset', tableEvidence:'Physical test scope',
  tableEvidenceWindows:'Windows test environment; no universal hardware guarantee', tableEvidenceAndroid:'rc.2 trial: moto g72 / Android 13 (API 33)', tableModernSkins:'Modern .wal skins',
  otherPlatforms:'Linux, iOS and macOS are future-only directions, without download files or qualified support here. No universal skin, preset or device compatibility is claimed.',
  importEyebrow:'Make it personal', importTitle:'Bring your own world.', importSkinTitle:'Skins',
  importSkinCopy:'Choose a classic .wsz file and import it in the player. Preserve the original archive. The .wal format cannot be used.', skinDocs:'Webamp skin documentation ↗',
  importPresetTitle:'Presets & textures', importPresetCopy:'Import .milk files, or choose folder import. Put the required PNG/JPEG textures in the preset folder, for example in its textures subfolder, then import that folder together. On Android, the .milk file picker does not copy accompanying textures. Keep the original files and licenses.',
  communityNotice:'These are external community sources. A link is neither a license grant nor a compatibility guarantee. This site does not mirror or repackage these collections.',
  installEyebrow:'From download to your first track', installTitle:'Start here.',
  installIntro:"Choose the package that fits your device and compare its checksum. These steps apply to the current public beta.",
  installWindowsLabel:'Windows x64', installWindowsTitle:'Installer or portable?',
  installSetupName:'Installer · .exe', installSetupCopy:'Installs for your own Windows user account and adds a Start menu entry. Choose this for a regular installation.',
  installPortableName:'Portable · .zip', installPortableCopy:'Extract the entire folder, then run cross_amp.exe. Keep the DLLs and data folder beside it. The portable package also saves local settings.',
  installWindowsStep1:'Download the selected file and compare its SHA-256 checksum.',
  installWindowsStep2:'Install or extract it, then start CrossAmp.',
  installWindowsStep3:'Choose your own music from Open audio files. Your chosen add mode determines whether the queue is preserved and whether playback starts.',
  installWindowsNote:'The Windows package is currently unsigned. Clean-machine validation remains open; pay attention to operating-system warnings.',
  installAndroidLabel:'Android ARM64', installAndroidTitle:'An APK. Then your music.',
  installAndroidStep1:'Check Android 10 or newer, ARM64 and OpenGL ES 3. rc.2 was tested on a moto g72 running Android 13.',
  installAndroidStep2:'Download the APK and compare its SHA-256 checksum. Open the file; your system may request permission for the installation source you use.',
  installAndroidStep3:'Use CrossAmp’s Open audio files menu and select your own music in the system file picker. The app makes local copies of the selected files.',
  installAndroidStep4:'You choose the add mode. Preserve-mode import does not start playback automatically; use Play to start the music.',
  installAndroidNote:'This uses direct APK installation. The earlier development test app is separate: its queue and file permissions do not migrate automatically.',
  updateEyebrow:'Already listening?', updateTitle:'Keep your data when updating.',
  updateWindows:'Windows: close the player. Use the installer for the same user account. For portable, extract the new package into a new folder and keep your settings folder. Cross-version updates are not yet fully verified.',
  updateAndroid:"Android: install an APK with the same application ID and signing key, and a higher version code over the existing app. Keep the app installed and preserve its data. The build 2→4 trial retained the skin, queue, EQ, volume, balance and repeat settings on the tested phone.",
  installHelp:'Questions and known limitations ↓',
  helpEyebrow:'Before you start', helpTitle:'A few useful details.', faqWindowsQuestion:'How do I start on Windows?',
  faqWindowsAnswer:'The installer installs for your Windows user account with a Start menu entry. Extract the entire portable ZIP and run cross_amp.exe from that folder. Both need the supplied DLLs and data files. The portable version also saves settings on your computer.',
  faqAndroidQuestion:'How do I install on Android?', faqAndroidAnswer:"Check the ARM64, Android 10+ and OpenGL ES 3 requirements. Your system may require permission for direct APK installation. This beta is distributed outside the Play Store; broader device testing remains open.",
  faqIssuesQuestion:'What are the known limitations?', faqIssuesAnswer:'Remote audio is unsupported on Android. Verified skins and visualizations cover a finite set; missing textures, graphics limits or another device can cause rendering problems. .wal skins and account-based streaming services are unsupported. Full release qualification is still in progress.',
  faqChecksumQuestion:'What does SHA-256 tell me?', faqChecksumAnswer:"Compare the downloaded file with the release manifest checksum. In Windows PowerShell: Get-FileHash -Algorithm SHA256 -LiteralPath 'CrossAmp-file.zip'. A match verifies file identity, not publisher authenticity or complete release qualification.",
  faqSupportQuestion:'Where can I get help?', faqSupportAnswer:"There is no public support form yet. If someone invited you to try CrossAmp, send feedback to them with the version, system, device, steps and what happened. Review screenshots or logs before sharing; leave out private files, URLs and passwords.",
  changesEyebrow:'Changelog · 0.1.0-rc.2', changesTitle:"In the first public beta.",
  changesIdentity:'Signal gate identity: one mark across the website, Windows and Android icons, and the Android startup screen.',
  changesOffline:'The app’s About page, privacy information and bundled license texts are available offline.',
  changesAndroid:'Android build 4 passed device update and rendering trials. The existing skin, queue and equalizer settings were retained.',
  changesLimits:"First public beta with required third-party notices. Android listening, rendering and retained-data update checks passed on the tested phone. Clean-machine Windows testing and actual 16 KiB Android runtime checks remain open.",
  changesHelp:'Known limits and help ↑',
  closingEyebrow:'Independent hobby project', closingTitle:'Music. Character. Your own space.', closingCopy:"CrossAmp is an independent hobby project. The first public beta is free to download; feedback from trying it on your own device will help guide the next update.",
  brandLink:'The CrossAmp identity ↗', privacyLink:'Privacy', legalLink:'Licenses & legal information', brandPageLink:'Brand', footerNote:'VargaJoe · Independent of the Winamp, MilkDrop and projectM projects.', backHome:'Back to the player ↗',
  privacyEyebrow:'Clear boundaries', privacyTitle:'Privacy, without the small print.',
  privacyLead:"This public static website is hosted on Netlify. Release download links open MEGA pages. The website and music-player data flows are described separately below.",
  privacySiteTitle:'This website', privacySiteCopy:'This source contains no cookies, analytics, advertising, accounts, payment systems, donations, contact forms, external fonts or embedded third-party media. Language selection lives in the current page URL and memory, without browser storage.',
  privacyRequestsTitle:'Requests and external links', privacyRequestsCopy:'Opening the site requests its HTML, styles, scripts, local SVGs and release manifest. Local download checks request file headers from the same origin. External download pages open only when you choose their link; those providers have their own privacy rules. The site does not contact them in the background.',
  privacyHostingTitle:"Hosting and downloads", privacyHostingCopy:"Netlify delivers the website over HTTPS and may process connection data such as IP addresses and request information to operate and secure the service. Downloading a release opens MEGA, whose privacy policy and transfer limits apply. CrossAmp adds no analytics or tracking scripts; provider processing follows their policies.",
  privacyAppTitle:'The music player', privacyAppCopy:'The player reads files you choose and stores local playback preferences and queue state. Remote audio on Windows connects to the address you supply and can contact the provider, including addresses in a playlist. File import, system permissions and platform behavior should be checked for the selected release. This site does not upload your library.',
  privacySupportTitle:'Support and diagnostics', privacySupportCopy:"This website has no contact form and collects no diagnostics. If you send feedback directly to the person who invited you, review screenshots and logs for local paths, private URLs, credentials and personal information first.",
  legalEyebrow:'Attribution & independence', legalTitle:'Licenses and legal information.', legalLead:"CrossAmp is the product and publisher brand of an independent hobby project, using the Signal gate mark. The first public beta is free. The name and mark have not passed final rights review.",
  legalCodeTitle:'The application and its source code', legalCodeCopy:'This website distributes ready-to-use CrossAmp applications. The application source is not part of the website downloads. Any future source sharing is a separate decision by the owner.',
  dependencyMaterialsTitle:'Required third-party legal materials', dependencyMaterialsCopy:'Source, modifications, build instructions and notices required by the projectM, FFmpeg and Symphonia library licenses. This archive excludes the CrossAmp UI, playback engine and Android/Windows application bridge source. Third-party library licenses still apply when the application source is private.', dependencyMaterialsLink:'Required third-party library source and licenses ↗',
  legalThirdTitle:'Third-party components and imported content', legalThirdCopy:'Flutter, Rust libraries, projectM and other bundled components retain their respective license terms and notices. The selected release package must include its applicable notices. Classic skins, presets and textures can have separate authors, terms and redistribution rules; a community link does not grant permission to distribute them.',
  legalIndependentTitle:'Independent project', legalIndependentCopy:'CrossAmp is independent of, and is not endorsed by, the Winamp, MilkDrop or projectM projects. Those names identify compatibility references or components. No third-party brand marks are used as the CrossAmp identity.',
  legalBrandTitle:'The CrossAmp identity', legalBrandCopy:'CrossAmp’s Signal gate mark is original vector artwork under the project’s MIT license. Web and native icons derive from the same master. No copied Winamp lightning mark or external font files are distributed. Original geometry and owner approval do not establish trademark clearance. CrossAmp has known existing uses; jurisdiction-specific trademark and domain checks remain open.',
  legalPublisherTitle:'Publisher and support', legalPublisherCopy:"CrossAmp is published by VargaJoe as an independent hobby project. The beta is free; this website sells nothing and has no public support form. The brand name does not imply incorporation or legal name clearance.",
  brandEyebrow:'The CrossAmp identity', brandTitle:'Familiar feel. A mark of its own.', brandLead:'Classic player feel, new platforms. The CrossAmp name and mark carry this idea forward.',
  approvedTagline:'Classic player feel, new platforms.',
  brandNameTitle:'Why CrossAmp?', brandNameCopy:'“Cross” points to moving across platforms; “Amp” recalls the classic music-player era. Familiar controls, your own music and a personal look — on desktop and phone.',
  brandMarkCopy:'Three equalizer bars inside an open frame: a simple mark for music and a player you can make your own. The same shape appears on the website and in the app icons.',
  brandAssetsEyebrow:'Downloadable logos', brandAssetsTitle:'One mark, across surfaces.', brandAssetsCopy:'The vector SVG scales to any size; the PNG is ready to use as an image. These are the final CrossAmp identity variants.',
  brandPrimaryTitle:'Primary mark', brandPrimaryCopy:'Signal green on a transparent background. Recommended for dark surfaces.',
  brandMonoTitle:'Monochrome mark', brandMonoCopy:'For light surfaces and single-color use.',
  brandIconTitle:'App icon', brandIconCopy:'The shared mark on a dark, rounded icon canvas.',
  brandSvgDownload:'Download SVG ↗', brandPngDownload:'Download PNG ↗',
  brandUsage:'Keep the proportions, leave space around the mark and choose a contrasting background. Signal green is #a7ef74; the dark canvas is #10151a.',
  brandLicense:'The logo files are available under the project’s MIT license, with VargaJoe attribution.', brandLegalLink:'Licenses and legal information ↗'
};

const defaultText = new Map([...document.querySelectorAll('[data-i18n]')].map(el => [el.dataset.i18n, el.textContent]));
const defaultAria = new Map([...document.querySelectorAll('[data-i18n-aria]')].map(el => [el.dataset.i18nAria, el.getAttribute('aria-label')]));
const defaultAlt = new Map([...document.querySelectorAll('[data-i18n-alt]')].map(el => [el.dataset.i18nAlt, el.getAttribute('alt')]));
let language = new URLSearchParams(location.search).get('lang') === 'hu' ? 'hu' : 'en';
let releaseState = { state: 'loading', manifest: null, artifacts: new Map(), supplements: new Map() };

const dynamic = {
  hu: { missing:'Részleges előkészítés: nincs elérhető kiadási jegyzék. A letöltések le vannak tiltva.', invalid:'Részleges előkészítés: a kiadási jegyzék vagy a fájl ellenőrzése sikertelen. Az érintett letöltések le vannak tiltva.',
    pending:'Minősítésre vár', partial:'Részben minősített', qualified:'Minősített tesztkör', available:'Ellenőrzött fájl', unavailable:'Letöltés még nem elérhető', download:'Letöltés',
    external:'Külső letöltési oldal', externalDownload:'Letöltési oldal', externalInfo:'A külső oldalon indítható a letöltés. Ellenőrizd a fájl nevét és az SHA-256 összeget.',
    release:(version, qualification, count) => `${version} · ${qualification} · ${count} letöltési lehetőség. Nyilvános béta.`,
    evidence:(qualification, text) => `${qualification}: ${text}`, localSupplement:'Kiegészítő fájl a kiadásjelölthöz.' },
  en: { missing:'Partial preparation: no release manifest is available. Downloads are disabled.', invalid:'Partial preparation: release-manifest or file verification failed. Affected downloads are disabled.',
    pending:'Qualification pending', partial:'Partly qualified', qualified:'Qualified test scope', available:'Verified file', unavailable:'Download not available yet', download:'Download',
    external:'External download page', externalDownload:'Download page', externalInfo:'Start the download on the external page. Check the filename and SHA-256 checksum.',
    release:(version, qualification, count) => `${version} · ${qualification} · ${count} download option(s). Public beta.`,
    evidence:(qualification, text) => `${qualification}: ${text}`, localSupplement:'Supplementary release-candidate file.' }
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
    state.textContent = artifact ? (artifact.downloadPage ? copy.external : copy.available) : copy.pending;
    state.classList.toggle('available', Boolean(artifact));
    const extension = artifact?.filename.toLowerCase().endsWith('.tar.gz') ? 'TAR.GZ' : artifact?.filename.split('.').at(-1).toUpperCase();
    card.querySelector('[data-download-label]').textContent = artifact ? `${artifact.downloadPage ? copy.externalDownload : copy.download} · ${extension}` : copy.unavailable;
    card.querySelector('[data-artifact-info]').hidden = !artifact;
    if (!artifact) {
      link.removeAttribute('href'); link.removeAttribute('download'); link.removeAttribute('target'); link.removeAttribute('rel'); link.setAttribute('aria-disabled', 'true'); link.setAttribute('tabindex', '-1');
      continue;
    }
    link.href = artifact.downloadPage ?? artifact.file;
    if (artifact.downloadPage) {
      link.removeAttribute('download'); link.target = '_blank'; link.rel = 'noopener noreferrer';
    } else {
      link.download = artifact.filename; link.removeAttribute('target'); link.removeAttribute('rel');
    }
    link.removeAttribute('aria-disabled'); link.removeAttribute('tabindex');
    const unit = artifact.bytes < 1024 ? 'B' : artifact.bytes < 1024 * 1024 ? 'KiB' : 'MiB';
    const divisor = unit === 'B' ? 1 : unit === 'KiB' ? 1024 : 1024 * 1024;
    const size = new Intl.NumberFormat(language === 'hu' ? 'hu-HU' : 'en-GB', {maximumFractionDigits:1}).format(artifact.bytes / divisor);
    card.querySelector('[data-artifact-meta]').textContent = `${releaseState.manifest.version} · ${size} ${unit} · ${artifact.filename}`;
    card.querySelector('[data-artifact-hash]').textContent = artifact.sha256;
    card.querySelector('[data-artifact-evidence]').textContent = (artifact.downloadPage ? `${copy.externalInfo} ` : '') + (card.dataset.supplement ? `${copy.localSupplement} ` : '') + copy.evidence(copy[artifact.qualification], artifact.evidence.summary[language]);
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
    if (next === 'hu') url.searchParams.set('lang', 'hu'); else url.searchParams.delete('lang');
    link.href = `${url.pathname}${url.search}${url.hash}`;
  }
  const titles = { home: ['CrossAmp — Klasszikus lejátszóélmény, új platformokon.', 'CrossAmp — Classic player feel, new platforms.'], privacy:['CrossAmp — Adatkezelés', 'CrossAmp — Privacy'], legal:['CrossAmp — Licencek és jogi tudnivalók', 'CrossAmp — Licenses & legal information'], brand:['CrossAmp — Arculat', 'CrossAmp — Brand'] };
  document.title = titles[document.body.dataset.page]?.[next === 'en' ? 1 : 0] ?? 'CrossAmp';
  if (updateUrl) {
    const url = new URL(location.href);
    if (next === 'hu') url.searchParams.set('lang', 'hu'); else url.searchParams.delete('lang');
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
          const file = await fetch(artifact.file, {method:'HEAD', cache:'no-store', signal:AbortSignal.timeout(10000)});
          if (!file.ok || Number(file.headers.get('Content-Length')) !== artifact.bytes || /text\/html/i.test(file.headers.get('Content-Type') ?? '')) throw new Error('Artifact header mismatch');
        }
        if (artifact.platform) artifacts.set(artifact.platform, artifact); else supplements.set(artifact.kind, artifact);
      } catch { fileError = true; }
    }));
    releaseState = {state:'loaded', manifest, artifacts, supplements, fileError};
  } catch { releaseState = {state:'invalid', manifest:null, artifacts:new Map(), supplements:new Map()}; }
  renderRelease();
}
loadRelease();
