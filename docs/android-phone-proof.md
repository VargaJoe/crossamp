# Android original asset proof — Motorola handoff

## Shared mobile navigation — 2026-11-19

The normal mobile pages share one nine-button navigation row. Settings, About
and its internal legal/privacy pages use the same row and page-title style.
Their separate app Back arrows are removed. Main player returns directly to the
root panel view; Android Back still returns one level, including menu subpages.
More can switch settings without leaving a hidden stack of previous pages.

Selecting Playlist or Equalizer from settings opens that panel; tapping it again
in the root view toggles it normally. Visualization and Karaoke select their root
view when entered from settings. More is highlighted while an internal page is
open. All three fullscreen views hide the row; returning restores the normal
safe-area geometry and exactly one row. Dialog barriers cover the row until the
dialog is dismissed.

Manual smoke: open each More page and check the single row, title and lack of
Back arrow. Open About then Privacy: Android Back returns to About, while Main
player goes straight home. Repeat with Transition length. Switch settings using
More, open Playlist/EQ from a settings page, and check the second tap toggles the
panel in the root. Launch each fullscreen view from settings and use Android
Back; check that a settings page does not reappear behind it. Try 320 dp/2x text,
landscape, a short viewport and a text field with the keyboard visible.

The previous build17 phone update below predates this shared navigation layer;
its install/launch evidence does not qualify the new layer's physical behavior.

## Direct Android view icons — 2026-11-16

The current normal phone toolbar shows nine actions in this order: Main player,
Fullscreen player, Playlist, Equalizer, Visualization, Fullscreen visualizer,
Karaoke, Fullscreen karaoke, More. More contains Visualization settings, Karaoke
settings, System controls, Device link, Transition between tracks, Skins, System
logs and About CrossAmp. Transitions and skins reuse the existing player-menu
commands in dedicated mobile menu pages; the other entries open their existing
mobile pages. This supersedes the earlier five-button toolbar and its six More
actions. Player fullscreen uses a plain frame; visualizer and karaoke
fullscreen add a sparkle or lyrics badge. All nine buttons share one 48 dp-high
row, including narrow portrait screens. The icon size stays unchanged; button
widths share the available space without extra horizontal padding or wrapping.
The settings routes and shared
EQ/playlist state keep their existing behavior.

Manual smoke: check all nine icons in portrait, tap Playlist and Equalizer twice
and compare their skin indicators, then open each fullscreen view directly and
return using Android Back. Check visualization and karaoke switch to their
respective root view. Open every More entry; use the transition-length submenu,
choose a transition mode, and check both skin actions. Use Android Back to
return from each page, then reopen another More entry. At large text size, scroll
the More menu to About CrossAmp. Rotate to landscape and check the icon order
and complete player fit. This change has no physical-device
acceptance yet; no Android device was connected during local verification.

## Mobile toolbar follow-up — 2026-10-29

The normal phone view always shows all eight toolbar actions. Controls wrap onto
another row on narrow screens, keeping 48 dp targets visible without horizontal
scrolling. Player menu and visualization settings share a sliders icon; stars
mark visualization settings and visualization fullscreen. Player fullscreen uses
the plain frame icon.

EQ and playlist toolbar buttons toggle the original inline panels, using the
same session flags as the small Winamp EQ/PL buttons. White means shown; grey
means hidden and still tappable. Selecting visualization clears both flags and
both skin-button indicators. Turning either panel on, through the toolbar or
original skin, returns to panels and suspends the visualization. Turning the
visualization off leaves the panels off until explicitly enabled again. In
landscape the original main panel still fits the safe viewport; enabled panels
remain reachable below it by scrolling.

Both mobile settings pages use the application's normal Material font and text
sizes, including system text scaling. Desktop visualization controls keep their
compact skin typography.

Owner retest: in portrait, tap each EQ/playlist icon twice and compare the small
skin indicators; enable both, then select visualization and check both turn off.
Enable a panel from the toolbar and repeat using a small skin button. Check all
icons on a narrow screen, distinguish the two fullscreen/settings pairs, compare
settings text, and use Android Back to return from fullscreen. Automated UI/build
checks do not replace this physical-phone acceptance.

