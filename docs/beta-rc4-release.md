# CrossAmp 0.1.0-rc.4+19

This beta includes Android navigation across the player and settings,
updated ZIP support and the first MPL 2.0 CrossAmp source package.
The [rc.3 record](beta-rc3-release.md) applies to the older beta.

The application build used commit `168898047379a04ab5a7c38717ee6315173a086b`.
The website manifest and hosting configuration were added after packaging.
See the [application and source hashes](../website/releases/0.1.0-rc.4.json)
and [dependency archive metadata](../website/dependency-materials.json).

## Prepare the packages

Build from committed inputs before freezing the website manifest. Use the
existing Android production key. A missing key or a changed certificate
blocks the update. The build accepts an optional `-KeyDirectory` argument
for an existing key stored outside the checkout.

```powershell
dart analyze lib test tool
flutter test --no-pub --concurrency=1 --timeout 2m
python -B -m unittest discover -s tests -p 'test_*.py'
./tools/build-release.ps1 -BuildNumber 19
python -B tools/package_release.py
python -B tools/verify-release.py
python -B tools/export_public_source.py
python -B tools/export_public_source.py --verify build/public-source/CrossAmp-source.zip
python -B tools/prepare_beta_release.py --output build/beta-rc4/github-files
python -B tools/package_website.py --external-downloads --manifest website/releases/0.1.0-rc.4.json
```

Stop on any failure. The selector preserves earlier outputs and refuses
to regenerate a version with a frozen website manifest. The build receipt
and `SOURCE_REVISION` identify the application commit. Before tagging,
compare the release branch with this commit for all build inputs and
all paths in `tools/public-source-files.txt`. A changed application or
export input needs a new build and verification.

## Publish in order

1. Review the release branch into `develop`. Fast-forward `main` from
   `develop`. Verify public repository access and the promoted commit.
2. Keep the current site live while publishing the GitHub prerelease
   `v0.1.0-rc.4` from the verified `main` commit. Attach exactly the six
   files in the selector output. Keep internal audit ZIPs, receipts and
   the signing directory private.
3. Check all six GitHub downloads without signing in. Compare sizes and
   SHA-256 values with the local selection receipt. Check the five entries
   in `SHA256SUMS.txt` against the downloaded files.
4. Publish only [the generated site](../website/README.md) using
   [netlify.toml](../netlify.toml). Verify both language roots, the
   three app downloads, source ZIP, checksums and dependency materials.
   Keep earlier releases and their corresponding materials available.

## Files attached to the prerelease

| File | Purpose |
|---|---|
| `CrossAmp-0.1.0-rc.4-windows-x64-setup.exe` | Per-user Windows installer |
| `CrossAmp-0.1.0-rc.4-windows-x64-portable.zip` | Extract the whole folder before launching |
| `CrossAmp-0.1.0-rc.4-android-arm64.apk` | Signed Android ARM64 update, version code 19 |
| `CrossAmp-source.zip` | Matching application sources and notices |
| `CrossAmp-0.1.0-rc.4-dependency-materials.zip` | Dependency sources, notices and replacement materials |
| `SHA256SUMS.txt` | SHA-256 checksums for the other five assets |

For device testing, update Android in place, confirm the library survives
and check navigation from Settings during playback. On Windows, check
portable playback and the installer in a clean user profile. Keep device,
listening and long-session test results separate from package checks.
