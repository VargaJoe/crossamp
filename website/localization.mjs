import { languageOrigins } from './site-routing.mjs';

export const english = {
  skip:'Skip to content', preparation:"Public beta · 0.1.0-rc.3+16 · Free download",
  menu:'Menu', navigation:'Main navigation', language:'Language', homeLink:'CrossAmp home', navDownloads:'Downloads', navCompatibility:'Compatibility', navImport:'Import', navInstall:'Install',
  heroEyebrow:'Classic player feel, new platforms.', heroLine1:'Classic.', heroLine2:'Back.', heroLine3:'With you.',
  heroIntro:"The old Winamp feel on today’s devices. Your own music, a look you can make your own and visualizations that move with the music — on Windows and Android.",
  heroOrigin:'CrossAmp was written from scratch. No original Winamp source code was used.',
  heroAction:'Release & downloads', heroSecondary:'What to expect', heroNote:"Free public beta · Windows x64 and Android ARM64.",
  artLocal:'YOUR MUSIC', artSkins:'CLASSIC SKINS', artVisuals:'VISUALIZATIONS', introDivider:'Start with what you already love.',
  featuresEyebrow:'The player', featuresTitle:'Familiar roots. Room to explore.',
  featureLocalTitle:'Your own music library', featureLocalCopy:'MP3, FLAC, WAV and OGG Vorbis. Browse artists and albums, save favorites, playlists and rule-based smart lists. Ten-band EQ and selectable track transitions.', featureLocalTag:'LOCAL FILES',
  featureSkinTitle:'Classic skins, personal character', featureSkinCopy:'The CrossAmp default look or an imported .wsz skin. On Windows, the player and features open in separate, attachable component windows. Skin support is limited to verified samples.',
  featureVisualTitle:'Music takes shape', featureVisualCopy:'projectM visualizations with .milk presets and separate textures. Compatibility depends on the preset, device and graphics environment.',
  featureRadioTitle:'Radio and network audio', featureRadioCopy:'HTTP/HTTPS, ICY and HLS audio on Windows and Android. Radio center adds station search, manual stations, favorites and local history.', featureRadioTag:'RADIO',
  featureControlsTitle:'Controls across your devices', featureControlsCopy:'Sleep timer, Windows tray, media keys and output selection; Android system controls. Optional Device link uses approved local-network pairing for remote control, sending music and playback handoff.', featureControlsTag:'CONTROLS',
  featureKaraokeTitle:'Lyrics alongside your music', featureKaraokeCopy:'Imported LRC or plain text, optional LRCLIB search and locally saved lyrics. The stage follows the current song, with fullscreen and optional playback controls. Timing is line by line.',
  runtimeEyebrow:'From the player', runtimeTitle:'Music visualizations, rendered for real.', runtimeIntro:"CrossAmp’s own Stereo Aurora visualization, rendered on Windows.",
  runtimeImageAlt:'Glowing cyan waveforms from the original CrossAmp Stereo Aurora preset rendered on Windows. Open full-size image.',
  runtimeCaption:"Waveforms drawn from stereo audio. The original frame is shown without image editing.", runtimeRights:"Image source & legal information ↗",
  downloadsEyebrow:"Free public beta", downloadsTitle:'Choose your platform.',
  downloadsIntro:"Choose the package for your device. Downloads open on an external file page; the expected filename and SHA-256 checksum are shown here.",
  manifestLoading:'Checking the release manifest…', artifactPending:'Awaiting verification', downloadUnavailable:'Download not available yet',
  windowsDetail:'64-bit Windows · ZIP package', windowsCopy:'Classic windowed player, radio, media library and karaoke. Extract the complete package; the EXE alone is not sufficient.',
  androidDetail:'ARM64 · Android 10+ / API 29 · APK', androidCopy:'OpenGL ES 3 required. Local music, HTTP/HTTPS, ICY and HLS audio, radio, library and karaoke. Earlier physical trials were limited to moto g72 / Android 13; see the package evidence for rc.3.',
  checksum:'SHA-256 checksum', releaseFootnote:"0.1.0-rc.3+16 · updated free public beta. Clean-machine Windows testing, broader Android coverage and actual 16 KiB Android runtime checks remain open.",
  supplementsTitle:'Windows installer', supplementsIntro:"You can choose a regular Windows installer instead of the portable ZIP.",
  installerTitle:'Windows installer', installerCopy:'Installs for your Windows user account, with a Start menu entry. The current package is unsigned; clean-machine and operating-system warning checks remain open.',
  installerAlternative:'Looking for setup? Windows installer ↓',
  sourceTitle:'Corresponding source', sourceCopy:"Matching source and rebuild/relinking materials for the bundled native components, including the no-PVR projectM build.",
  noticesTitle:'Third-party notices', noticesCopy:'License texts and attribution notices for the package. This file does not replace the required source or rebuild materials.',
  checksumsTitle:'SHA-256 checksums', checksumsCopy:'Expected checksums for the release files. Compare them with your downloads.',
  compatibilityEyebrow:'Know what to expect', compatibilityTitle:"Formats and platforms.",
  compatibilityIntro:"Supported formats and the device trials so far. Skin and visualization compatibility can vary between devices.", compatibilityCaption:'Platforms and support boundaries',
  tableFeature:'Area', tableLocal:'Local audio', tableRemote:'Remote audio', tableRemoteWindows:'HTTP/HTTPS, ICY and HLS · source dependent', tableRemoteAndroid:'HTTP/HTTPS, ICY and HLS · device and source dependent', unsupported:'Unsupported',
  tableSkin:'Classic skins', tableSkinWindows:'.wsz · verified samples; separate windows', tableSkinAndroid:'.wsz · limited verified subset', tablePreset:'Visualizations',
  tablePresetWindows:'.milk + textures · varies by preset', tablePresetAndroid:'OpenGL ES 3 · varies by device and preset', tableEvidence:'Physical test scope',
  tableEvidenceWindows:'Windows test environment; no universal hardware guarantee', tableEvidenceAndroid:'Earlier builds: moto g72 / Android 13 (API 33); not fresh rc.3 acceptance', tableModernSkins:'Modern .wal skins',
  otherPlatforms:'Linux, iOS and macOS are future-only directions, without download files or qualified support here. No universal skin, preset or device compatibility is claimed.',
  importEyebrow:'Make it personal', importTitle:'Bring your own world.', importSkinTitle:'Skins',
  importSkinCopy:'Choose a classic .wsz file and import it in the player. Preserve the original archive. The .wal format cannot be used.', skinDocs:'Webamp skin documentation ↗',
  importPresetTitle:'Presets & textures', importPresetCopy:"Import .milk files or choose folder import. If a preset uses PNG/JPEG textures, put them in the preset folder, for example in its textures subfolder, and import the folder together. On Android, selecting a .milk file alone does not copy its textures.",
  communityNotice:"CrossAmp includes its own default look and visualizations. Importing is optional; the links above help you explore external collections.",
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
  installAndroidStep1:"You need Android 10 or newer, an ARM64 device and OpenGL ES 3. See the compatibility table for the device trials so far.",
  installAndroidStep2:'Download the APK and compare its SHA-256 checksum. Open the file; your system may request permission for the installation source you use.',
  installAndroidStep3:'Use CrossAmp’s Open audio files menu and select your own music in the system file picker. The app makes local copies of the selected files.',
  installAndroidStep4:'You choose the add mode. Preserve-mode import does not start playback automatically; use Play to start the music.',
  installAndroidNote:"Install the beta directly from its APK. When updating, keep the existing CrossAmp installed and do not clear its app data.",
  updateEyebrow:'Already listening?', updateTitle:'Keep your data when updating.',
  updateWindows:'Windows: close the player. Use the installer for the same user account. For portable, extract the new package into a new folder and keep your settings folder. Cross-version updates are not yet fully verified.',
  updateAndroid:"On Android, install the new CrossAmp APK over the existing app. Do not uninstall the old version or clear its data. If Android does not offer an update, check that you opened a newer CrossAmp package downloaded from this website.",
  installHelp:'Questions and known limitations ↓',
  helpEyebrow:'Before you start', helpTitle:'A few useful details.', faqWindowsQuestion:'How do I start on Windows?',
  faqWindowsAnswer:'The installer installs for your Windows user account with a Start menu entry. Extract the entire portable ZIP and run cross_amp.exe from that folder. Both need the supplied DLLs and data files. The portable version also saves settings on your computer.',
  faqAndroidQuestion:'How do I install on Android?', faqAndroidAnswer:"You need Android 10+, ARM64 and OpenGL ES 3. Download and open the APK; Android may ask you to allow installation from that source. This beta is available directly from this website, outside the Play Store.",
  faqIssuesQuestion:'What are the known limitations?', faqIssuesAnswer:'Network playback depends on the source and device decoders; live streams are generally unseekable. Verified skins and visualizations cover a finite set. .wal skins, DRM and account-based streaming services are unsupported. Karaoke uses line timing; microphone, recording and syllable highlighting are unavailable. Broader device acceptance remains open.',
  faqChecksumQuestion:'What does SHA-256 tell me?', faqChecksumAnswer:"Compare the downloaded file with the release manifest checksum. In Windows PowerShell: Get-FileHash -Algorithm SHA256 -LiteralPath 'CrossAmp-file.zip'. A match verifies file identity, not publisher authenticity or complete release qualification.",
  faqSupportQuestion:'Where can I get help?', faqSupportAnswer:"There is no public support form yet. If someone invited you to try CrossAmp, send feedback to them with the version, system, device, steps and what happened. Review screenshots or logs before sharing; leave out private files, URLs and passwords.",
  changesEyebrow:'Changelog · 0.1.0-rc.3+16', changesTitle:"Since rc.2.",
  changesIdentity:'CrossAmp default player and shared skin styling; radio, library, search and controls also use separate, attachable Windows component windows.',
  changesAndroid:'Android HTTP/HTTPS, ICY and HLS playback; shared Radio center with search, manual stations, favorites, history and bounded reconnect.',
  changesLibrary:'Media library with folder and Android SAF import, search, covers, favorites and saved playlists.',
  changesCollection:'Ratings, listening history, smart lists, tag and cover editing, moved-file relinking and possible-duplicate suggestions.',
  changesControls:'System controls, sleep timer and Device link: explicitly enabled local-network pairing, remote control, sending music and playback handoff.',
  changesPlayback:'Improved seek feedback, Android audio-focus handling, and text/layout fixes for small windows and larger text.',
  changesKaraoke:'Offline LRC/text and optional LRCLIB search; a karaoke stage that automatically follows current music, fullscreen and optional playback controls.',
  changesLimits:"These are feature descriptions; see the evidence beside each download for that package’s verification. Earlier phone trials are not rc.3 physical acceptance. Clean-machine Windows testing, broader Android coverage, actual 16 KiB runtime and physical audio/display synchronization remain open.",
  changesHelp:'Known limits and help ↑',
  closingEyebrow:'Independent hobby project', closingTitle:'Music. Character. Your own space.', closingCopy:"CrossAmp is an independent hobby project. The public beta is free to download; feedback from trying it on your own device will help guide the next update.",
  brandLink:'The CrossAmp identity ↗', privacyLink:'Privacy', legalLink:'Licenses & legal information', brandPageLink:'Brand', footerNote:'VargaJoe · Independent of the Winamp, MilkDrop and projectM projects.', backHome:'Back to the player ↗',
  privacyEyebrow:'Clear boundaries', privacyTitle:'Privacy, without the small print.',
  privacyLead:"This public static website is hosted on Netlify. Release download links open MEGA pages. The website and music-player data flows are described separately below.",
  privacySiteTitle:'This website', privacySiteCopy:'The site contains no advertising, accounts, payment systems, donations, contact forms, external fonts or embedded third-party media. Language selection lives in the current page URL and memory, without browser storage. Optional analytics asks for separate consent.',
  privacyAnalyticsTitle:'Analytics and cookies',
  privacyAnalyticsCopy:'Google Analytics 4 measures visits and clicks. The Google tag loads only after you choose Accept; no analytics requests are sent before that or after Decline. Only analytics cookies are allowed. Advertising storage, advertising user data and personalization remain denied.',
  privacyAnalyticsData:'We send the page address without its query or fragment, a generic page title and the page language. Only the referring website’s origin is retained. Links may record only the destination hostname, never the full address or MEGA key. Analytics applies only to the public website.',
  privacyAnalyticsChoice:'The vj-consent cookie and its explicit-choice companion save your preference for 180 days, shared by participating sites on the same parent domain. Choices on vargajoe.hu and vargajoe.eu stay separate; switching languages never transfers permission. A previous host-local vj_analytics_consent or vj-consent localStorage choice is imported once and removed, and cannot override a saved domain choice. A temporary vj-consent-legacy-denied cookie protects an imported decline until the migration rollout ends. Use Cookie preferences in the footer to change or withdraw consent. Withdrawal stops further measurement and clears accessible GA cookies.',
  privacyGoogleLink:'Google Privacy Policy ↗',
  privacyRequestsTitle:'Requests and external links', privacyRequestsCopy:'Opening the site requests its HTML, styles, scripts, local SVGs and release manifest. Local download checks request file headers from the same origin. External download pages open only when you choose their link; those providers have their own privacy rules. The site does not contact them in the background.',
  privacyHostingTitle:"Hosting and downloads", privacyHostingCopy:"Netlify delivers the website over HTTPS and may process connection data such as IP addresses and request information to operate and secure the service. Downloading a release opens MEGA, whose privacy policy and transfer limits apply. External providers process data under their own policies.",
  privacyAppTitle:'The music player', privacyAppCopy:'The player reads selected files and permitted folders. Queue state, preferences, library metadata, favorites, ratings and listening history stay local. Import can also create local copies. The tag and cover editor modifies the selected media file only when you explicitly save. This website does not upload your library.',
  privacyStreamsTitle:'Network playback and radio', privacyStreamsCopy:'On Windows and Android, selected remote audio connects to its source provider. Redirects and HLS playlists can reach additional hosts; providers can observe your network address and request details. HTTP may be unencrypted. An explicit Radio center search sends filters to a Radio Browser HTTPS server; displayed station logos load from their image provider. Radio favorites and history are stored locally.',
  privacyLyricsTitle:'Optional lyrics search', privacyLyricsCopy:'Karaoke LRCLIB search sends the entered text query, such as artist and track title, only when you press Search, and downloads lyrics in the results. Opening the dialog or typing does not search. Audio files, local file paths and your whole library are not uploaded to LRCLIB. Accepted lyrics stay local and work offline. External providers govern their own data processing and availability.',
  privacyDeviceTitle:'Optional Device link', privacyDeviceCopy:'Device link listens on the selected private IPv4 network only after explicit enablement. Pairing requires approval; control and sharing permissions are visible and revocable. An approved peer can receive playback details and explicitly shared music or stream references. Every incoming transfer requires separate approval. There is no cloud relay; treat the pairing invitation as a secret.',
  privacySupportTitle:'Support and diagnostics', privacySupportCopy:"This website has no contact form and collects no diagnostics. If you send feedback directly to the person who invited you, review screenshots and logs for local paths, private URLs, credentials and personal information first.",
  legalEyebrow:"About this release", legalTitle:'Licenses and legal information.', legalLead:"CrossAmp is an independent music player project by VargaJoe. The public beta for Windows and Android is free.",
  legalCodeTitle:'The application and its source code', legalCodeCopy:"This website provides ready-to-use CrossAmp applications. The application’s own source code is currently private and is not included in the downloads.",
  mplSource:'The CrossAmp application source for this release is available under MPL-2.0.',
  dependencyMaterialsTitle:"Library sources and licenses", dependencyMaterialsCopy:"This separate archive contains the sources, modifications, build instructions and notices associated with the projectM, FFmpeg and Symphonia licenses. It does not contain CrossAmp’s own application code.", dependencyMaterialsLink:"Library sources and licenses ↗",
  legalThirdTitle:"Libraries used by CrossAmp", legalThirdCopy:"Flutter, Rust libraries, projectM and other components are included under their respective licenses. The release’s license texts and attributions are available in the package and in the application’s About section.",
  legalIndependentTitle:'Independent project', legalIndependentCopy:"CrossAmp is developed independently of the Winamp, MilkDrop and projectM projects. Those names identify compatibility references or components used by the player.",
  legalBrandTitle:"Original artwork and previews", legalBrandCopy:"The Signal gate mark and the website and application icons are original CrossAmp artwork. The downloadable logo files are MIT licensed, with VargaJoe attribution.",
  legalImageCopy:"The Stereo Aurora image on the home page is a Windows-rendered frame from CrossAmp’s own preset. The image and preset are MIT licensed, with VargaJoe attribution.", legalImageSource:"Image provenance and attribution ↗",
  legalPublisherTitle:'Publisher and support', legalPublisherCopy:"The publisher is VargaJoe. CrossAmp is an independent hobby project; downloading and using the current beta is free.",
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
  brandLicense:"For information about using the brand files:", brandLegalLink:'Licenses and legal information ↗'
};