## A0 implementation follow-up — 2026-10-28

New Android streaming code is documented in [Android streaming](android-streaming.md).
Its Media3 PCM adapter replaces the implementation gap described by the historical
checkpoints below. This session has no attached physical phone; the new code's
build/emulator checks do not extend the earlier Motorola listening evidence or
change any frozen release artifact.

## Current production qualification — 2026-10-13

The current local candidate is 0.1.0-rc.1+3, production identity
`app.crossamp.player`, with release signing and no debug-key fallback.
The [release ledger](release-validation.md) owns exact artifact hashes and the
bounded production v1/v2 trial. **V3 device acceptance is unrun.** Earlier
development proof below does not qualify v3, complete old-ID library/SAF
migration, real 16 KiB devices or the remaining final skin/preset/PCM/lifecycle
gates. Android remote playback is unavailable; long playback remains deferred.
See [remaining publication gates](release-readiness.md).

## Historical development proof — 2026-10-10 to 2026-10-11

The product is a Winamp clone: the same unchanged original skins and MilkDrop
presets must work across Windows and Android. This slice implements the Android
path with bounded physical evidence on a **Motorola moto g72, Android 13/API 33**.
Joe confirmed audible native playback. Original base/Bento panels and ordinary,
warp/composite and external-texture presets ran on its Mali-G57 MC2/GLES 3.2 GPU.
Joe accepted the complete landscape player and finger-operated Play/Pause/seek;
the original EQ and playlist were also accepted as visible and usable by finger.
Joe also accepted the separate landscape main/preset views.
Headphone disconnection paused playback without unsolicited resume.
The 2026-10-11 navigation follow-up removes the main fullscreen header and all
redundant mobile app Back arrows. Its local checks passed; the Motorola was later
connected, upgraded and exercised. Joe accepted the complete fullscreen main
without an app arrow and confirmed that the phone's own Back returns correctly.
**The full acceptance gate remains partial:** small title controls, optional focus
zoom/panning and the complete paired Windows panel/control comparison still need
qualification. Longer
playback stabilization remains deferred. See [Story11](stories/story11-android-mobile-port.md)
and the [roadmap](implementation-tasks.md).

## Build and qualification

