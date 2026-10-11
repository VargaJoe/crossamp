# Release preparation validation ledger

This ledger records the bounded local release preparation for 0.1.0-rc.1+2. Exact
artifacts, sizes, SHA256 and production certificate are generated in
`build/release-readiness/release-manifest.json` and `verification.json`. It is
not a public-release approval. See [all open gates](release-readiness.md).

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

- The physical moto g72/Android13/API33/4KiB original-skin/PCM/preset/navigation
  evidence in [phone proof](android-phone-proof.md) is historical and belongs to
  its named older APKs. It does not validate the production ID/key or this APK.
- The production versionCode1 APK was signature-verified and installed with
  `adb install -r` on the real moto g72, alongside the old development package.
  Launch returned OK, but the phone was locked/AOD; the guarded collector refused
  captures. The user then unlocked the phone; guarded own-app checks are in
  progress, awaiting manual selection of the isolated test WAV in Android SAF.
  Final versionCode2 controls,
  first→second-version preserved-state upgrade, SAF migration, interruptions,
  lifecycle and real16KiB execution remain unrun. No phone app was uninstalled or
  cleared; the old application state was preserved.
- Windows skin/control smoke uses the retained private original base/Bento files;
  it is a test-entrypoint integration check, not manual operation of the final
  normal package. Normal package startup/close/installer is separately exercised.
- Same-version reinstall is not cross-version upgrade, and a sanitized PATH is
  not a clean Windows machine. Unsigned-package SmartScreen messages and clean
  account/machine controls require a separate observed trial.
- Source/notice packages are labelled **partial**. Isolated modified Windows DLL
  rendering passed; final app/Android replacement and complete FFmpeg source
  remain publication gates.
- Short native integration runs do not complete the deferred long-playback plan.

## Recorded local results

Application build commit: `feccacaa4e3a97345d2501febf25275bf07a4b36`.
Packaging recipe commit: `37938db` (the manifest records the full SHA).
Later documentation commits do not change these built application inputs.

| Check | Observed result | Ignored evidence |
|---|---|---|
| Flutter analysis/full tests | Clean analysis; 436 tests passed | `build/release-readiness/full-tests.log` |
| Rust | 114 passed, 19 deliberately ignored | Same full test log |
| Strict native parser/random sampler/noise/Boolean casts | Passed | `build/release-readiness/parser-tests.log` |
| New Windows data profile | Two targeted tests passed; targeted analysis clean; root-relative/duplicate/invalid options fail closed | `test/app_storage_test.dart` |
| Android JVM release tests | 6 passed, 0 failures/errors, ARM64/offline | `build/release-readiness/android-unit-tests-final.log`, `build/app/test-results/testReleaseUnitTest/` |
| Signing fail-closed | Missing production configuration rejects release; no debug fallback | Gradle dry-run evidence |
| Brand exports | 29 exports verified; 7 ICO sizes and matching adaptive/monochrome geometry | Brand export verification |
| Original Windows base/Bento pair | Main/EQ/playlist/native EQ smoke passed; both original archives unchanged | `build/release-readiness/original-skin-pair.log` |
| Windows foundation | One run passed; 1,000 files in 2,194 ms, shutdown 186 ms; ordinary app restored | `build/release-readiness/foundation-smoke.log` |
| Native community integration | Decoded PCM, changing frames, shader/error/hidden-view paths and persisted restart passed | `build/community-validation/` and community runner log |
| Community runner teardown | Initial final guard falsely counted an exited process whose handle was retained; fix committed; complete runner was not rerun after that fix | `f60cb08`; final ordinary build succeeded |
| Isolated modified projectM DLL | Latest recipe repeat: 152 frames, 85,824 real FFmpeg-decoded PCM frames, 9 framebuffer hashes, clean exit; defaults 30→37 s and compatible setter 42 s | `build/release-readiness/user-library-proof/proof-summary.json` |
| Source recipe output guards | Six actual lexical/descendant junction and parent-alias rejection cases passed; sentinel unchanged | `build/release-readiness/guard-tests/` |
| Ordinary final builds | Windows `lib/main.dart` and production ARM64 APK completed; source/notices/output file hashes frozen | `build/release-readiness/final-ordinary-build.log`, `build-receipt.json` |
| Offline inventory | 344 components, 20 raw artifacts, 87 assets; full generated Flutter notices read after URI-encoded filename fix | `build/release-readiness/audit/` |
| Final packages | All five byte counts/SHA-256, ZIP CRC/hygiene, production APK identity/signature/ARM64 and ZIP/ELF alignment checks passed | `build/release-readiness/verification.json` |
| Complete browser downloads | All five visible download links produced complete files whose bytes/SHA-256 match the manifest | `build/release-readiness/browser-downloads/verification.json` |
| Per-user Windows install | Locally built, download-identical installer: normal startup/cooperative close, same-version reinstall and uninstall passed; explicit test profile queue/source, EQ, volume, panels, WAV hash and unrelated sentinel retained | `build/release-readiness/windows-install-test.json`, `.log` |
| Windows downloaded-file launch | Did not reach installation; owned waiting trial stopped before any install registration. Local built copy then exercised; no SmartScreen acceptance claimed | `build/release-readiness/browser-downloads/installer-start-incomplete.log` |
| Website ZIP | Exact 31-file static allowlist and all five embedded downloads verified; 213 translations and 18 malformed-manifest cases passed | `build/release-readiness/website-package.json`, `website-package.log` |
| Website UI | HU/EN, desktop/390 px mobile, menu closes on navigation, keyboard checksum expansion, privacy and real renderer gallery checked; no mobile horizontal overflow | `build/release-readiness/website-*-final.jpg`, `website-gallery-hu.jpg` |
| Phone capture boundary | 11 own/other-app/picker/dialog/missing/ambiguous/lock cases passed; guard reads only window focus/lock state, without full activity listing | `tests/collect-android-phone-proof-guard-test.ps1` |
| Public gate | `python tools/package_release.py --publishable` correctly refused this partial candidate | `build/release-readiness/publication-gate.log` |

