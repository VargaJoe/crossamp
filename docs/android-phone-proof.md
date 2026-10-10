# Android original asset proof — local implementation handoff

The product is a Winamp clone: the same unchanged original skins and MilkDrop
presets must work across Windows and Android. This slice implements the Android
path and prepares physical acceptance. **The Motorola was unavailable; no
Android listening, touch, GPU/preset or lifecycle gate is passed.** Longer
playback stabilization remains deferred. See [Story11](stories/story11-android-mobile-port.md)
and the [roadmap](implementation-tasks.md).

## Build and qualification

Commands below start at the repository root. Requirements: Flutter/Dart, Java 17,
Rust `aarch64-linux-android`, Python 3.12+, Android SDK, NDK `27.0.12077973` and
CMake 3.22.1/Ninja. First prepare the pinned strict projectM source with the
existing Windows recipe; the Android helper verifies that cache offline.

```powershell
rustup target add aarch64-linux-android
.\tests\setup-visualization-backend.ps1
.\tests\setup-android-visualization-backend.ps1
.\tests\setup-android-visualization-backend.ps1 -CheckOnly
flutter build apk --release --target-platform android-arm64
```

Proportionate regression commands (the Windows scripts restore normal Release):

```powershell
flutter analyze
flutter test
cargo fmt --manifest-path native/Cargo.toml --all --check
cargo test --manifest-path native/Cargo.toml --workspace --locked
.\tests\run-release-smoke.ps1 -Runs 3
.\tests\run-community-visualization-smoke.ps1 -TimeoutSeconds 600
```

If OpenSSL/Python is outside PATH, pass its executable with `-OpenSsl`/`-Python`
to the community runner. Local paths belong in the command invocation, not Git.
Cargo.lock retains all existing version pins; Android adds only direct JNI/context
dependency references. The existing Flutter lockfile remains unchanged.

Output: `build/app/outputs/flutter-apk/app-release.apk`. This is a local test APK
using the existing debug signing configuration, not a store release. Minimum
API 29, ARM64 and GLES3 are build constraints; device compatibility is pending.
The Cargokit manifest path uses forward slashes. JNI initializes the application
NDK context before Rust/CPAL. The native `.so` files are packaged with the app.

Local validation on 2026-10-10: clean Flutter analysis; 399 passing Flutter tests
(13 focused mobile widget tests); 114 passing Windows-host Rust tests, 19 opt-in ignored;
clean Rust formatting; strict GLES/JNI build and receipt verification.
The integrated Rust/Flutter/Kotlin/CMake ARM64 Release APK builds successfully.
It is 26,636,500 bytes (25.4 MiB), minSdk 29/targetSdk 35, ARM64 only. APK SHA-256:
`a647894f9ea90fd786b4f93cc9ee8cfdec04a38b3460e251725d55fabbd4b22f`.
All six native libraries are packaged; JNI/PCM exports are present; 21 bundled
preset/texture/notice assets match source bytes. ZIP 16 KiB alignment verification
passes. Historical Windows counts are not Android evidence.

Fresh Windows regressions on this source: three Release foundation runs, 45
community checks and seven restart checks pass. Foundation checks exercise
playlist/EQ; community checks load original `base-2.91.wsz` and capture its modular
window frames. These checks do not replace manual control testing with two skins.
They cover decoded PCM, shader diagnostics, idle rendering, imports/removal,
local/remote playback and helper lifecycle. Normal Release was restored, started
successfully and exited cooperatively with code 0. These remain Windows results;
Bento and both skins on Motorola require the paired device run.

The fresh Windows preset qualification covers these exact files:

- Bundled: `101-per_frame.milk`, `110-per_pixel.milk`, `250-wavecode.milk`,
  `300-beatdetect-bassmidtreb.milk`, `CrossAmp - stereo aurora.milk`,
  `CrossAmp - audio chroma.milk`, `CrossAmp - texture lattice.milk` with
  `textures/crossamp_grid.png`: ready rendering with advancing decoded PCM.
- External: `Jc - Flow with the Go.milk`, `Martin - underwater cathedral.milk`,
  `Stahlregen - Treb Spectre PS2 nz+ gorgeous germinalth.milk`,
  `LuX_exi, Redi Jedi + Geiss - dual random textured tokamak b.milk`,
  `En D + Martin - Perfect Simple Spectrum .milk`,
  `En D - Wild Why At the Artist Development center.milk` with `ADC.JPG`:
  actual native pixel captures changed between rendered frames. File hashes and
  dependencies are pinned in [the external manifest](../tests/community-preset-examples.json).

After Flutter tests, use the build command above with its normal pub/tooling
regeneration. `--no-pub` can retain a generated development plugin registrant that
references integration_test while Release Gradle correctly excludes that plugin.
Do not edit the generated registrant or move test dependencies into production.

## Ownership and original panels