Commands below start at the repository root. Requirements: Flutter/Dart, Java 17,
Rust `aarch64-linux-android`, Python 3.12+, Android SDK, NDK `27.0.12077973` and
CMake 3.22.1/Ninja. First prepare the pinned strict projectM source with the
existing Windows recipe; the Android helper verifies that cache offline.
Current release APK builds also require the owner's external signing setup;
follow [release build and signing instructions](release-readiness.md).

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
.\android\gradlew.bat -p android :app:testReleaseUnitTest '-Ptarget-platform=android-arm64' --console=plain
cargo fmt --manifest-path native/Cargo.toml --all --check
cargo test --manifest-path native/Cargo.toml --workspace --locked
.\tests\run-release-smoke.ps1 -Runs 3
.\tests\run-community-visualization-smoke.ps1 -FixtureEncoder C:/path/to/full/ffmpeg.exe -TimeoutSeconds 600
.\tests\run-original-skin-pair-smoke.ps1
```

If OpenSSL/Python is outside PATH, pass its executable with `-OpenSsl`/`-Python`
to the community runner. Local paths belong in the command invocation, not Git.
Cargo.lock retains all existing version pins; Android adds only direct JNI/context
dependency references. The existing Flutter lockfile remains unchanged.

Output: `build/app/outputs/flutter-apk/app-release.apk`. Building today produces
a new locally signed candidate; qualify its hash separately from frozen receipts.
Minimum API 29, ARM64 and GLES3 are build constraints, not universal runtime proof.
The Cargokit manifest path uses forward slashes. JNI initializes the application
NDK context before Rust/CPAL. The native `.so` files are packaged with the app.

### Historical development APK receipt — 2026-10-11

The development APK below used `com.example.cross_amp` and debug signing.
Current production signing and identity are separate; do not use this old hash
to verify a production candidate.

Local navigation-follow-up validation on 2026-10-11: clean Flutter analysis;
414 passing Flutter tests (28 focused mobile); successful ARM64 APK and Windows
Release builds. The APK is 26,636,500 bytes (25.4 MiB), minSdk 29/targetSdk 35,
ARM64 only. SHA-256:
`9b62fe7227921a52c4d603c8930978bb0f4b135c22493e15993c02fb7ad7d62d`.
The five native runtime libraries match the preceding backend receipt;
`libapp.so` contains the Flutter navigation change. All 24 bundled visualization
files, including presets, texture and notices/licenses, match source bytes.
All six native ZIP entries remain uncompressed and 16 KiB aligned. The existing
Flutter lockfile is unchanged. Internal review found no open P1/P2 issue.
ADB initially reported no devices; the phone was subsequently connected and this
exact APK installed with `adb install -r`. The three sample tracks, skin and
imported preset library remained accessible, with stopped startup. Its navigation
device evidence is separated below from the earlier `9540d6a…5a3e` preset proof.

### Final PR review follow-up — 2026-10-11

Source checkpoint `6c6d585` fixes three P2 findings from the whole-PR review.
Failed Next/Previous now settles focus from the real native snapshot, retaining
focus when the existing track still plays. A unique prepare/finish permit rejects
starts completed after focus or route loss; native pause and later explicit Play
use an application-lifetime worker barrier. Pending service teardown also pauses.
Unknown snapshot/pause failures do not publish invented stopped state or abandon
focus without a confirmed owner result. One shared mobile navigation guard covers
original skin menu/source buttons, auxiliary routes and fullscreen transitions;
active fullscreen panels can still open child menu/source routes.

Fresh checks on this source: clean analysis, **422 Flutter tests**, **6 Android
JUnit tests**, ARM64 Release APK and one Windows Release foundation smoke passed.
The smoke's 1,000-file import took 598 ms and shutdown 97 ms. Normal Windows Release
was rebuilt, actually opened and closed cooperatively with exit code 0. Targeted
independent fix review and parent integration review have no remaining P1/P2.
GitHub has no configured CI status checks; these are local results.

The current locally built APK is **26,702,036 bytes**, SHA-256
`4c80a4beaa8cac6e889f71d1cb5800e9e43e36404041032e0e29b1836842a9ee`.
Five native runtime libraries remain byte-identical to the preceding receipt,
all 24 bundled visualization files match source bytes, six native ZIP entries
remain uncompressed/16 KiB aligned, and the Flutter lockfile is unchanged.
**This APK has not been installed or retested on Motorola:** final-review ADB
enumeration found no device. The last device-tested APK remains `9b62fe7…d62d`;
the earlier listening, touch, shader/texture/PCM and lifecycle evidence remains
attributed to its stated checkpoints. Rust/native renderer and full Windows
community/restart qualification were not rerun for these Dart/Kotlin fixes.

After an upgrade with `adb install -r`, confirm stopped startup; Play and
Next/Previous; whole-main fullscreen, original menu/source child routes and
system Back without duplicate views; then headphone disconnect/competing media
focus loss must pause and stay paused until explicit Play. Repeat the original
skin/preset acceptance steps below. Calls/transient focus, deterministic pending
interruptions on hardware and the broader milestone gates remain unqualified.

Earlier integrated validation on 2026-10-10 included 114 passing Windows-host
Rust tests, 19 opt-in ignored, clean Rust formatting and strict GLES/JNI build
and receipt verification with JNI/PCM exports present. Those backend checks and
the Windows runtime checks below were not repeated for the `9b62fe7…d62d`
navigation-only checkpoint. Its Windows check was a normal Release build;
the final review's additional foundation smoke is recorded separately above.
Historical Windows counts are not Android evidence.

The initial integrated source passed three Windows Release foundation runs, 45
community checks and seven restart checks. After the final Android fullscreen/
menu changes, another foundation run passed (1,000-file import 710 ms, shutdown
143 ms), and its runner rebuilt normal Release. Foundation checks exercise
playlist/EQ; community checks load original `base-2.91.wsz` and capture its modular
window frames. These checks do not replace manual control testing with two skins.
They cover decoded PCM, shader diagnostics, idle rendering, imports/removal,
local/remote playback and helper lifecycle. Normal Release was restored, started
successfully and exited cooperatively with code 0. These remain Windows results;
Bento's original main and shade sprites were additionally loaded and captured in
the normal Windows Release through the real WSZ picker. Both original files
were imported and exercised on Motorola; its main/EQ/playlist captures use the
same sprite assets. Full human visual/touch acceptance remains separate.

After the landscape correction, another Windows foundation run passed
(1,000-file import 819 ms, shutdown 275 ms) and rebuilt normal Release. The actual
normal app started with preserved default skin, 18 tracks, 45% volume, flat EQ and
stopped playback, then closed cooperatively. Both original files also passed
normal Windows picker/main/volume/shade checks. The original-skin pair runner
uses fresh isolated state per run and requires process exit code 0. It captured
both skins’ actual main/EQ (550 × 232) and playlist (550 × 696) renders; native
1 kHz +6 dB changed the EQ image and reset restored the exact initial PNG bytes.
These are application render captures and native state commands, with separately
observed mouse volume/shade checks; they do not claim every desktop pointer action.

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
defaults to the whole original player uniformly, with auxiliary focus routes still
reachable. The visualization choice shows only the selected preset in the available
safe body; it never splits landscape space with the player. Player or system Back
returns to main. Visualization settings provide preset selection. Ordinary rotation
to landscape also defaults to main, including under a menu/EQ/playlist route.
Preset fullscreen has no app controls or Back overlay: Android system Back
returns to the prior view and restores the unrestricted orientation/system UI
policy. Explicit fullscreen routes manage their own orientation. Cancelled pending opens
cannot select the view later or restart hidden rendering.
SafeArea, actual constraints and system navigation/font scaling drive the host;
skin text retains its original source-pixel layout.

At 360 dp width a 275px main panel scales about 1.31× before insets. A 9px title
control is only about 11.8dp and a seek bar is about 13.1dp high. These are not
comfortable universal touch targets. No invisible hitboxes are enlarged into
neighbors. Joe rejected the initial cropped 6× player focus on the actual phone:
only the middle third was visible. **Fullscreen player** now requests landscape
and fits the entire original main panel uniformly inside the available safe area.
There is no app header or Back overlay; Android system Back returns from this
route. The renderer is suspended while this player-only route is open, and Back
restores the prior view/orientation policy with the same audio owner.

EQ/playlist focus, the player menu, Visualization settings, System logs and Phone
proof details also omit app Back arrows. Android system Back unwinds one menu
level before closing the root menu, or returns from the other pages. Original
skin controls and command buttons retain their functions.

The phone menu omits desktop **Double size (2x)** and **Attach panels**. Windows
retains them. EQ/playlist focus initially shows the whole panel; **Fit entire
panel** and **Reset to entire panel** return to that full fit. Any additional zoom/pan
is explicit. **Move view** separates panning from slider operation.

On the Motorola the ordinary portrait transport targets are about
34.8 × 27.2 dp and seek height 15.2 dp. Those controls worked with ADB inputs;
Joe accepted the corrected whole-player fullscreen and finger-operated transport
and seek, plus complete original EQ/playlist panels and finger operation.
The original title controls remain small; optional focus zoom/panning has not
received separate human qualification.
Shared legacy Shuffle/Repeat geometry has
a one-source-pixel edge overlap (about 1.6 dp fitted); no new enlarged invisible
hitboxes were added. This limit is not presented as collision-free geometry.

## Android files and playlists

System `ACTION_OPEN_DOCUMENT` and `ACTION_OPEN_DOCUMENT_TREE` provide URI streams.
`AndroidFileAccess` copies them unchanged into bounded application-owned import
directories, recording basename/bytes/SHA-256. Rust receives that managed path.
No direct filesystem path is invented for a `content://` document. Skin/preset/
texture source bytes are neither rewritten nor decoded/re-encoded during import.
No broad media/storage permission is requested.