The raw Windows Release tree retains old generated projectM source material.
Packaging excludes that tree and supplies a freshly verified current 4.1.8 source
bundle instead. The audit's raw-tree warning does not describe the final staged
companion. SOIL2 provenance, normal/Android replacement and FFmpeg source still
require review; staged CRT redistribution terms/entitlement remain separate.

## Frozen local artifacts

These are local candidate files, not a public release. The source companion and
notices retain their partial qualification while the remaining source/legal
and device gates are open. Sizes are exact bytes; hashes cover complete files.

| Artifact | Bytes | SHA-256 |
|---|---:|---|
| [Windows x64 portable ZIP](../build/release-readiness/artifacts/319c97c097194a9e9b8c3a648f67659c/CrossAmp-0.1.0-rc.1-windows-x64-portable.zip) | 51,735,590 | `9f2482bb27dac74b440ec0f50f40711c821c44bdedd30d8ad242a55746e6f45f` |
| [Windows x64 installer](../build/release-readiness/artifacts/319c97c097194a9e9b8c3a648f67659c/CrossAmp-0.1.0-rc.1-windows-x64-setup.exe) | 37,843,320 | `bfe0ee02ac2e0de9da731517400a1d2b73539d32dd91df2f7e3c0dd4669097d5` |
| [Android ARM64 APK](../build/release-readiness/artifacts/319c97c097194a9e9b8c3a648f67659c/CrossAmp-0.1.0-rc.1-android-arm64.apk) | 27,388,011 | `b01b422deba61a2d41eac9240da72a9a34fddb9d6b9948c9d2a6aa4ce0b49154` |
| [Partial source companion](../build/release-readiness/artifacts/319c97c097194a9e9b8c3a648f67659c/CrossAmp-0.1.0-rc.1-source-companion-partial.zip) | 22,331,665 | `990007590fdee8cdbfdf225c12e830cce9afbbbcdc07d3d648471d57f35d50b2` |
| [Third-party notices](../build/release-readiness/artifacts/319c97c097194a9e9b8c3a648f67659c/CrossAmp-0.1.0-rc.1-third-party-notices.zip) | 1,780,484 | `071584a46460b4a0319fe8ffbb3bf2cbc34f56921591d32f801b6b7c884d90e1` |
| [Complete local website ZIP](../build/release-readiness/CrossAmp-0.1.0-rc.1-website-local.zip) | 123,770,655 | `a1ee8b0dd5ecf8b021e03fa86ddd5f1b578012d8a39a25720cfc9727b053587d` |

The final APK is `app.crossamp.player`, versionName `0.1.0-rc.1`, versionCode `2`.
Its verified public certificate SHA-256 is
`8d80ff079e83642d71b33ada935ac3c96893f05c139a89e9f3e726880e04e0d6`.
Windows files are unsigned. These exact hashes do not qualify other rebuilds.

## Review and manual trial

Use branch `feature/release-readiness`; the application and packaging commits
above identify the frozen inputs. From the canonical repository root:

```powershell
python tools/verify-release.py
.\tests\collect-android-phone-proof-guard-test.ps1
node website/preview.mjs 4173
```

Open `http://127.0.0.1:4173/`, switch HU/EN, open each SHA-256 detail and download
the files. Compare with this table. Stop the foreground preview with Ctrl+C.
The website ZIP contains a complete static site and these same five downloads;
hosting must accommodate the package sizes and preserve the relative URLs.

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
