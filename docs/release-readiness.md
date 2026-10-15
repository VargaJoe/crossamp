# CrossAmp first release preparation

**Qualification: partial local preparation, version 0.1.0-rc.1+3. Publication blocked.**
The Windows x64 / Android ARM64 artifacts are release candidates for testing;
their existence, signatures and checksums do not complete device or licence gates.
CrossAmp is an independent hobby project, with the original MIT licence. The
first release will be free. Later payment/support models require a new decision.

Accepted brand: **CrossAmp — Klasszikus lejátszóélmény, új platformokon.**
English: **Classic player feel, new platforms.** The original Signal gate mark is
used on app-owned surfaces and platform icons; imported skin artwork stays intact.
See [brand guide](../assets/branding/brand-guide.md) and
[brand rights](../assets/branding/rights-registry.md).

## Gates and evidence

| Gate | Current qualification | Required next proof |
|---|---|---|
| Foundation | PR12 merged into develop at `375beebc01058831cc6d06916cdbcfcc1cd66a5d` | No automatic main promotion |
| Android identity | `app.crossamp.player`, min API29, ARM64/GLES3; bounded same-key v1→v2 phone upgrade retained queue/EQ/repeat/preset | VersionCode3 corrects legal-route system Back; final v3 device trial pending while phone is disconnected |
| Original skins/presets | Historical tested Android/API33/4KiB pair/preset proof; production v2 base controls/fullscreen are separately bounded | Final artifact, paired base/Bento controls and ordinary/warp/composite/texture rendering with fresh PCM |
| Android remote sources | Unavailable; rows preserved, local traversal supported | Separate scoped Android remote implementation if later desired |
| Android alignment | Native build/ZIP/ELF checks are independent gates | Real 16KiB runtime still required |
| Windows package | Per-user installer and complete portable ZIP | Clean machine/user, real controls, cross-version update and observed unsigned warnings |
| projectM LGPL | Exact v3 companion rebuilt fresh; modified DLL loaded in ordinary Windows app and received fresh native PCM | Visible/changing preset output with normal replacement, Android user-modified library install/render; each changed companion needs fresh qualification |
| FFmpeg GPL | Exact bundled binary/build identified | Complete matching source, all static dependencies and rebuild route |
| Other dependencies | SPDX, copied full texts, MPL source archives and staged CRT hashes | Resolve runtime legal blockers and confirm VS CRT redistribution entitlement/terms |
| Branding | Signal gate/CrossAmp approved | Name/logo legal clearance before publication; search is not clearance |
| Web | Local HU/EN build with verified downloads | Joe chooses hosting/domain/support; anonymous HTTPS production download |
| Repository publication | Documentation/hygiene cleanup and reachable-history/GitHub audit on existing PR13 | Review the redacted findings and residual historical paths; choose the public-source route and separately authorize publication |
| Reliability | Long-playback milestone remains deferred | Joe accepts compatibility first, then agrees measured release reliability scope |

The release manifest, audit and verification reports are generated under
`build/release-readiness/`; the exact artifact list is in
`build/release-readiness/release-manifest.json`. Build receipts bind the reviewed
application source, normal `lib/main.dart` entrypoint, generated notice assets and
actual binaries. Packaging refuses a changed receipt. Staging starts in a new
directory and excludes stale projectM material before adding the pinned bundle.

## Rebuild and package from the repository root

Pinned local toolchain: Flutter3.32.1 / Dart3.8.1, Rust1.96.0, FRB2.12.0,
Android NDK27.0.12077973, CMake3.22.1, AGP8.7.3, Gradle8.12, API29 minimum,
projectM4.1.8 `4967dc003e5206d7df3ff447287f7609c47d2343` with strict-shaders-v4,
Gyan FFmpeg7.1.1 essentials GPLv3, NSIS3.13. NSIS's official archive hash is
verified by [setup-release-tools](../tools/setup-release-tools.ps1). No dependency
upgrade was needed. Windows requires the installed VS2022 release REDIST files;
only app-local release CRT DLLs are copied, subject to confirmation of applicable
Visual Studio entitlement and the
[Microsoft redistribution terms](https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files).

