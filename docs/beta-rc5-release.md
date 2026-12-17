# CrossAmp 0.1.0-rc.5+20

Use the [beta checklist](beta-testing.md) to check local playback,
playlists, the equalizer, skins and visualizations on Windows x64 or
Android ARM64. On Android, open Settings and use the navigation bar
to return to the player during playback.

## Build and verify

The application and exported source use revision
`b50496859a6b0807ac49d1f752949962bb7c8a51`. The website records are
generated after the binary build. Use a clean checkout of that revision
with the qualified offline dependencies and the existing Android release
key. Use `-KeyDirectory` if it is outside the default location.

```powershell
./tools/build-release.ps1 -BuildNumber 20
python -B tools/package_release.py
python -B tools/verify-release.py
python -B tools/export_public_source.py
python -B tools/export_public_source.py --verify build/public-source/CrossAmp-source.zip
python -B tools/prepare_beta_release.py --output build/beta-rc5/github-files
```

Stop at the first failure. Confirm that the package ID and signing
certificate match the previous Android release. Use the reviewed website
revision and its [build instructions](../website/README.md) to verify
the [application manifest](../website/releases/0.1.0-rc.5.json) and
[dependency archive](../website/dependency-materials.json).

Only the six files in `github-files` belong on GitHub Releases. Check
the installer, portable ZIP, APK, source ZIP and dependency materials
against `SHA256SUMS.txt` after downloading them anonymously. Keep the
build receipts, private source companion and signing files out of uploads.
A package verification does not establish physical device acceptance.
