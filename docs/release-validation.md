# Release preparation validation ledger

This ledger records the bounded local release preparation for 0.1.0-rc.1. Exact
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
node website/build.mjs
node website/verify.mjs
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
- The host currently exposes no authorized ADB device. Production installation,
  first→second-version same-key upgrade, SAF data migration, interruptions,
  lifecycle and real16KiB execution remain unrun. No app was uninstalled or cleared.
- Windows skin/control smoke uses the retained private original base/Bento files;
  it is a test-entrypoint integration check, not manual operation of the final
  normal package. Normal package startup/close/installer is separately exercised.
- Same-version reinstall is not cross-version upgrade, and a sanitized PATH is
  not a clean Windows machine. Unsigned-package SmartScreen messages and clean
  account/machine controls require a separate observed trial.
- Source/notice packages are labelled **partial**. Exact FFmpeg complete source
  and user-modified projectM replacement rendering remain publication gates.
- Short native integration runs do not complete the deferred long-playback plan.

## Recorded local results

The final local result section is filled after frozen-source verification.
