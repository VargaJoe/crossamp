# CrossAmp 0.1.0-rc.6+21

The Windows x64, Android ARM64 and experimental Debian 12 amd64 builds
share application revision `ca1ca2c23e5201c94a51a1311e432b8b812a7e35`.
The website records are generated after the application build. The matching
`CrossAmp-source.zip` contains the revision in `SOURCE_REVISION`.

## Install and test

Choose a package on the [release page](https://github.com/VargaJoe/crossamp/releases/tag/v0.1.0-rc.6)
and compare its SHA-256 with `SHA256SUMS.txt`. The Windows installer and
portable application are unsigned. The Android package uses version code 21.
For the [experimental Linux build](public-source.md#linux-beta), run this
command in the download directory on Debian 12 amd64.

```bash
sudo apt install ./CrossAmp-0.1.0-rc.6-linux-amd64.deb
```

Follow the [beta checklist](beta-testing.md). Check the English menus when
adding tracks, opening System logs and searching for visualization presets.
On a narrow phone, increase the text size and check that the interval and
frame rate selectors stay usable. Existing folders and user media keep
their original names.

## Reproduce the packages

Use the application revision above and the [build guide](public-source.md).
In a clean Windows checkout with the offline prerequisites and the existing
Android release credentials, run each command only after the previous one
succeeds.

```powershell
./tools/build-release.ps1 -BuildNumber 21
python -B tools/package_release.py
python -B tools/verify-release.py
./tools/test-windows-package.ps1
python -B tools/export_public_source.py
python -B tools/export_public_source.py --verify build/public-source/CrossAmp-source.zip
python -B tools/prepare_beta_release.py --output build/beta-rc6/base-files
```

Use the same source archive on Linux. Run `bash tools/linux/build.sh`, then
`bash tools/linux/package-deb.sh --experimental-release`. Install the result
in a fresh test environment. Check the source revision, runtime dependencies
and notices, then run `CROSSAMP_SMOKE_PICKERS=1 bash tools/linux/smoke.sh /usr/bin/crossamp`.
Package the Linux dependency materials separately.

The final checksum list covers seven files. These are the four application
downloads, the source ZIP and the two platform-specific dependency archives.
See the [download manifest](../website/releases/0.1.0-rc.6.json),
[dependency metadata](../website/dependency-materials.json) and
[website verification steps](../website/README.md).