The Application retains one Flutter engine and Rust audio owner. Activity
recreation, focus/zoom, visualization/fullscreen and back navigation do not load
another track or reset position. Restored startup remains stopped. Exit saves
state and stops playback; reopening can use the retained engine without a second
owner. Process death starts a fresh stopped session.

Portrait composes original player/playlist and EQ when usable height permits;
short windows scroll panels. Player/visualizer is another composition. Landscape
fits the original player uniformly, with auxiliary focus routes still reachable.
SafeArea, actual constraints and system navigation/font scaling drive the host;
skin text retains its original source-pixel layout.

At 360 dp width a 275px main panel scales about 1.31× before insets. A 9px title
control is only about 11.8dp and a seek bar is about 13.1dp high. These are not
comfortable universal touch targets. No invisible hitboxes are enlarged into
neighbors. **Zoom player controls / Zoom equalizer controls / Zoom playlist
controls** open the same functional skin at 6×: the smallest 8px scrollbar is 48dp,
9px controls 54dp, transport 23×18px becomes 138×108dp. **Move view** separates panning
from slider operation; **Use skin controls**, **Fit entire panel** and **Reset
touch zoom** remain reachable. Actual physical touch/collision evidence is pending.

## Android files and playlists

System `ACTION_OPEN_DOCUMENT` and `ACTION_OPEN_DOCUMENT_TREE` provide URI streams.
`AndroidFileAccess` copies them unchanged into bounded application-owned import
directories, recording basename/bytes/SHA-256. Rust receives that managed path.
No direct filesystem path is invented for a `content://` document. Skin/preset/
texture source bytes are neither rewritten nor decoded/re-encoded during import.
No broad media/storage permission is requested.

Preset folder import preserves relative texture directories. To load a local
playlist, select a folder containing exactly one playlist at its root and all
relative audio entries within the selected tree. Missing local entries fail
before replacing the queue; existing absolute app-managed imports from this
installation remain valid for export/reimport. Export through the Android save picker uses absolute
managed local locators, so selecting the exported document again does not resolve
tracks against an unrelated copied folder. Such exports are installation-local;
they are not a portable media package or shared-access provider. Desktop exports
retain their existing relative paths. Native local audio is the Android scope;
the Windows FFmpeg remote subprocess is not bundled/qualified on Android.

## MilkDrop provenance and evidence

Android uses projectM 4.1.8 from upstream commit
`4967dc003e5206d7df3ff447287f7609c47d2343`, patched
`crossamp-strict-shaders-v4`. All 669 source files are compared with the pinned
archive plus checked patch. Source, presets and textures remain unchanged.
Windows provenance and its DLL hash remain in [patch documentation](../tests/patches/README.md).
GLES compilation is separate from actual driver/shader qualification.

One HandlerThread owns EGL/GLES3 and a Flutter SurfaceTexture with at most one
outstanding frame. JNI reads the existing post-EQ/mix Rust C ABI: up to 576 fresh
stereo frames, distinct PCM serials, no microphone. Visible idle receives zeros
and may animate; hidden/covered/background surfaces stop rendering and disable
capture. Strict shader errors remain visible and failed presets do not show a
previous effect as the new selection. Open/retry explicitly reopens the backend.

The build receipt checks source/header/library hashes, revision/API/ABI/NDK and
16 KiB linker settings. Generated projectM/JNI/Rust libraries pass LOAD/RELRO
alignment checks. Every APK library has LOAD alignment at least 16 KiB; packaged
Flutter/libc++ prebuilts have RELRO ends that do not pass the conservative end
boundary formula. Their writable segments need runtime qualification; no full
16 KiB-device support is claimed. APK packaging strips native symbols, so packaged
library hashes differ from the unstripped build receipt. Android projectM's
unstripped SHA-256 is 94f08b317b3425495b93fcf72e6d2db649d57a372112050e215f2f9e8ff8108f;
the packaged library is b00e034c453c82ece838d3b92179c922e209d7b8bb0af6ff5ea6eab7724f2139.

**Phone proof details** shows actual dp/insets/DPR/font scale plus GPU, frames,
PCM serial/frames, RMS/FPS and imported original asset hashes from the current
run. Its central 64×64 frame hash sampled about 250ms apart supports liveness,
not full-frame correctness. Record two visible moments first; the details/menu
route intentionally suspends drawing, so counters there should remain stable.
Do not infer fresh PCM merely from nonzero stale counters.

## Paired candidates — Android unverified

These files are selected for the next same-file Windows–Motorola run. Hashes
were read locally; they are candidates, not a completed paired qualification.
Keep media and external skin files outside Git. Copy those exact bytes to the
phone's user-selected test folder, including the preset `textures` subfolder.

