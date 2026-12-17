# Second beta: 0.1.0-rc.3+16

This is the release-preparation record for the second public beta. The last
published beta remains rc.2 until the owner completes the release merges and
the new GitHub prerelease is published. MEGA uploads and the Netlify update are
performed by the owner. CrossAmp application source stays private.

## Source and merges

The candidate starts from develop `195bb8b` after PR37. It includes the branded
player, Android HTTP/ICY/HLS, Radio center, persistent media library, collection
tools, system controls, device link, seek/focus/title fixes and karaoke/LRCLIB.
Karaoke follows main playback; its stage has optional fullscreen transport and
settings no longer duplicates the main player.

Preserve the existing sequence: release-preparation feature PR → **squash into
develop** → develop promotion PR → **normal merge into main**. The owner retains
both merges. Publish/tag from the resulting main only after confirming its
application inputs match the frozen build receipt. Do not tag the unmerged
feature branch or publish application-source companions.

## Build and public file selection

```powershell
flutter test --no-pub --concurrency=1 --timeout 2m
dart analyze lib test tool
python -B -m unittest discover -s tests -p test_dependency_materials.py -v
./tools/build-release.ps1 -BuildNumber 16
python -B tools/package_release.py
python -B tools/verify-release.py
python -B tools/prepare_beta_release.py --output build/beta-rc3-20261105/mega-files
```

Builds use the ordinary `lib/main.dart` entry, locked dependencies and the existing
Android production signing key. The public selector requires qualified source
evidence, an unchanged package inventory and signature/alignment verification.
Its dependency-only archive uses the exact newly assembled private source
companion hash; default rc.2 inputs and outputs remain immutable.

Upload exactly these five files from the public selector's output:

| File | Purpose |
|---|---|
| `CrossAmp-0.1.0-rc.3-windows-x64-portable.zip` | Extract the whole package, then run `cross_amp.exe` |
| `CrossAmp-0.1.0-rc.3-windows-x64-setup.exe` | Per-user Windows installer |
| `CrossAmp-0.1.0-rc.3-android-arm64.apk` | Production-signed Android build 16; update without uninstalling |
| `CrossAmp-0.1.0-rc.3-dependency-materials.zip` | Required third-party sources/notices/replacement materials; app source excluded |
| `SHA256SUMS.txt` | SHA-256 for the four files above |

Keep old versioned packages available with their matching dependency materials.
Do not upload the complete internal artifacts folder, `website/public/downloads`,
`*-source-companion.zip`, or the internal aggregate notices ZIP. Fresh file sizes,
hashes, exact local paths and build-source binding belong to the ignored public
selection receipt beside `mega-files/`.

## Netlify changes after upload and main promotion

Use the existing CrossAmp project. Production branch stays `main`; the base
directory is the repository root. Set the build command to:

```text
node website/build.mjs --external-downloads --manifest website/releases/0.1.0-rc.3.json
```

Publish directory stays **`website/dist-external`**. Publish only that generated
directory. The older `website/dist-netlify` output is obsolete.

Set these **production build** variables to the complete public MEGA file links,
including each link's decryption fragment:

| Variable | New file |
|---|---|
| `CROSSAMP_DOWNLOAD_WINDOWS_PORTABLE_URL` | portable ZIP |
| `CROSSAMP_DOWNLOAD_WINDOWS_SETUP_URL` | installer EXE |
| `CROSSAMP_DOWNLOAD_ANDROID_APK_URL` | APK |
| `CROSSAMP_DEPENDENCY_MATERIALS_URL` | dependency-only ZIP |

The dependency ZIP is external for this release; its new size/hash is pinned in
`website/dependency-materials.json`. The new archive need not be added to Git.
Do not reuse the legacy `CROSSAMP_DOWNLOAD_SOURCE_URL` for application source.
The checksum file remains beside the MEGA packages; individual expected hashes
are also embedded in the three application download cards.

Preserve the current canonical URL, HU/EN routing, domain/certificate settings
and plan. Changes take effect only after a new deliberate build/deploy. If builds
are stopped, enable them only for that operation; if publication is locked,
publish the reviewed **new** production deploy, then return to stopped builds
and locked publication. Do not switch on ongoing automatic builds.

After publishing, check EU English and HU Hungarian pages, version/build label,
the three application buttons and the legal dependency link. Download uploaded
MEGA files anonymously and compare their actual SHA-256 values with the new
checksum file. Local file validation alone does not verify remote payloads.

## Qualification limits

The fresh full Flutter suite passed **847 tests**, Dart analysis was clean and
**14 release-tool regression tests** passed. Final inventory has **336 components
and zero source blockers**; production APK/version16, signature, ARM64/16KiB,
Windows CRT, hashes and archive hygiene passed. The new dependency-only ZIP
passed all selected hashes, recursive inspection of 17 archives and independent
offline preparation of all 666 pinned projectM source files with network access
disabled. This was preparation, not a new native dependency compilation.

Website checks passed 12 generated pages/729 localized elements, 33 rejected
unsafe-manifest cases, 164 routing cases and three application download controls.
External-build validation used explicit example.org fixture links; those local
outputs are not a production deploy package. The owner must set the real new
MEGA links before building on Netlify. No new browser visual QA is claimed.

Recent real Windows stage-button and data-preserving phone v14→v15
proofs belong to their exact earlier source/artifact receipts; they are not an
rc.3/build16 phone listening test. Windows packages remain unsigned. Clean
Windows, additional Android devices, actual 16KiB-device execution, extended
reliability and speaker/projector latency remain unrun unless separately proven.
