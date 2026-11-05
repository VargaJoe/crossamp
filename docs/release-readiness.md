# CrossAmp first public beta

This record describes the original rc.2 qualification. For the next prepared
beta, current private-source boundary, exact public upload set and Netlify
steps, use [the rc.3 release handoff](beta-rc3-release.md). Historical acceptance
below does not automatically qualify newly built packages.

**First public beta: 0.1.0-rc.2+4, available at [crossamp.vargajoe.eu](https://crossamp.vargajoe.eu/).**
The HU/EN site links to five MEGA packages: Windows x64 installer and portable ZIP,
Android ARM64 APK, matching source companion and third-party notices, plus SHA-256
checksums. The repository remains private. The no-PVR source/replacement routes
passed on both platforms, including ordinary application playback/rendering.
The owner accepted the bounded local beta checks, including final normal Android
listening and a same-key retained-data upgrade. Unrun environments remain listed
below. `main` is the release branch; `develop` holds ongoing work.
CrossAmp is an independent hobby project, with the original MIT licence. The
first public beta is free. Later payment/support models require a new decision.

Accepted brand: **CrossAmp — Klasszikus lejátszóélmény, új platformokon.**
English: **Classic player feel, new platforms.** The original Signal gate mark is
used on app-owned surfaces and platform icons; imported skin artwork stays intact.
See [brand guide](../assets/branding/brand-guide.md) and
[brand rights](../assets/branding/rights-registry.md).

## Gates and evidence

| Gate | Current qualification | Required next proof |
|---|---|---|
| Branch roles | `main` is the release branch; `develop` holds ongoing work | Promotion and tagging are explicit maintainer actions |
| Android identity | `app.crossamp.player`, min API29, ARM64/GLES3; actual same-key rc.1/code2→rc.2/code4 phone update retained original skin/queue/EQ/volume/balance/repeat; owner confirmed normal test-tone listening | Broader background/interruption/output-route regression |
| Original skins/presets | Final phone candidate plays local 48kHz stereo and renders PNG texture lattice; pause freezes the image; fullscreen/system Back pass | Final paired base/Bento and wider preset regression remain separately bounded |
| Android remote sources | Unavailable; rows preserved, local traversal supported | Separate scoped Android remote implementation if later desired |
| Android alignment | Final APK signature and 16KiB ZIP/ELF checks pass; real phone runtime passed on API33/4KiB | Actual 16KiB-device runtime remains unrun |
| Windows package | Actual per-user install/reinstall/uninstall and preserved data/import/sentinel pass; ordinary portable Play/Pause/Stop and renderer PCM pass | Clean machine and cross-version upgrade remain unrun |
| projectM source/replacement | Exact clean archive and strict patch included; extracted-source rebuilds and modified libraries run through ordinary Windows and Android apps | Closed for this candidate; future source/library changes require fresh matching proof |
| FFmpeg | Final Windows package contains qualified source-built LGPL audio CLI and full source/runtime/build ZIP; identical fresh extracted rebuild and 24 real HTTP/HTTPS/ICY/HLS PCM tests passed | Historical Gyan RCs retain their separate source blocker |
| Other dependencies | SPDX, full texts, MPL source archives and exact staged CRT terms/hashes verified; individual Community use confirmed | Closed engineering inventory for selected candidate; no general legal certification |
| Branding | Signal gate/CrossAmp approved | Independent name/logo legal clearance is not established by a search |
| Web | Live HU/EN Netlify site; five MEGA package links and checksums enabled | `.eu` is primary; `.hu` redirects with path/query preserved. Netlify manages HTTPS; some DNS caches may need time to refresh |
| Distribution source | Repository stays private; selected binaries and matching source/notices are public on MEGA | Retain required source/notices with their matching binaries; repository publication is a separate decision |
| Reliability | Bounded Windows–Motorola beta checks accepted | Agree measured long-playback and broader reliability scope; clean Windows and wider devices remain unrun |

The release manifest, audit and verification reports are generated under
`build/release-readiness/`; the exact artifact list is in
`build/release-readiness/release-manifest.json`. Build receipts bind the reviewed
application source, normal `lib/main.dart` entrypoint, generated notice assets and
actual binaries. Packaging refuses a changed receipt. Staging starts in a new
directory and excludes stale projectM material before adding the pinned bundle.

## Rebuild and package from the repository root

Pinned local toolchain: Flutter3.32.1 / Dart3.8.1, Rust1.96.0, FRB2.12.0,
Android NDK27.0.12077973, CMake3.22.1, AGP8.7.3, Gradle8.12, API29 minimum,
projectM4.1.8 `4967dc003e5206d7df3ff447287f7609c47d2343` with strict-shaders-v4-no-pvr-v1,
FFmpeg7.1.1 CrossAmp audio source build, NSIS3.13. NSIS's official archive hash is
verified by [setup-release-tools](../tools/setup-release-tools.ps1). No dependency
upgrade was needed. Windows requires the installed VS2022 release REDIST files;
only unmodified app-local release CRT DLLs from the build compiler installation
are copied. Individual-project eligibility is confirmed; see the
[CRT evidence](windows-crt-redistribution.md) and
[Microsoft redistribution terms](https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files).

```powershell
# One-time backend prerequisites, with pinned source/hash checks:
flutter pub get --offline
python tools/build_ffmpeg_source.py --output build/ffmpeg-source --build --package
.\tests\setup-remote-backend.ps1
.\tests\setup-visualization-backend.ps1
.\tests\setup-android-visualization-backend.ps1
.\tools\setup-release-tools.ps1
# Only once, in private host storage (refuses an existing key):
.\tools\new-android-release-key.ps1

# Review/commit build inputs first, then ordinary production builds:
.\tools\build-release.ps1
python tools/package_release.py
python tools/verify-release.py
node website/build.mjs
node website/verify.mjs
node website/preview.mjs 4173
```

The preview binds only `127.0.0.1`. Open `http://127.0.0.1:4173/` on the same
Windows host. Stop it with Ctrl+C after use. Generated artifacts, audit data,
notice snapshots, website downloads and private samples remain ignored by Git.
The packaging tool's `--publishable` option still refuses; normal packaging
produces the verified files selected for the separately managed public beta.

## Android key, coexistence and updates

The private PKCS12 key lives outside the workspace in the owner's local signing
directory. Its random password is stored in a Windows-user DPAPI-protected
credential. The build script supplies secrets through temporary environment
variables and removes them afterwards. Release tasks fail without all secrets;
there is no debug-signing fallback. The public certificate DER/fingerprint is
safe to distribute and is verified against the final APK by `verify-release.py`.

**Backup gate:** DPAPI is tied to the Windows user/machine; copying its credential
file alone is not a portable backup. Joe must save both the keystore and its
password in a personally controlled encrypted offline backup/password manager,
verify recovery on another secure environment, and record the public fingerprint.
Do not print the password into chat/logs or put signing material into a package,
repository or website. Losing this key prevents normal updates to this identity.

The former development app is `com.example.cross_amp`, signed with a debug key.
The new production app is a separate sandbox and can coexist. Do not uninstall
the old app or clear its data. Export its M3U/PLS list first and retain originals;
import/reselect media, skins, preset folders and textures through SAF in the new
app. Exported playlists can expose private paths/URLs. SAF permissions and copied
media do not transfer with JSON alone. Verify bytes, queue order, EQ/preferences,
selected skin/preset and missing-source feedback; keep the old install until Joe
accepts the new one. Full automatic sandbox migration is not implemented.

```powershell
adb devices -l
# Install new identity alongside development app, without clearing data:
adb install -r <verified-production-apk>
# Later upgrade uses the SAME key/applicationId and a higher versionCode:
.\tools\build-android-release.ps1 -BuildNumber 5
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

The second command produces a new test artifact; verify and record its hash and
signature separately. The completed code2→code4 phone trial is documented in
[release validation](release-validation.md#final-no-pvr-candidate-and-phone-trials--2026-10-25).
For rollback, Android normally rejects a lower versionCode. Prefer a
fix built with a higher versionCode and the same key; no automatic uninstall or
data-clearing rollback is provided. [Android signing](https://developer.android.com/studio/publish/app-signing).

## Windows installation and retained data

The NSIS installer writes to the current user's Programs directory, creates
Start-menu shortcuts and HKCU uninstall registration. Uninstall removes explicit
shipped paths and empty directories, retaining saved application data/imports and
unrelated files. Existing legacy `%APPDATA%/com.example/cross_amp` state remains
the support root when the new root has no `player.json`; this avoids breaking
absolute managed-import paths. The portable ZIP defaults to the user's app-support
storage. Windows may select a separate profile using
`cross_amp.exe "--data-dir=C:\absolute\CrossAmp-profile"`; invalid or duplicate
options fail startup without falling back to existing user data. The installer
trial uses this explicit profile and verifies an actual app-generated save.
The ZIP is a complete portable binary package, not a promise of self-contained
preferences. Close CrossAmp before reinstall/update.

```powershell
# Isolated local package trial; refuses an existing registered installation:
.\tools\test-windows-package.ps1
# Manual installation uses the verified installer from the release manifest.
# Keep existing data and compare queue/skin/EQ before and after an update.
```

The current Windows packages are unsigned. The local trial does not establish
SmartScreen reputation or represent a clean machine. Never use instructions that
bypass Windows security warnings. Certificate purchase/provider selection is a
separate Joe decision; no certificate was bought.

## Public downloads and hosting

The HU/EN presentation and download website is live on Netlify at
[crossamp.vargajoe.eu](https://crossamp.vargajoe.eu/). Its five package links open
MEGA; the checksum file is also enabled. The public set includes the Windows
installer, portable ZIP, Android APK, matching source companion and notices.
The release manifest records the verified local filenames, byte counts and
SHA-256 values; compare the downloaded bytes against those values.

The site publishes only the reviewed static website and release metadata.
The private repository, signing material and sample directory are excluded.
Local-download builds serve only manifest-listed, checksum-verified files;
external-download builds use the reviewed URLs. Missing/invalid release metadata
disables downloads. See [website operations](../website/README.md).
A private GitHub release is not an anonymous public download route; no token is
embedded in the client. [GitHub releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases).

The primary address is `crossamp.vargajoe.eu`; `crossamp.vargajoe.hu` redirects
to it while retaining path and query. Both names use Cloudflare CNAME records
pointing to the existing Netlify site, with Netlify-managed HTTPS. The optional
build-time routing settings generate the host rules; see [website operations](../website/README.md).
Existing DNS caches can temporarily retain the former `.eu` nameservers; the
original https://crossamp.netlify.app/ address remains available during propagation.

Keep versioned artifact names immutable and source/notices accessible alongside
the corresponding binary for the required availability period. New or changed
download routes require fresh anonymous HTTPS download/hash checks. Keep the
current release metadata fresh and describe host/support data in the
[privacy notice](privacy.md). No analytics, account, cookie, upload, payment or
donation subsystem was added.

## Regression checklist and remaining validation

The [release ledger](release-validation.md) records checks already passed for
rc.2+4. This checklist guides future changes and wider validation; clean-machine,
actual 16KiB-device and broader reliability trials remain unrun. The optional
[five-minute beta check](beta-testing.md) gives peers a smaller starting point.

1. Start ordinary final packages: no autoplay; saved queue/EQ/skin/imports return.
2. Original base/Bento `.wsz`: main/EQ/playlist, text, sliders and buttons work;
   capture paired Windows/phone visuals and hash the unchanged inputs.
3. Play/Pause/Stop/seek/Next/Previous; use mixed local/remote list on Android:
   remote entries explain unavailability and local traversal continues.
4. Ordinary, active warp/composite and external-texture presets render changing
   images from fresh native decoded post-EQ/mix PCM; shader errors remain visible.
5. Android SAF, rotation, landscape main/visualizer routes, fullscreen/system Back,
   background/lock/notification/media controls, focus interruption/headphone loss
   and pending Play cancellation preserve one owner and expected position.
6. Reopen/hide/minimize: renderer/audio resources remain bounded; hidden view does
   not render. Run actual 16KiB device/emulator trial separately from file alignment.
7. Per-user/clean-machine install, Start-menu/icon, cross-version update and
   uninstall retain data; record actual Windows unsigned-package messages.
8. Desktop/mobile HU/EN site, keyboard focus, links, missing/corrupt artifact state;
   download full artifacts, verify SHA256, then install those exact bytes.
9. Rebuild and replace projectM with a user-modified interface-compatible library,
   real PCM/render on both platforms; reverify matching FFmpeg/source inventory
   after any shipped dependency changes.

## Repository audit history and visibility

The repository remains private. Current public distribution uses selected
binaries and matching source/notices on MEGA. The following paragraphs retain
the earlier repository-publication audit context.

Joe requested a dedicated Git cleanup session after the local website handoff,
before making the repository or a complete release-source snapshot public.
The [cleanup session packet](repository-cleanup-session-hu.md) defines the work:
all documentation, sensitive content in the intended public Git history and
GitHub surfaces, tracked trash/temp files, and justified structural improvements.
Findings must form a redacted, actionable list before removal. Preserve required
generated sources, private ignored evidence, user data and existing release files.
History rewriting, ref deletion and repository visibility changes are separate
decisions after the concrete findings; normal author metadata is not a cleanup
target. The [redacted cleanup report](repository-cleanup.md) records the completed
documentation/hygiene work, scan scope and classifications. Historical machine
paths remain visible in old commits/PR7; cleanup does not authorize history
rewriting or establish unrestricted publication clearance. The user's
2026-10-13 instruction kept that cleanup on its then-existing PR13 and branch.

SourceForge expects accessible source and a valid open-source license; that
requirement does not itself specify publication of the entire existing private
development history. A reviewed complete source snapshot is another route to
evaluate after cleanup. [SourceForge requirements](https://sourceforge.net/p/forge/documentation/userfaq/).
GitHub publication also exposes Actions history and logs, so the audit includes
those surfaces and downloadable artifacts.
[GitHub visibility effects](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility).

## Release branch and withdrawal

`main` is the release branch; `develop` holds ongoing work. Promotion and tagging
are explicit maintainer actions. The public beta's native packages keep their
recorded build receipts and hashes; a documentation/site update does not rebuild
or requalify them. Any replacement native build needs fresh matching source,
notices, signatures/hashes and proportionate package/device checks. Repository
publication remains a separate decision from the live binary/source downloads.

For a faulty release: disable/remove its current download advertisement, retain
the immutable required source/notices, publish a clear known-issue notice and
offer the last qualified version where safe. Windows users close the app and
restore the qualified complete package while retaining app data; Android receives
a corrective higher-versionCode build with the same key. Diagnose using explicitly
provided logs; never collect or publish private media automatically.