| Asset | Role | SHA-256 |
|---|---|---|
| base-2.91.wsz | Original skin1 | 0166fb878cd41de07e1cc51067525ccd3f055b94dc3c227d61124fe528788f6f |
| Bento_Classified.wsz | Original skin2 | 5a526d01240d8a4c642bda901a86726c4ede19327582b8b0be6189747542ab67 |
| 101-per_frame.milk | Ordinary equations | c67614510e18383559ad2ac2a76362ca241a07b865f3ad59731736ae3f7d6ea7 |
| CrossAmp - audio chroma.milk | Active composite shader/PCM | 91b7e92540c7a574f79096a4f1e321633d4c12920e96ae1f8d6199d1b5ebd902 |
| CrossAmp - texture lattice.milk | External texture/composite | 1fac76ba3de614153cc850ccfbcd40096162a073e441b0ff5dd106847987294e |
| textures/crossamp_grid.png | Original external texture | 80cf1d2858228575ff01ce25cca09fd342ed8175c0dc378aac25cf12285a0959 |
| Jc - Flow with the Go.milk | Active warp and composite; pinned external candidate | 2cccc542322518eddb34cafc84b3ab4ca6c6c4569449f2508e47f46da80d8dc1 |

The external warp/composite candidate and its pinned source are recorded in
[the existing manifest](../tests/community-preset-examples.json). Prepare it
with `tests/setup-user-preset-examples.ps1`; do not assume a composite-only
candidate proves warp support.

## Device acceptance steps

Connect the Motorola with USB debugging authorized. These commands never
uninstall the app or clear its data. A signing mismatch requires an owner
decision; do not work around it by deleting the existing installation.

```powershell
.\tests\collect-android-phone-proof.ps1 -Install
adb shell am start -n com.example.cross_amp/.MainActivity
# Repeat while each required layout/preset is visible; retain uniquely named copies.
.\tests\collect-android-phone-proof.ps1 -Capture
```

The collector requires exactly one authorized device and saves filtered model/
API/ABI/screen/GPU, APK receipt and optional screenshot/CPU/memory under ignored
`build/android-phone-proof`. It excludes serials and never sets acceptance passed.
Record actual usable dp and insets from **Phone proof details** as well.

1. Open cold: expect restored queue/EQ/skin and **no autoplay**. Import two local
   music files with the system picker. Play: hear music; Pause/Stop/Seek/Next/
   Previous must affect the same queue and native decoded position. Toggle EQ
   and change bands: hear the effect. Save/reopen playlist and restart stopped.
2. Import each candidate skin through the real picker. Match SHA-256 to the
   table. Capture main/EQ/playlist in portrait and main in landscape. Operate
   original transport, volume, seek, shade, playlist rows and EQ sliders, then
   repeat small targets in 6× focus. Expect correct sprites and no stretched skin.
3. During music rotate, focus/back, player/visualizer, fullscreen/back and reopen
   the Activity. Expect position continuity, no new loading/autoplay or duplicate
   audio. Fullscreen requests landscape and restores the previous orientation
   rule on exit; an ignored OS preference still fits the real available window.
4. Select ordinary, active warp/composite and external-texture presets from
   unchanged files. Capture two visibly different frames per preset with matching
   asset hashes and advancing decoded PCM serial/frames. Test a malformed shader:
   expect visible diagnostics, then explicit recovery with a good preset.
5. Background and lock for a short interval: hear continuing music and use
   notification/system Play/Pause/Next/Previous/Seek. Return: position continued.
   Interrupt audio focus and disconnect the active route: expect pause, no
   unsolicited resume. Hidden renderer counters stop; visible idle may animate.
6. Record rendered FPS plus short CPU/PSS/RSS measurements, APK bytes and all
   tested limits. Review full screenshots against Windows; hashes/counters alone
   do not approve visual correctness. Do not commit raw logs/screens with paths,
   device identifiers, music, local samples or build products.

Android rules checked against primary documentation: [audio focus](https://developer.android.com/media/optimize/audio-focus),
[foreground service types](https://developer.android.com/develop/background-work/services/fgs/service-types),
[document access](https://developer.android.com/training/data-storage/shared/documents-files),
[API 36 layout/orientation restrictions](https://developer.android.com/about/versions/16/behavior-changes-16#adaptive-layouts)
and [16 KiB page sizes](https://developer.android.com/guide/practices/page-sizes).
The service promotes foreground before requesting focus for API 35+ system Play;
it uses mediaPlayback permission/type and no boot receiver. No runtime claim is
derived from those documentation checks.

## Remaining gate and next milestone

Every physical gate is open: Motorola identification/install/audio/touch/SAF,
same-file Windows–Android sprites and presets/textures, fresh PCM/GLES visuals,
background/lock/focus/route/rotation, performance and short resource measurements.
Other phones, all historical skins/presets, Linux and iPhone are unqualified.
Resume deferred stabilization only after the bounded Windows–Motorola acceptance
passes and Joe accepts it. This partial slice ends at a reviewable PR to develop;
merge and main promotion remain Joe's responsibility.