Actual SAF on the phone imported three audio documents, two original WSZ files
and the folder containing four presets plus its texture directory. A device-only
path alias initially caused the strict library to reject its own preset storage.
The fix canonicalizes only trusted Android support/filesDir bases before creating
managed roots; arbitrary provider paths and shared link/containment guards remain
unchanged. Reinstalled Release lists seven bundled presets and imports four with
zero warnings. The 414-test run includes Windows symlink/junction rejection.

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

The actual Android save picker wrote a 474-byte Unicode M3U8 with three absolute
managed audio locators. Selecting its containing folder through the tree picker
and granting access reloaded the same three-track playlist; the explicit
replace-and-play choice decoded Track No11. This proves roundtrip within this
installation, not portable export to another device.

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

The historical development **Phone proof details** route exposed actual
dp/insets/DPR/font scale plus GPU, frames, PCM serial/frames, RMS/FPS and imported
asset hashes. Its central 64×64 frame hash sampled about 250ms apart supported
liveness, not full-frame correctness; entering its details/menu route suspended
drawing. The ordinary production candidate does not expose this route or raw
fresh PCM counters. That gate remains open in [the release ledger](release-validation.md)
and needs separately scoped device proof. Nonzero stale counters or changing
pixels alone cannot satisfy it.

## Paired original files