```powershell
# One-time backend prerequisites, with pinned source/hash checks:
flutter pub get --offline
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
`--publishable` deliberately refuses the present partial state.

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
.\tools\build-android-release.ps1 -BuildNumber 3
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

The second command produces a new test artifact; verify and record its hash and
signature separately. These commands are instructions, not completed phone
evidence. For rollback, Android normally rejects a lower versionCode. Prefer a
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

## Download and hosting decision

Joe clarified that the current work is the local HU/EN presentation and download
website. Hosting selection is deferred until publication. Only free options are
in scope; paid hosting is excluded. The prepared installer shortcut, installation
and update guide, candidate changelog and relative download routes require no
provider registration or configuration.

The local website serves only manifest-listed, checksum-verified artifacts and
notices/source supplements, never the private repository or sample directory.
Missing/invalid files disable downloads. See [website operations](../website/README.md).
A private GitHub release is not an anonymous public download route; no token is
embedded in the client. [GitHub releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases).

**No hosting provider is selected. Joe explicitly requires discussion before any
service registration, account linking, upload, deployment or purchase.** The
following are options, not implementation instructions. The local website and
candidate files remain provider-independent.

| Option | First-release fit | Tradeoff to discuss |
|---|---|---|
| Netlify Free site + GitHub Releases downloads | Static HU/EN page; versioned binaries, matching source/notices and checksums in release assets | Anonymous downloads require a public distribution repository; the current private repository stays private unless Joe separately changes that decision |
| Netlify Free site + itch.io downloads | Dedicated app page with Windows/APK/source files; `No payments` keeps every file free | Extra download-page step and creator upload limits; source/notices retention must be planned |
| Netlify Free for site and all files | Few services to manage | Binary downloads consume the same limited traffic credits as the site |
| Cloudflare Pages + separate artifact storage | Another static-site/storage option | Extra storage/routing setup; no account or route is configured |

Official documentation checked on 2026-10-12: new Netlify Free credit plans have
300 credits/month with a hard limit; bandwidth costs 20 credits/GB, requests
2 credits/10,000, and production deployments 15 credits each. Exhausting the
shared balance pauses the team's web projects. Earlier accounts may have legacy
plans. Keeping binaries on a separate host can reduce Netlify delivery usage;
it does not remove the website's own limits.
[Netlify plans](https://docs.netlify.com/manage/accounts-and-billing/billing/billing-for-credit-based-plans/credit-based-pricing-plans/),
[credit use and pauses](https://docs.netlify.com/manage/accounts-and-billing/billing/billing-for-credit-based-plans/how-credits-work/).

GitHub documents a file limit below 2 GiB with no total release-size or bandwidth
limit. Itch.io provides free upload/page hosting, supports tools on any platform,
and permits a `No payments` setting. These are possible download hosts, not
approval to create a public repository, account or release.
[GitHub release quotas](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases),
[itch.io hosting](https://itch.io/docs/creators/faq),
[itch.io no-payments pricing](https://itch.io/docs/creators/pricing).

The current manifest uses same-origin `downloads/` paths. Any separate host needs
a reviewed URL or redirect design and fresh anonymous HTTPS download/hash checks.
Do not upload the local ZIP unchanged and assume it works with that topology.
The Windows/APK files exceed Pages' 25 MiB single-file limit; that alternative
would need separate storage. [Pages limits](https://developers.cloudflare.com/pages/platform/limits/).
Domain, provider and public support channel remain Joe's choices; none was bought
or bound. Payment/donation models remain deferred.

Production must use HTTPS, immutable versioned artifact filenames, accurate
Content-Length/Content-Type, long cache for immutable artifacts and short/no cache
for the current release manifest. Source/notices must remain accessible alongside
the corresponding binary for its required availability period. Web-host logs and
support data must be described after provider/contact selection. No analytics,
account, cookie, upload, payment or donation subsystem was added.

## Final manual acceptance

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
   not render. Run actual16KiB device/emulator trial separately from file alignment.
7. Per-user/clean-machine install, Start-menu/icon, cross-version update and
   uninstall retain data; record actual Windows unsigned-package messages.
8. Desktop/mobile HU/EN site, keyboard focus, links, missing/corrupt artifact state;
   download full artifacts, verify SHA256, then install those exact bytes.
9. Rebuild and replace projectM with a user-modified interface-compatible library,
   real PCM/render on both platforms; resolve complete FFmpeg/legal inventory.

## Repository cleanup before public distribution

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
2026-10-13 instruction keeps this work on the existing PR13 and branch.

SourceForge expects accessible source and a valid open-source license; that
requirement does not itself specify publication of the entire existing private
development history. A reviewed complete source snapshot is another route to
evaluate after cleanup. [SourceForge requirements](https://sourceforge.net/p/forge/documentation/userfaq/).
GitHub publication also exposes Actions history and logs, so the audit includes
those surfaces and downloadable artifacts.
[GitHub visibility effects](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility).

## Promotion, publication and withdrawal

Joe reviews/merges the develop PR, accepts remaining compatibility/reliability and
legal gates, then promotes develop to main himself. Rebuild from that approved
commit, reverify signatures/hashes/full packages/device evidence and the manifest.
Only after hosting/domain/support decisions and explicit publication authorization
upload the selected binary, notices and complete corresponding source. Repository
visibility remains private through cleanup. Joe then chooses the audited public
repository or a complete clean source-release route, and separately authorizes
its publication. Required component source remains a release gate either way.

For a faulty release: disable/remove its current download advertisement, retain
the immutable required source/notices, publish a clear known-issue notice and
offer the last qualified version where safe. Windows users close the app and
restore the qualified complete package while retaining app data; Android receives
a corrective higher-versionCode build with the same key. Diagnose using explicitly
provided logs; never collect or publish private media automatically.