export const pageNames = ['index.html', 'privacy.html', 'legal.html', 'brand.html'];
const titles = {
  'index.html':'CrossAmp — Classic player feel, new platforms.',
  'privacy.html':'CrossAmp — Privacy',
  'legal.html':'CrossAmp — Licenses & legal information',
  'brand.html':'CrossAmp — Brand',
};
const descriptions = {
  'index.html':'CrossAmp — your music, classic skins and music visualizations. Free public beta for Windows and Android.',
  'privacy.html':'Privacy information for the CrossAmp website and music player.',
  'legal.html':'CrossAmp application source policy, third-party licenses, attribution and independence.',
  'brand.html':'The CrossAmp name, Signal gate mark and downloadable identity assets.',
};
const escape = value => value.replaceAll('&', '&amp;').replaceAll('<', '&lt;')
  .replaceAll('>', '&gt;').replaceAll('"', '&quot;');

function translation(key) {
  if (typeof english[key] !== 'string' || !english[key]) throw new Error(`Missing English website text: ${key}`);
  return escape(english[key]);
}

// The Hungarian documents are templates. Every published page is rendered in
// its final language at build time; the browser never has to translate it.
export function localizePage(template, page, language) {
  if (!pageNames.includes(page) || !['en', 'hu'].includes(language)) throw new Error('Unknown website page or language');
  let html = template.replace('<html lang="hu">', `<html lang="${language}">`);
  if (language === 'en') {
    let translated = 0;
    html = html.replace(/<([a-z][\w-]*)\b([^>]*\bdata-i18n="([^"]+)"[^>]*)>([^<]*)<\/\1>/g,
      (_match, tag, attributes, key) => { translated++; return `<${tag}${attributes}>${translation(key)}</${tag}>`; });
    if (translated !== [...template.matchAll(/\bdata-i18n="/g)].length) throw new Error(`Untranslated markup in ${page}`);
    html = html.replace(/<title>[^<]*<\/title>/, `<title>${escape(titles[page])}</title>`);
  }
  return html.replace(/<[a-z][^>]*>/g, tag => {
    if (language === 'en') {
      for (const [marker, attribute] of [['aria', 'aria-label'], ['alt', 'alt']]) {
        const key = new RegExp(`data-i18n-${marker}="([^"]+)"`).exec(tag)?.[1];
        if (key) tag = tag.replace(new RegExp(`${attribute}="[^"]*"`), `${attribute}="${translation(key)}"`);
      }
      if (/^<meta\b/.test(tag)) {
        const value = /property="og:title"/.test(tag) ? titles[page]
          : /(?:name="description"|property="og:description")/.test(tag) ? descriptions[page] : null;
        if (value) tag = tag.replace(/content="[^"]*"/, `content="${escape(value)}"`);
      }
    }
    const selectedLanguage = /data-language="(en|hu)"/.exec(tag)?.[1];
    if (selectedLanguage) {
      const destination = `${languageOrigins[selectedLanguage]}/${page === 'index.html' ? '' : page}`;
      tag = tag.replace(/href="[^"]*"/, `href="${destination}"`);
      if (selectedLanguage === language) tag = tag.replace(/>$/, ' aria-current="page">');
      return tag;
    }
    tag = tag.replace(/\b(href|src)="([^"]+)"/g, (_match, attribute, value) => {
      if (/^(?:https?:|#|\/)/.test(value)) return `${attribute}="${value}"`;
      return `${attribute}="/${value}"`;
    });
    if (/^<meta\b/.test(tag) && /property="og:image"/.test(tag)) {
      tag = tag.replace(/content="(?!\/|https?:)([^"]+)"/, 'content="/$1"');
    }
    return tag;
  });
}