These exact unchanged files were copied to the Motorola; device SHA-256 matches
the source. Base and Bento were loaded by the real parser, and all four presets
rendered on its GLES adapter. Windows preset results above and Windows base
smoke/Bento main/shade captures use the same source files. This is bounded
compatibility evidence, with remaining gates below. Media, external skins and
raw captures remain outside Git.

| Asset | Role | SHA-256 |
|---|---|---|
| base-2.91.wsz | Original skin1 | 0166fb878cd41de07e1cc51067525ccd3f055b94dc3c227d61124fe528788f6f |
| Bento_Classified.wsz | Original skin2 | 5a526d01240d8a4c642bda901a86726c4ede19327582b8b0be6189747542ab67 |
| 101-per_frame.milk | Ordinary equations | c67614510e18383559ad2ac2a76362ca241a07b865f3ad59731736ae3f7d6ea7 |
| CrossAmp - audio chroma.milk | Active composite shader/PCM | 91b7e92540c7a574f79096a4f1e321633d4c12920e96ae1f8d6199d1b5ebd902 |
| CrossAmp - texture lattice.milk | External texture/composite | 1fac76ba3de614153cc850ccfbcd40096162a073e441b0ff5dd106847987294e |
| textures/crossamp_grid.png | Original external texture | 80cf1d2858228575ff01ce25cca09fd342ed8175c0dc378aac25cf12285a0959 |
| Jc - Flow with the Go.milk | Active warp and composite; pinned external preset | 2cccc542322518eddb34cafc84b3ab4ca6c6c4569449f2508e47f46da80d8dc1 |

The external warp/composite candidate and its pinned source are recorded in
[the existing manifest](../tests/community-preset-examples.json). Prepare it
with `tests/setup-user-preset-examples.ps1`; do not assume a composite-only
candidate proves warp support.

## Actual Motorola run — 2026-10-10

The phone reports Android 13/API 33, ARM64, Mali-G57 MC2, OpenGL ES 3.2,
1080 × 2400 physical pixels at 400 dpi and 4,096-byte pages. Flutter reports
432 × 912 dp, DPR 2.5, top safe inset 42 dp, other padding/insets zero and text
scale 1.0. The portrait native visualization viewport is 1040 × 1576 pixels.
Installation used `adb install -r`; no uninstall or app-data reset was performed.

The user-requested test files are in
`Download/CrossAmp-Proof-20261010-1930` on the phone: three songs in `music`, all
six original sample WSZ files in `skins`, four original MILK files and
`textures/crossamp_grid.png` in `presets`. All copied device hashes match their
sources. The additional skins (Jackie Chan, Tenchi Muyo, Winamp5 and the hash-named
sample) were copied but have not been exercised. The shared sample folder is
retained; imported application-managed files are separate unchanged copies.

Real SAF multiselection appended three songs to the queue with decoded native
metadata/duration. AAudio opens/starts successfully; Joe confirmed correct audible
music. Base and Bento render original main/EQ/playlist panels. Pause freezes the
decoded position, Stop resets it, Next/Previous select actual tracks, seek drag
moves the decoded position, and the original EQ 1 kHz slider reached +8.7 dB and
reset to flat. An install-r upgrade/relaunch retained queue and Bento and remained
stopped. These are functional ADB inputs. Joe additionally accepted the corrected
whole-player landscape fullscreen and finger-operated Play/Pause/seek, then
confirmed the original EQ and playlist are fully visible and usable by finger.

