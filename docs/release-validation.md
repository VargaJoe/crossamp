# Release preparation validation ledger

This ledger retains historical rc.1 evidence and the current **0.1.0-rc.2+4**
[final no-PVR candidate](#final-no-pvr-candidate-and-phone-trials--2026-10-25). Exact
artifacts, sizes, SHA256 and production certificate are generated in
`build/release-readiness/release-manifest.json` and `verification.json`. It is
not a public-release approval. See [all open gates](release-readiness.md).

Paths under `build/` refer to ignored local receipts and candidate artifacts;
they are not included in a normal repository clone. The recorded results below
describe those exact retained files. Repeating the commands creates new evidence
and does not inherit their qualification.

## Repeat from the repository root

```powershell
.\tests\run-tests.ps1 -SkipPubGet
.\tests\run-visualization-parser-tests.ps1
.\tests\run-original-skin-pair-smoke.ps1
.\tests\run-release-smoke.ps1 -Runs 1
# Smoke runners restore ordinary lib/main.dart; build again after any change:
.\tools\build-release.ps1
# Run after Flutter's ordinary APK build has generated release plugin registration:
.\android\gradlew.bat -p android :app:testReleaseUnitTest '-Ptarget-platform=android-arm64' --offline
python tools/package_release.py
python tools/verify-release.py
.\tools\test-windows-package.ps1
python tools/package_website.py
node website/preview.mjs 4173
```

Read test output and retain the ignored reports, rather than inferring success
from command existence. Signing fail-closed is checked independently with
`gradlew :app:assembleRelease --dry-run --offline` **without** production signing
environment variables: it must fail with the production-signing requirement.
Debug/unit testing must remain possible without production keys.

## Evidence boundaries

- Historical Android device proof in [phone proof](android-phone-proof.md) belongs to
  its named older development APKs. The following production trial is separate.
- On the tested Android 13/API 33/ARM64/4 KiB device, production versionCode1 was installed
  alongside the retained development app. After the user unlocked the phone,
  normal SAF selection imported one own 90-second WAV without autoplay. The user
  confirmed hearing it; Play/Pause/seek/resume and cold restoration were observed.
- The retained versionCode2 APK (SHA-256
  `b01b422deba61a2d41eac9240da72a9a34fddb9d6b9948c9d2a6aa4ce0b49154`) was installed with
  `adb install -r`, using the same production key, without uninstall or data clear.
  Its imported queue, enabled EQ (preamp −3.5 dB, 60 Hz +4.1 dB), repeat and selected
  pinned/favourite texture preset were retained. The user confirmed changing the
  app volume slider, so the observed 36%→73% is not scored as an upgrade mismatch.
  VersionCode2 Play/Pause/seek/resume/Stop and changing native texture-lattice
  frames were observed; About showed the approved logo and offline notices.
  Acoustic confirmation belongs to versionCode1, not independently to versionCode2.
- This is not old-ID→new-ID library/SAF migration. The old app remains installed.
  Raw fresh post-EQ/mix PCM counters are not exposed in the ordinary production UI;
  changing native pixels and elapsed time do not alone close that counter gate.
  Broader lifecycle, interruption, output-route and real 16 KiB runtime checks
  remain unqualified. Exact receipts are in
  `build/release-readiness/android-device/final/trial-summary.json`.
- Current versionCode3 corrects Android About/legal routes to use system Back
  without an app arrow. Its full local tests, production build and package
  verification passed. The next session had no connected phone, so v3 install,
  update and device acceptance are **unrun**. Five native Android libraries are
  byte-identical to v2; Dart AOT `libapp.so` changed. This comparison narrows the
  change but does not substitute for device acceptance.
- Production v2's unchanged original base skin was selected through normal human
  SAF. Its original main/EQ/playlist, Play/Pause/seek/balance, complete 2400×1080
  fullscreen and system-Back return to 1080×2400 were observed. Bento selection
  was pending when the session paused; its final production trial is unrun.
- Earlier Windows skin/control integration smoke used retained private base/Bento
  files through a test entrypoint. The final ordinary v3 portable was also freshly
  extracted, and both unchanged skins loaded through its normal chooser. Original
  main graphics/source text, playback progress, Pause, paused seek, volume, resume
  and Stop were observed for each. All 678 extracted files stayed identical to the
  ZIP, inputs were unchanged, and the own app closed cooperatively.
- The Windows UI tool could not reliably target separate EQ/playlist windows:
  its inventory exposed only main HWND, Raise lacked cached actions, and an
  observed secondary element was not available in the cached app state. Attach
  panels was attempted through normal menus but the capture stayed 275×116 main.
  This is a tool-blocked validation slice, not an inferred app defect or an EQ/
  playlist pass. Full panel/control comparison and Next/Previous remain open.
- Same-version reinstall is not cross-version upgrade, and a sanitized PATH is
  not a clean Windows machine. Unsigned-package SmartScreen messages and clean
  account/machine controls require a separate observed trial.
- Source/notice packages are labelled **partial**. The exact v3 source ZIP rebuilt
  successfully in a fresh directory. Its modified Windows DLL also loaded in the
  ordinary app and received fresh native PCM. Visible preset output, Android
  replacement and complete FFmpeg source remain publication gates.
- Short native integration runs do not complete the deferred long-playback plan.

## Recorded local results

### Dependency source closure, 2026-10-24

These new artifacts are separate from the frozen RC+3 application packages below.
No full app release was rebuilt, published or requalified by this slice.

| Check | Observed result | Ignored evidence |
|---|---|---|
| Selected FFmpeg source build | Exact upstream 7.1.1 + MinGW runtime/compiler-rt source and notices, no external codec/TLS libraries or FFmpeg patch; binary `be645874...` | `build/fc4/`, `tools/ffmpeg/qualified-build.json` |
| Final FFmpeg source ZIP | `cc2b88b3...` extracted fresh, offline build in empty output; executable byte-identical to the selected pin | `build/fz4/`; `tools/verify_ffmpeg_source.py` |
| Candidate actual network/PCM | 12 HTTP +12 HTTPS Rust tests passed: finite formats, ICY/HLS, TLS/redirect rejection, seek, errors/cancel, EQ/balance and queues/transitions | `build/ff4/remote-acceptance/` |
| Source recipe safety | All 7 guards passed on the host, including descendant-junction rejection and unchanged target sentinel; 7 Android proof guards passed | `tests/test_ffmpeg_source.py`, `tests/user-projectm-replacement/test_android_proof.py` |
| Ordinary modified projectM DLL | Same exact DLL loaded in fresh portable copy; 677 other files unchanged. Playing 6s: +179 frames/+103,104 PCM/11 hashes, all nonblack; paused +0 PCM. Persisted -12dB EQ profile measured -11.996dB and +178 frames/+102,528 PCM/12 hashes | `build/pv4/comparison.json`, status receipts |
| Android modified-library preparation/build | Fresh 669-file archive-derived source, modified default/revision; SO `be264470...`; ARM64/API29/GLES/16KiB ELF, required exports and revision string passed | `build/pm4/proof-summary.json`, `independent-verification.json` |
| Android replacement/signing | Test-signed APK `439d37fe...`, signature and 16KiB ZIP checks passed; all 99 other payload entries and input/canonical data unchanged; no production key or device access | Same Android receipts |
| SOIL2/ETC1 notices/source | 21 exact source files, 9 preserved notices, 5 primary-source byte comparisons and 2 exact projectM licence copies verified | `PROJECTM_VENDORED_PROVENANCE.json`; verifier recipe |
| Source-only companion | Assembled independently of app/website outputs; exact file-hash membership, 10 MPL archives, nested selected FFmpeg source and no executable/signing-key entries verified; fresh extraction prepared all 669 Android source files | `build/sp4/`, `build/sx4/` (precommit trial) |
| Windows packaging configure | Fresh Visual Studio x64 CMake configure passed with the selected source-built backend and source/notice install rules | `build/wc4/` |

The UI provider exposed normal main-app Play/Pause and menus, but could not
capture the separate visualization panel. GPU framebuffer readback and native
visibility status establish the changing/nonblack rendering slice; no panel
screenshot or human acoustic acceptance is claimed. Android install/render/PCM
is unrun because no device was attached. The exact older PowerVR decoder
permission chain and owner CRT entitlement remain open; see
[vendored provenance](projectm-vendored-sources.md) and
[CRT evidence](windows-crt-redistribution.md).

The inventory deliberately reports stale raw application assets and the historical
Gyan FFmpeg in the untouched old Windows build. Those warnings do not describe the
selected new decoder's source ZIP. Packaging rejects mixing that old executable
with the new source. The old five frozen packages retain their original hashes;
`release_ready: false` and publication blocking remain in effect.

### Frozen RC+3 history

Application and packaging commit: `43076a9edbb772e5c55e54a592b4643ad156bea7`.
Frozen source/notices digest: `358ffa7525faab5e647244e2e4f262ce31dda20afcd7ef0ef81161893995a920`.
Later documentation commits do not change these built application inputs.

| Check | Observed result | Ignored evidence |
|---|---|---|
| Flutter analysis/full tests | Clean analysis; 437 tests passed | `build/release-readiness/v3-full-tests.log` |
| Rust | 114 passed, 19 deliberately ignored | Same v3 full test log |
| Strict native parser/random sampler/noise/Boolean casts | Passed | `build/release-readiness/parser-tests.log` |
| New Windows data profile | Two targeted tests passed; targeted analysis clean; root-relative/duplicate/invalid options fail closed | `test/app_storage_test.dart` |
| Android JVM release tests | 6 passed, 0 failures/errors, ARM64/offline | `build/release-readiness/v3-android-unit-tests.log`, `build/app/test-results/testReleaseUnitTest/` |
| Signing fail-closed | Missing production configuration rejects release; no debug fallback | Gradle dry-run evidence |
| Brand exports | 29 exports verified; 7 ICO sizes and matching adaptive/monochrome geometry | Brand export verification |
| Original Windows base/Bento pair | Main/EQ/playlist/native EQ smoke passed; both original archives unchanged | `build/release-readiness/original-skin-pair.log` |
| Final ordinary Windows base/Bento | Normal choosers and actual original main/transport/seek/volume passed; 678 files unchanged; EQ/playlist controls and separate captures tool-blocked, no generic pass | `build/release-readiness/win-skins-v3/trial-summary.json` |
| Windows foundation | One run passed; 1,000 files in 2,194 ms, shutdown 186 ms; ordinary app restored | `build/release-readiness/foundation-smoke.log` |
| Native community integration | Decoded PCM, changing frames, shader/error/hidden-view paths and persisted restart passed | `build/community-validation/` and community runner log |
| Community runner teardown | Initial final guard falsely counted an exited process whose handle was retained; fix committed; complete runner was not rerun after that fix | `f60cb08`; final ordinary build succeeded |
| Isolated modified projectM DLL | Latest recipe repeat: 152 frames, 85,824 real FFmpeg-decoded PCM frames, 9 framebuffer hashes, clean exit; defaults 30→37 s and compatible setter 42 s | `build/release-readiness/user-library-proof/proof-summary.json` |
| Previous v2 source ZIP | Fresh baseline and modified DLL built from supplied archives/source; unchanged isolated renderer: 171 frames, 98,496 real decoded PCM frames, 11 framebuffer hashes; all 613 inputs and canonical cache unchanged | `build/release-readiness/sc1/final-source-proof.json` |
| Exact v3 source ZIP | Fresh supplied-source baseline and modified DLL passed; isolated renderer: 182 frames, 104,256 real decoded PCM frames, 12 framebuffer hashes; all 613 inputs and canonical source/cache unchanged | `build/release-readiness/sc3/final-source-proof.json`, `build/release-readiness/sc3/independent-verification.json` |
| Ordinary app with v3 user-modified DLL | Exact replacement loaded; remaining 677 portable files unchanged. Playing: +179 rendered frames/+103,104 fresh native PCM frames; paused/stopped: +0 PCM. One stable framebuffer hash, so visible/changing preset output remains unqualified | `build/release-readiness/win-modified-projectm-v3/trial-summary.json` |
| Source recipe output guards | Six actual lexical/descendant junction and parent-alias rejection cases passed; sentinel unchanged | `build/release-readiness/guard-tests/` |
| Ordinary final builds | Windows `lib/main.dart` and production ARM64 APK completed; source/notices/output file hashes frozen | `build/release-readiness/v3-ordinary-build.log`, `build/release-readiness/build-receipt.json` |
| Offline inventory | 344 components, 20 raw artifacts, 87 assets; full generated Flutter notices read after URI-encoded filename fix | `build/release-readiness/audit/` |
| Final packages | All five byte counts/SHA-256, ZIP CRC/hygiene, production APK identity/signature/ARM64 and ZIP/ELF alignment checks passed | `build/release-readiness/verification.json` |
| Complete browser downloads | All five visible download links produced complete files whose bytes/SHA-256 match the manifest | `build/release-readiness/browser-downloads-v3/verification.json` |
| Per-user Windows install | Locally built, download-identical installer: normal startup/cooperative close, same-version reinstall and uninstall passed; explicit test profile queue/source, EQ, volume, panels, WAV hash and unrelated sentinel retained | `build/release-readiness/windows-install-test.json`, `v3-windows-install-test.log` |
| Previous v2 downloaded-file launch | Did not reach installation; owned waiting trial stopped before any install registration. Local built copy then exercised; no SmartScreen acceptance claimed | `build/release-readiness/browser-downloads/installer-start-incomplete.log` |
| Website ZIP | Website-only follow-up: exact 30-file static allowlist, ZIP CRC and equality with generated site passed; all five unchanged downloads verified; 247 translations and 18 malformed-manifest cases passed | `build/release-readiness/website-package.json`, `website-followup-package.log`, `website-followup-archive-check.json` |
| Website UI | Fresh HU/EN desktop and 390/375 px mobile viewports; client/scroll widths equal at 1265/375/360 px, guides stack, menu closes on navigation, Enter/Escape/FAQ keyboard actions work, no console warnings/errors; installer shortcut download matches frozen bytes/hash | `build/release-readiness/website-followup-browser-qa.json`, `website-followup-*.jpg`, `website-followup-download.json` |
| Production phone upgrade | Real v1→final v2 same-key upgrade; normal SAF audio, no autoplay/cold restoration, listed queue/EQ/repeat/preset fields and v2 transport/native visible frames passed; human hearing v1 only | `build/release-readiness/android-device/final/trial-summary.json`, `upgrade-receipt.json` |
| Phone capture boundary | 11 own/other-app/picker/dialog/missing/ambiguous/lock cases passed; guard reads only window focus/lock state, without full activity listing | `tests/collect-android-phone-proof-guard-test.ps1` |
| Public gate | `python tools/package_release.py --publishable` correctly refused this partial candidate | `build/release-readiness/publication-gate.log` |

The raw Windows Release tree retains old generated projectM source material.
Packaging excludes that tree and supplies a freshly verified current 4.1.8 source
bundle instead. The audit's raw-tree warning does not describe the final staged
companion. SOIL2 provenance, visible normal-app/Android replacement and FFmpeg
source still require review; staged CRT redistribution terms/entitlement remain
separate.

The exact v3 source ZIP (SHA-256
`725bcd82bf4c3c9150869fd5bbc2277678aba2707862618afa9c049f30e3a132`) was extracted into a new physical
directory with no existing prepared source, DLL or build cache. Baseline
GLEW/projectM built and loaded, then the supplied replacement recipe changed
the default duration from 30 to 37 seconds and ran the unchanged isolated
renderer with real FFmpeg-decoded WAV PCM. The getter/setter probe returned
37/42 seconds, and the loaded replacement DLL hash was
`ca3fb5da6fb0bcc2f50eb0ef40c93bb755815349ba0d825f165feae8eb389c3d`.
Baseline compilation used an invocation wrapper for single-node MSBuild and
disabled node reuse; all 613 supplied source inputs were unchanged. Baseline and
modified runs took 217.16 and 100.09 seconds. Two nonblack 384×261 audio-chroma
captures differed at every pixel; this is a deliberately uniform test preset,
not a general community-preset or external-texture qualification.

The first extraction under a deeply nested run directory failed at the MSBuild
compiler probe with FileTracker FTK1011 (264–272-character tracking paths).
Fresh extractions under short physical `sc1` (v2) and `sc3` (v3) directories succeeded.
Use a short physical extraction/output directory for this Windows recipe.
This verifies the supplied Windows library rebuild/replacement route. The old
v2 ZIP and receipts remain immutable historical evidence, separate from v3.

A fresh ordinary v3 portable variant replaced only `projectM-4.dll` with that
same modified DLL. Normal audio selection and Player → Visualisation ran the
unchanged app and renderer. Read-only synchronized status sampling used
`FILE_MAP_READ`, without IPC commands, PCM injection or a UI controller. Playing
delivered 103,104 fresh PCM frames at 48 kHz with positive RMS and no native
error; paused and stopped intervals delivered none. The selected bundled
`101-per_frame` preset kept one framebuffer hash. The UI tool exposed only the
main window and could not select/capture a different preset, so visible output,
changing pixels and modified-EQ behavior are not qualified. Both owned processes
closed cooperatively. Android replacement, acoustic output and complete FFmpeg/
static dependency corresponding source remain unrun or incomplete.

## Frozen local artifacts

These are local candidate files, not a public release. The source companion and
notices retain their partial qualification while the remaining source/legal
and device gates are open. Sizes are exact bytes; hashes cover complete files.

| Artifact | Bytes | SHA-256 |
|---|---:|---|
| [Windows x64 portable ZIP](../build/release-readiness/artifacts/bd7900dc617848308e24a2c396ac4415/CrossAmp-0.1.0-rc.1-windows-x64-portable.zip) | 51,736,940 | `412e5009bbb767d579692bb1d154bf7faf28271383827bbd4564eec2e5492f85` |
| [Windows x64 installer](../build/release-readiness/artifacts/bd7900dc617848308e24a2c396ac4415/CrossAmp-0.1.0-rc.1-windows-x64-setup.exe) | 37,843,339 | `f6dbeaf2f887d7293b106acd0bf5316f9a5be8fe63ca50a3afec1a8efda88dd9` |
| [Android ARM64 APK](../build/release-readiness/artifacts/bd7900dc617848308e24a2c396ac4415/CrossAmp-0.1.0-rc.1-android-arm64.apk) | 27,388,011 | `36989cb9baa88b859058cf6b64f1a0f8d4165e21a9c7ad0bfba874859827d025` |
| [Partial source companion](../build/release-readiness/artifacts/bd7900dc617848308e24a2c396ac4415/CrossAmp-0.1.0-rc.1-source-companion-partial.zip) | 22,331,683 | `725bcd82bf4c3c9150869fd5bbc2277678aba2707862618afa9c049f30e3a132` |
| [Third-party notices](../build/release-readiness/artifacts/bd7900dc617848308e24a2c396ac4415/CrossAmp-0.1.0-rc.1-third-party-notices.zip) | 1,780,499 | `6cbc37edc0c65461ec404396855dd5ae23cfecf655d238829794779f262e7c92` |
| [Complete local website ZIP](../build/release-readiness/CrossAmp-0.1.0-rc.1-website-local.zip) | 123,776,176 | `033adf12b89872c4711be684cb4cbadfc34d85e9202860253a6d3aad79a0ff5e` |

The final APK is `app.crossamp.player`, versionName `0.1.0-rc.1`, versionCode `3`.
Its verified public certificate SHA-256 is
`8d80ff079e83642d71b33ada935ac3c96893f05c139a89e9f3e726880e04e0d6`.
Windows files are unsigned. These exact hashes do not qualify other rebuilds.

The website-only follow-up at source commit `2e60066` adds the installer shortcut,
installation/update guide, accurate preset-and-texture import instructions and
HU/EN changelog. Its
source and styling changed; the five packaged app/source/notice files did not.
Focused internal review found no P1/P2 after correcting preset import wording.
No native app build or device trial was run for this website-only change.
The previous 123,772,876-byte website ZIP is preserved under
`build/release-readiness/checkpoints/v3-website-before-followup/`, with SHA-256
`9933e03f9a30b684eede6588308712e39c52e4e64cdb21216b01159cef228f0b`;
it is historical evidence, not the current website handoff.

## Review and manual trial

Use branch `feature/release-readiness`; the application and packaging commits
above identify the frozen inputs. From the canonical repository root:

```powershell
python tools/verify-release.py
.\tests\collect-android-phone-proof-guard-test.ps1
node website/preview.mjs 4173
```

Open `http://127.0.0.1:4173/`, switch HU/EN, follow the Windows-installer shortcut,
read the Install guide and candidate changelog, then open each SHA-256 detail
and download the files. Compare with this table. At 375/390 px, confirm the menu
closes after navigation and the guide stacks without horizontal page overflow.
Stop the foreground preview with Ctrl+C.
The website ZIP contains a complete static site and these same five downloads.
Hosting selection is deferred until publication; only free options are in scope.
A separate download host requires reviewed URL/routing
changes and fresh anonymous HTTPS download/hash checks after maintainer authorization.

For a manual Windows trial, extract the entire portable ZIP to a new directory,
launch the EXE, import your chosen audio, then check Play/Pause/Stop/seek, queue,
EQ, classic skin windows and a selected visualization. Close/reopen and confirm
saved state. Use a separate absolute `--data-dir=<test-profile>` when isolation
is desired; no automatic playback is expected after restoration. The per-user
installer test refuses an existing registered installation; a clean Windows
user/machine is still needed to assess OS trust prompts and missing runtimes.

On Android, preserve the old development app. Verify the new CrossAmp identity,
grant only the selected test-file access, test playback/seek/EQ/queue/preset,
then perform a same-key higher-versionCode upgrade without clearing data.
Check saved state, imported media and SAF access, background/foreground,
notification controls, interruptions and output routes. These manual results
must be recorded separately from signature/alignment checks.

## CRT origin and runtime terms — 2026-10-25

The owner confirmed individual hobby-project use, which is permitted by the
Community licence. The actual Windows CMake cache identifies Community2022.
All ten current release REDIST DLLs carry valid Microsoft signatures. New staging
selects the numeric release REDIST version from this exact compiler installation,
checks the ten-file x64 PE set, copies it unchanged and binds full runtime terms
in VC_RUNTIME.json. The installer presents these component-scoped terms; the
portable ZIP includes the same full text. Four guards reject wrong architecture,
extra debug DLLs, modified DLLs and changed/omitted terms. Fresh offline inventory
passes with313components and the complete Microsoft runtime text. This updates
the previously open owner-use/CRT notice slice for future staging; it does not
change frozenRC files or qualify clean-machine installation.

A separate actual-file roundtrip copied all ten selected DLLs plus complete
terms into an isolated diagnostic staging folder, verified every receipt hash
and exercised staged SPDX generation with no duplicate CRT package. The NSIS
script was compiled with both licence pages in a clearly labelled compiler
fixture; that fixture is not an application package and was not installed.

## Authorized PVR-free candidate — 2026-10-25

The owner explicitly authorized removing unused PVR support after no PVR image
was found in tracked/bundled/scoped imported images. Current builds remove only
PVR decoding/probing/direct upload and its private helper declarations. The
clean archive has666files, SHA256
`1d58c6891f60e7e8d62b0c589feddefbf24775d59b6a832257ea0896aafd74fc`;
strict/no-PVR source identity is
`bcf7d643a760b24bd47245cb6e282d88ae88873e2213e7793206fe2a230f3c28`.
The original archive and old PVR deletion bodies are excluded from new source
distributions. The unchanged strict shader patch still applies separately.

Thirteen source/archive guards and16distribution/APK-receipt guards passed.
Isolated old/new MSVC decoding/detection exercised28fixtures: nine non-PVR
fixtures (PNG/JPEG/TGA/BMP/DDS/PKM, including all three embedded TGA arrays)
are pixel/dimension/channel/format identical; nineteen raw/PVRTC PVR fixtures
now reject as unknown. This covers840load and840detection calls across both
binaries, file/memory/callback routes and requested channels0–4.

Fresh Windows and Android native libraries built from the new source. Windows
API/version/GLEW checks passed; its library SHA256 is
`688c347ec3271492027ced12488c4483e50d2a89691e0395c2ab6cd7c648f568`.
Android library SHA256 is
`0c211518c8455c777359e52bfe8f356fd093f932735b7849f9db122accd2d67c`;
ARM64/GLES/API29/NDK27 LOAD and RELRO16KiB checks passed. Windows native
parser/WGL tests passed, including all nine named/random texture/shader output
assertions. All437Flutter tests passed. Full ordinary rc.2 app/package and
real-device acceptance remain the next gates; these source/native checks do
not qualify the previous frozen rc.1 APK.

The first multiprocess MSBuild run stalled in reusable child-node startup. Only
its verified process tree was stopped; jobs1 with node reuse disabled built
successfully. Windows source receipts now use the same canonical case-sensitive
relative-path ordering as Android rather than WindowsPath ordering. A targeted
integration review also found and closed stale-APK mixing: packaging derives the
exact pinned NDK `--strip-unneeded` output and compares the APK library to it
before recording a build receipt or staging a package.

## Final no-PVR candidate and phone trials — 2026-10-25

Ordinary `lib/main.dart` Windows x64 and Android ARM64 builds completed from
`db460fb18810bf207561df219f43b527ef20cacd`, version `0.1.0-rc.2+4`.
The normal APK SHA256 is
`1b11ebe5666812cc9a016993f7e79775e591c45c1a7f28aa7549a6cbdf32c8ce`;
its production certificate is
`8d80ff079e83642d71b33ada935ac3c96893f05c139a89e9f3e726880e04e0d6`.
Signature, ARM64 native dependencies and 16KiB ZIP/ELF alignment passed.
Final generated artifact paths/hashes are in the release manifest; historical
frozen rc.1 files were preserved unchanged. Sources contain the clean666-file
projectM archive and exact strict patch, GLEW, complete qualified FFmpeg build
material, Symphonia/MPL sources, bridge recipes and full component notices.

| Actual check | Bounded result | Local evidence |
|---|---|---|
| Windows extracted-source build | Offline clean-source build; modified default37/setter42; real decoded PCM,186GPUframes/12changinghashes and two nonblack BMPs | `build/nw6/build/u/proof-summary.json`, `build/nw6/build/proof-evidence/independent-verification.json` |
| Windows ordinary modified-DLL app | Only DLL replaced;719otherfiles unchanged; normal UI Play produced +101952PCM/+178renderframes/13hashes in6s. Pause/Stop:0PCM and static framebuffer | `build/wm6/status-playing.json`, `status-paused.json`, `status-stopped.json`, `preservation.json` |
| Windows installer | Per-user actual install/reinstall/uninstall passed; queue/EQ/preferences/own WAV/unrelated sentinel preserved | `build/release-readiness/windows-install-test.json` |
| Android extracted-source build/repack | Modified SO `105732016216d7a2202c2e1e7e6d1df0f6630d49806046c6efbc677b712ee527`; own disposable key signs valid APK;99otherpayloadentries unchanged;16KiB alignment passes | `build/na6/build/u/proof-summary.json` |
| Android modified SO on device | Actual moto g72/API33/4KiB, Mali-G57MC2/GLES3.2: default37/setter42,180nonblackframes/49hashes from288000decodedPCMframes | `build/nh6/device-stdout.txt`, `device-receipt.json` |
| Final production phone upgrade | Same-key code2→4 without uninstall/data clear; original skin/queue/EQ/volume/balance/repeat retained; actual48kHzstereo playback and PNG texture lattice; pause image static; fullscreen/systemBack pass | `build/np6/phone-upgrade-preservation.json`, `phone-pause-comparison.json`, `phone-about/`, `phone-native-notices.xml` |
| Full modified APK on phone | Separate private same-owner-key QA APK `434d9df2…` installed/readback hash matched; ordinary UI playback/seek changed PNG output;1627600nonblackpixels in each captured ROI; no data clear | `build/np6/owner-trial-device.json` |
| Normal candidate restored | Original production candidate APK `1b11ebe5…` reinstalled and installed APK readback hash matched; no trial library remains active | `build/np6/owner-trial-device.json`, `phone-final-normal/` |

The disposable-key source recipe does not access the production key. The separate
owner QA trial used the existing protected production key privately to preserve
the installed app's data; that APK and all private signing material are excluded
from downloads. Recipients sign their own modified APKs. Android signature rules
do not allow their different key to update the owner's installed package in place.
Five hash-verified files in the isolated UUID phone helper directory were removed
after the trial; application data was untouched. Both ordinary Windows test
processes closed cooperatively, with no owned child left running.

Current qualification is recorded under schema2 `current_source` in
`tests/user-projectm-replacement/qualification.json`. All five source pins and
explicit per-platform verified flags must match before inventory closes each
replacement gate. Five negative tests reject stale/missing/false qualification.
The full offline dependency inventory has no remaining projectM/PVR source block.
The437Flutter tests,13source/archive guards,24source/APK/assessment guards,7Android-proof
safety guards,4CRT guards and native parser/WGL checks passed.

The owner's delayed reply on2026-10-25 confirmed that the normal production APK's
retained CrossAmp test tone was clearly audible, without reported distortion or
dropouts. This closes the normal Android candidate listening check. It does not
claim separate listening acceptance for the private modified APK, Windows output
or a loopback capture. The APK remains `1b11ebe5…`; no rebuild was needed.
Actual16KiB-device runtime, clean Windows machine, cross-version installer update,
wider interruption/background/preset/skin regression, long stress and private-key
recovery remain unrun. No merge, release upload, deployment, visibility or service
change was made. Joe reviews/merges and separately authorizes publication.

For a short manual smoke test on this branch, install the manifest-listed APK
without uninstalling or clearing data; check queue/skin/EQ, Play/Pause/Stop/seek,
listening quality, visualization/fullscreen/Back, and restart persistence. On
Windows, extract the whole portable ZIP, close other CrossAmp instances and run
`cross_amp.exe "--data-dir=C:\absolute\CrossAmp-rc2-test"`; use an owned local
audio file and check the same controls and visualization. Compare SHA256 to the
manifest before installation. Existing profiles are not disposable test folders.