The earlier whole-player fullscreen checkpoint’s complete Bento player occupies 2,275 × 960 physical pixels,
uniformly preserving the original 275:116 aspect ratio. All four panel edges
are visible below a separate return header. Play/Pause measure about
76.4 × 59.6 dp and seek height 33.2 dp; title controls are about 30 × 29.6 dp.
These measurements precede removal of that header; the newer base-skin fullscreen
capture and control bounds are recorded below. System Back retained the same process/audio owner and advanced the playing
position from 2.6 to 22.4 s without a reload. The normal view used the OS's
available landscape orientation after restoring the unrestricted policy.

The landscape-composition checkpoint (`245c9a…a889`) installed with data retained and cold-started
stopped. The base skin’s complete main is the default. Explicit visualization shows
only the original Jc warp/composite preset on a 2,175 × 900 render viewport, with
no main/EQ/playlist sharing its body. Two captures changed 1,944,436 of 1,957,500
viewport pixels. A fresh-process readout recorded PCM serial 2,524 and 222,912
consumed decoded PCM frames; while covered, both PCM values and render count 1,610
stayed exactly fixed. The details route suspends rendering, so its instantaneous
RMS/FPS/audioActive values are not a visible-playback measurement.

Three player/visualization/Back cycles retained the same process, music and
advancing position; one projectM thread and one AudioTrack thread were observed
afterward. System rotation on this phone from portrait player/visualization to
landscape returned to the complete main. Paused position 43,318 ms remained fixed
through rotation and Home/reopen. The original system rotation policy was restored.
These are short bounded checks, not an exhaustive resource/leak qualification.
At that checkpoint, a visible-Jc snapshot showed CPU 48.2% of one core, PSS 309,171 KiB
(about 302 MiB), RSS 410,848 KiB (about 401 MiB).

After Joe accepted the separate landscape views, he requested removing the
preset fullscreen app Back button. The installed follow-up APK (9540d6a…5a3e)
shows only the original preset throughout the safe body, without any app overlay.
Actual Motorola system Back restored the normal view/system bars while the same
track advanced from 52,739 to 65,928 ms in the same process; one projectM
and one AudioTrack thread were observed. A second Back returned to the main.
Clean analysis and all 414 Flutter tests passed again, including fullscreen
safe-body/no-overlay and system-Back policy restoration checks. The five native
runtime libraries are byte-identical to the earlier backend receipt; all 21
bundled assets match source bytes and all six native ZIP entries remain 16 KiB
aligned. Windows runtime checks above belong to the preceding implementation
checkpoints; this follow-up changes only the Android Flutter fullscreen route.

The later 2026-10-11 navigation follow-up (`9b62fe7…d62d`) also removes the
main fullscreen header and app Back arrows from mobile auxiliary pages. Widget
checks cover complete-panel uniform fit across portrait, landscape, short height
and large fonts, system-Back route/orientation restoration and one-level menu
navigation. Analysis, all 414 tests and both platform Release builds passed.
The Motorola was initially unavailable, then connected and upgraded without data
deletion. Current captures show the complete base main at 2,295 × 968 physical
pixels inside its 2,295 × 1,080 safe viewport, uniformly preserving 275:116, with
no header or app Back overlay. Play/Pause bounds are 192 × 151 pixels (about
76.8 × 60.4 dp); seek height is 83 pixels (33.2 dp). Actual system Back restored
normal UI with the same process and track metadata as local playback advanced
from 6,413 to 70,639 ms. Joe accepted the complete view and confirmed system Back.

EQ/playlist focus, Visualization settings, System logs and Phone proof details
have captured app-arrow-free headers and actual system-Back returns. The real
menu sequence Transition length → Transition between tracks → Player menu → main
returned one level per Back, without changing the transition setting. Paused
position stayed exactly 87,945 ms through the diagnostic-page trials. A later
short trial rendered bundled `CrossAmp - stereo aurora.milk` in ordinary and
fullscreen views without an app Back overlay and returned via system Back;
wait for a fullscreen view transition to complete before the next Back. The same
process remained throughout; one projectM/AudioTrack thread was observed and a
playing snapshot had one decoder thread. These are navigation checks, not a new
four-preset shader/texture/PCM qualification or exhaustive resource test.

The following four-preset/texture/shader, PCM, performance and background checks
were recorded on earlier APK checkpoints in this session, before the final
landscape composition change. The projectM/PCM backend is unchanged. Notification
transport/seek, SAF playlist roundtrip and competing-player focus were exercised
on the earlier whole-player checkpoint (`c1a08…`). These results are distinct
from the `245c9a…` landscape Jc/view/rotation measurements above.

Earlier native viewport captures, excluding player text and system bars:

| Preset | Changing viewport pixels between captured frames | Evidence |
|---|---:|---|
| 101-per_frame | 176,262 | Original equations/wave/bars render |
| Jc - Flow with the Go | 1,623,288 | Original active warp/composite effect renders |
| CrossAmp - texture lattice | 1,639,040 | Original external PNG checkerboard, during music |
| CrossAmp - audio chroma | 1,639,040 | Original composite color changes, during music |

Fresh decoded PCM reached serial 10,408 / 2,746,944 frames from the earlier
texture observation 6,084 / 1,598,976; a later observation reached serial 12,256.
The same Rust post-EQ/mix capture lane feeds projectM. Details/menu intentionally
hide rendering, so their instantaneous RMS/FPS/audioActive are zero; cumulative
counters are compared across visible intervals, not treated as live samples.
The 101 central hash stayed constant in a black region while full captures changed.
The malformed `broken-warp` fixture produces a visible HLSL parsing error at
transpiled line 85, undeclared identifier `syntax`, and does not retain the old
effect as a fallback. Explicit selection of good Jc recovers actual rendering.

Short visible texture sampling measured 198 frames in about 7.31 s (27 FPS).
Process CPU samples were 71–103%, where 100% means one core; the phone has eight
cores. PSS snapshots ranged 265,380–366,904 KiB (259–358 MiB), including the larger
fullscreen render surface. These snapshots do not prove sustained performance
or freedom from leaks. Native captures changed; Flutter UI frame counts alone
are not the visualizer FPS measurement.

Short Home/background and screen-off/locked playback advanced position from
5.5 to 25.2 s. System media dispatch Pause/Play changed the native session state. Actual media
notification Next/Previous changed Track No11/No12, and dragging its seek thumb
moved paused native position to 167,376 ms. Its Play resumed at that position,
and an actual lock-screen media notification was captured. Reopening the Activity
retained the process and view. Fullscreen requested and obtained landscape;
Back restored the player view/orientation policy, using the OS's actual available
orientation. Hidden details/menu counters remained exactly unchanged; background
CPU fell after the render surface was hidden. Joe physically connected a
headphone, started playback and disconnected it: playback paused and remained
paused until an explicit Play. This is a human-confirmed route-loss check. A real Files audio preview then
requested media focus while CrossAmp was playing Track No12 at 104.8 s. CrossAmp
paused at 106.3 s; the focus stack identified the competing player. Returning to
CrossAmp and pausing the preview left its position fixed at 106.3 s, with no
unsolicited resume. An actual notification Pause also produced native paused
state, alongside the Play/Next/Previous/seek checks above. Phone calls, transient
focus loss, other routes and human hearing during the entire locked interval are
outside these bounded checks.

Screenshots, filtered receipts and pixel comparisons are under ignored
`build/android-phone-proof/device-run`. They include private music/system context
and are intentionally excluded from GitHub. Failed/stale captures and immediate
old-preset transition frames were excluded from the pixel comparisons.

## Device acceptance steps — current production candidate

Connect the Motorola with USB debugging authorized. These commands never
uninstall the app or clear its data. A signing mismatch requires an owner
decision; do not work around it by deleting the existing installation.
This is an unrun acceptance checklist. Verify the frozen APK against
[the release ledger](release-validation.md), and choose a new output directory
per trial so earlier receipts survive. Substitute a later candidate only after
recording its own identity, signature and hash.

```powershell
$candidateApk = 'build/release-readiness/artifacts/bd7900dc617848308e24a2c396ac4415/CrossAmp-0.1.0-rc.1-android-arm64.apk'
$trialOutput = 'build/android-phone-proof/production-v3-new-trial'
.\tests\collect-android-phone-proof.ps1 -Apk $candidateApk -PackageName app.crossamp.player -OutputDirectory $trialOutput -Install
adb shell am start -n app.crossamp.player/.MainActivity
# Repeat while each required layout/preset is visible; retain uniquely named copies.
.\tests\collect-android-phone-proof.ps1 -Apk $candidateApk -PackageName app.crossamp.player -OutputDirectory $trialOutput -Capture
```

The collector requires exactly one authorized device and saves filtered model/
API/ABI/screen/GPU, APK receipt and optional screenshot/CPU/memory under ignored
`build/android-phone-proof`. It excludes serials and never sets acceptance passed.
Record actual usable dp, insets and font scale as part of the separate device
proof. The historical **Phone proof details** menu is absent from production.

1. Open cold: expect restored queue/EQ/skin and **no autoplay**. Import two local
   music files with the system picker. Play: hear music; Pause/Stop/Seek/Next/
   Previous must affect the same queue and native decoded position. Toggle EQ
   and change bands: hear the effect. Save/reopen playlist and restart stopped.
2. Import each candidate skin through the real picker. Match SHA-256 to the
   table. Capture main/EQ/playlist in portrait and main in landscape. Operate
   original transport, volume, seek, shade, playlist rows and EQ sliders, then
   repeat transport/seek in **Fullscreen player**. Expect the complete original
   main panel in landscape, correct sprites, uniform scaling and no cropped
   edges and no app header or Back arrow. EQ/playlist focus initially fits the
   entire panel. Use Android system Back to return from each focus route. In ordinary landscape,
   expect main by default, then only the preset after the visualization choice.
   Choose a preset in Visualization settings; Player/system Back restores main.
3. During music rotate, focus/back, player/visualizer, fullscreen/back and reopen
   the Activity. Expect position continuity, no new loading/autoplay or duplicate
   audio. Main and preset fullscreen show no app Back button; use Android system Back
   (reveal the system navigation bar or use its back gesture as needed).
   Fullscreen requests landscape and restores the previous orientation
   rule on exit; an ignored OS preference still fits the real available window.
   Open a Player menu submenu: system Back returns one level, then closes the
   root menu. Settings, System logs, About and legal documents also return using
   system Back, with no app Back arrows.
4. Select ordinary, active warp/composite and external-texture presets from
   unchanged files. Capture two visibly different frames per preset with matching
   asset hashes. Fresh decoded PCM serial/frame qualification requires the
   separately scoped proof above; the ordinary production UI cannot close it.
   Test a malformed shader:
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

The named historical development checkpoints have Motorola evidence for
installed/audio/SAF/original-panel and bounded preset/texture/PCM/GLES checks.
Joe accepted whole-player fullscreen
Play/Pause/seek and original EQ/playlist usability, and confirmed headphone
route-loss pause without auto-resume. The requested landscape separation has
real-device captures/Back/rotation evidence and Joe's human acceptance.
The fullscreen preset app Back overlay was subsequently removed and system Back
was verified on the same phone.
The development main/menu/auxiliary Back cleanup has the Motorola navigation
captures and system-Back trials above; Joe accepted the complete main fullscreen
view and its own-system-Back return. Earlier touch and four-preset evidence stays
attributed to its original checkpoints.
Current production v3 acceptance is unrun; the complete gate is in [release
readiness](release-readiness.md). Remaining compatibility checks include small
title controls and optional focus/panning comfort,
broader rotation/reopen resource qualification and complete manual two-skin
panel/control comparison. Both skins now have actual Windows main/EQ/playlist
renders, native EQ gain/reset and mouse main/volume/shade checks.
Other phones, all historical skins/presets, Linux and iPhone are unqualified.
Resume deferred stabilization only after the bounded Windows–Motorola acceptance
passes and Joe accepts it. This partial slice ends at a reviewable PR to develop;
merge and main promotion remain Joe's responsibility.
