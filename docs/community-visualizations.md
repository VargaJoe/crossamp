# Community MilkDrop visualizations

Windows x64 has a separate resizable visualization window. Open **Player menu →
Visualisation**, or use **Visualization Settings** to
choose presets and import `.milk` files or folders. Import copies the preset
and supported textures into application support; the original stays unchanged.
The window's close button leaves music playing. Reopen it through the player menu.
On Windows, the renderer, preset settings and **System Logs** each have their own
skinned, resizable panel. They use the same drag, edge snapping and **Attach panels**
group movement as the equalizer and playlist. Settings and message details leave
the main player's dimensions unchanged. Logs include playback, EQ/balance changes,
transition messages and renderer diagnostics; the bounded session log can be copied
or cleared and is not persisted.
The player menu keeps **Equalizer**, **Playlist**, **Visualisation**,
**Visualization Settings** and **System Logs** together between separators.
Each checkbox reflects its window's current visibility and toggles it open or
closed; closing these windows leaves playback running.

| Control | Action |
| --- | --- |
| F / F11; Escape | Toggle fullscreen; return to the previous window rectangle |
| N / Right; P / Left | Next; previous preset |
| R | Random preset, avoiding the current one |
| L; S | Lock automatic switching; toggle favorite |
| Settings | 15/30/60 FPS; random interval 10/30/60/120/300 seconds; favorites-only list |

The lock prevents timed switching; explicit selection still works. Automatic
switching requires visible playback with fresh PCM. Settings, favorites,
selection, imported paths and window size persist. The window belongs to the
main Windows window group. Readable dialogs and main-window minimization suspend
it and restore it afterwards. The native window restores independently if it
was minimized. Physical Alt-Tab and driver-specific focus behavior remain part
of the manual acceptance checklist below.
Unattended launches may receive renderer-thread focus while Windows keeps another
application in the foreground. The smoke records both states and checks native
Escape/F11 dispatch; physical foreground keyboard routing remains a manual gate.

## Architecture and audio point

The Rust engine remains the single decoder/playback owner. The PCM tap is at the
existing `Analyzed` source, after mixed transitions, EQ and stereo balance, before
rodio player volume. This makes a muted controlled integration test possible.
Local and remote sources pass through the same normalized stereo 48 kHz output.
Mono duplicates into both lanes; inputs are clamped to [-1, 1]. The existing 20-band
FFT mailbox is independent and remains available to the small spectrum.

`native/audio_engine/src/community_pcm.rs` holds fixed 1024-stereo-frame storage,
an epoch and capture timestamp. The audio producer uses `try_lock` and drops a
frame on contention. It performs no IPC, allocation, file access, decoder,
shader or GPU work. A runner-owned thread polls the C ABI every 4 ms and copies
to fixed shared memory under a 2 ms IPC mutex limit. The helper takes the latest
unseen serial and supplies at most 576 frames/channel, the pinned public C API
limit. This bounded sampling suits projectM's analysis; it is not a lossless
audio recording interface.

`crossamp_visualizer.exe` alone owns its WGL/OpenGL 3.3 context and calls projectM
on one thread. This isolates malformed shader/driver failure from the player and
avoids transferring textures between Flutter/ANGLE and WGL contexts. A Flutter
texture would require shared-context synchronization and bring GPU failures into
the main process. An in-process WGL window would also lose crash isolation.
The helper HWND is embedded as a child of the visualization panel's Flutter view;
Flutter draws the skin chrome and controls. Shared-memory viewport updates follow
panel resizing and 1x/2x skin changes. Fullscreen detaches the same WGL window/context
into a main-owned popup; Escape reparents it into the panel. Both processes use
PerMonitorV2 DPI awareness. Rendering is bounded to 2,073,600 pixels, preserving
aspect ratio and GPU limits; a framebuffer blit fills larger output surfaces.
Failures include the operation/preset/output dimensions and GL or exception code.
Only its mapping and mutex handles
are inherited, through an explicit handle list. A kill-on-close Job Object with
a 512 MiB process-memory ceiling binds it to the main process. Close stops the
PCM pump, disables capture, asks the helper to exit and terminates only that owned
helper after a 1500 ms timeout. Main shutdown also closes the Job; audio does not
depend on renderer completion.

Pause, Stop, buffering and disconnected input supply zero PCM once samples are
older than 100 ms. Source epochs prevent old decoder output from replacing new
PCM after seek/replacement. A visible panel continues rendering at the selected
FPS with zero PCM on every inactive frame, including an empty playlist. This
keeps time-driven preset animation moving without artificial audio noise or
replaying the last mailbox samples. `audioActive` remains false, RMS remains zero
and the real decoded `pcmFrames` counter does not advance. Audio-only presets
can remain visually static with zero input; visible frame advancement is the
general contract. Opening, changing preset, resizing, fullscreen and restoring
visibility continue rendering, and captures save the current rendered frame.
Fresh playing PCM resumes normal audio response.
Hidden or minimized windows produce no frames. Missed IPC locks preserve the
last complete PCM snapshot while retaining the same 100 ms expiry. The capture
rejects buffers containing synthetic decoder-underrun or paused silence;
genuine decoded silent audio remains fresh input.
The user-selected FPS is a cap, subject to hardware/preset load. Shader failure
reports a stage-specific error and preserves the previously rendered preset;
selection can recover. Renderer/context failure reports an error and leaves
audio usable; reopen starts a fresh process.

## Imports and compatibility

Imports walk at most 4096 entries to depth 4, with at most 512 presets, 1 MiB per
preset and 16 MiB preset bytes in total. PNG/JPEG textures are limited to 64 files,
4MiB each, 32 MiB total, 4096 pixels per dimension and 16 million pixels in aggregate.
One flat immutable package shares textures among all imported presets, capping
copied output at 48 MiB per import. Symlinks/junctions are rejected; persisted
paths must belong to the private import root. Image headers and preset text are
validated before writing. Duplicate texture names, missing samplers, malformed
images and missing shader version declarations get explicit feedback.
Equation execution and shader compilation happen only in the isolated helper.
No Winamp DLL, external executable, online pack or AVS host is loaded.

ProjectM supports many MilkDrop equations and translates active MilkDrop 2 HLSL
shaders. Full community compatibility is not promised. External PNG/JPEG samplers
must resolve from the copied package's `textures/` directory; unsupported texture
formats or incomplete packs need user correction. `sampler_rand00` through
`sampler_rand15` need at least one PNG/JPEG in that directory;
`sampler_rand00_leaves` needs an image whose filename starts with `leaves`.
An empty random pool produces an import warning and cannot render that active
shader. Built-in noise samplers do not need this pool.

For a large downloaded pack, create a small working folder containing the chosen
`.milk` files and a `textures/` subfolder with a bounded selection of the pack's
PNG/JPEG images. Import that working folder. Keep the original pack intact;
importing the whole archive is outside the limits above. Import makes a private
copy, so adding images to the source later requires reimporting the presets.

Shader metadata matters:
`MILKDROP_PRESET_VERSION` and `PSVERSION[_COMP/_WARP]` must activate the shader. MilkDrop encodes Shader Model 2.0/2.x/3.0 as
`PSVERSION` 2/3/4; 0 explicitly disables a stage. Version 200 uses the common
field (default 2); version 201+ uses stage-specific fields (each default 2).
The unchanged upstream 260 regression lacks it and is excluded from the selectable
starter list. Its mere load does not prove shader execution.

| Preset | Proven scope | License |
| --- | --- | --- |
| projectM 101-per_frame | Per-frame equations / border | LGPL 2.1-or-later |
| projectM 110-per_pixel | Per-pixel warp and frame equations | LGPL 2.1-or-later |
| projectM 250-wavecode | Custom PCM waveform | LGPL 2.1-or-later |
| projectM 300-beatdetect-bassmidtreb | Audio bass/mid/treble equations | LGPL 2.1-or-later |
| CrossAmp audio chroma | Active composite HLSL, final framebuffer depends on PCM; no time expression | CrossAmp artwork license |
| CrossAmp stereo aurora | PCM waveform, equations and native textures | CrossAmp artwork license |
| CrossAmp texture lattice | Active composite shader and original external PNG sampler | CrossAmp artwork license |
| Imported copy: Saját rács | Unicode path, copied external texture, actual rendering | CrossAmp artwork license for original materials |
| Malformed active composite / warp | Stage error callback, subsequent good preset recovers | Fixture only |

Validation is Windows x64, WGL/OpenGL 3.3, projectM 4.1.8 with the small strict
shader-error patch. The [Android GLES adapter](android-phone-proof.md) now shares
the strict source and decoded PCM lane and has bounded earlier Motorola
render/preset proof. The current production v3 device gates remain unrun; see
[release qualification](release-validation.md). Linux/macOS rendering is
unqualified. Windows measurements below do not qualify Android performance.

## Reproducible build and distribution

Run `tests/setup-visualization-backend.ps1` before building Windows. Python 3.12+,
Visual Studio 2022 C++ desktop tools and CMake are required. The recipe verifies
SHA-256-pinned official projectM 4.1.8 and GLEW 2.2.0 source releases and verifies
cached source bytes. It derives a separate patched source tree, preserving
unexpected local edits rather than overwriting them. `-CheckOnly` verifies an
existing DLL installation and the API/revision/max-PCM metadata.

The exact patch changes four silent warp/composite shader catches into messages
through the existing failure callback and retains the first parser cause and
transpiled-source line ahead of the shader source. Random texture slots keep one
chosen image across warp/composite stages, with each sampler retaining its own
name and filtering/wrapping; qualified random prefixes resolve from the pool.
The runtime revision is
`4967dc003e5206d7df3ff447287f7609c47d2343+crossamp-strict-shaders-v4`.
See [patch provenance](../tests/patches/README.md).

Distribute the entire `build/windows/x64/runner/Release` directory, including
`crossamp_visualizer.exe`, replaceable `projectM-4.dll` and `glew32.dll`, preset
assets, `data/projectM` notices and the full `data/projectM-source` corresponding
source/rebuild bundle. The ordinary FFmpeg packaging is unchanged. Keep Microsoft
Visual C++ runtime requirements. The [code license](../LICENSE) covers the player. Original presets use the
[artwork license](../licenses/CrossAmp-artwork.txt). Library
and component obligations are detailed in [the complete notice](../assets/visualizations/NOTICE.md).
The combined SOIL2 Apache 2.0 component requires exercising projectM's LGPL 3 later
version option; full LGPL 2.1/LGPL 3 / GPL 3 and component notices are supplied.
Large community packs with uncertain individual distribution rights are not
bundled. Users may import their own authorized preset copies.

This feature packaging description is not publication approval. The current
candidate's source, licence and replacement-library limits are tracked in
[release licences](release-licenses.md), [source relinking](release-source-relinking.md)
and [release readiness](release-readiness.md).

## Validation and measured performance

The real AOT/device smoke is `tests/run-community-visualization-smoke.ps1`.
It generates deterministic local tones and owns HTTP/HTTPS/ICY/HLS fixtures,
builds a temporary production entrypoint, mutes output, runs the full PCM→projectM→
default-framebuffer path, saves BMP evidence and JSON metrics, checks helper
PIDs after shutdown and restores the ordinary Release build in `finally`.
The audio-chroma tone/pause comparison contains no time-driven animation.
Transport checks sample Pause, Stop, buffering and disconnect with advancing
visible frames, inactive zero RMS and an unchanged decoded PCM counter. The
empty-playlist `101-per_frame` check additionally compares two native BMPs to
prove its time-driven border animates with genuine zero audio input. Hidden
dialog and minimized lifecycle checks retain their no-frame contract.
The menu smoke checks the checkbox group and calls every production menu item
callback to open/close its native panel, verifies the updated checkmark and
restores the initial window visibility. Physical popup painting remains manual.
`tool/community_visualization_smoke.dart` checks navigation, lock/timed switching,
favorites, settings restart, imported textures, invalid shader recovery,
native F11/Escape messages, resize/minimize/reopen, dialogs, audio transport,
EQ and independent FFT. This is real native rendering, not mocked PCM.
Service/library unit tests separately cover settings and bounds.

2026-10-04 validation: 290 Flutter tests passed and analysis was clean; 113 Rust
workspace tests passed (18 opt-in tests ignored), plus 12 HTTP and 12 trusted HTTPS
fixture tests. Rust fmt passed; Clippy completed with 8 existing library warnings
and 15 test warnings, with no new warning or broad suppression.
The complete community AOT smoke passed, and its final ordinary Release rebuild
passed. All 4 recorded helper PIDs were gone before cleanup after main exit.
Real local WAV mono 8 kHz/stereo 44.1/48/96 kHz, MP3/FLAC/OGG; finite HTTP MP3 / trusted
HTTPS FLAC; ICY and moving HLS all supplied PCM to actual projectM frames.
Pause/Stop/buffering/disconnect cleared PCM; seek, Next/Previous and automatic
Original/crossfade transitions resumed fresh 48 kHz PCM. The existing FFT still
produced positive bands during native rendering. Terminating the owned renderer
reported its failure while the audio clock continued, and reopening recovered.

On Intel UHD 630 / OpenGL3.3.0 driver 26.20.100.7642, 12 logical CPUs, audio chroma
at 604×421 client pixels, each approximately 4.5-second phase measured:

| Setting | Actual FPS | Helper CPU, percent of one core |
| --- | ---: | ---: |
|15|14.88|2.78|
|30|29.55|3.82|
|60|58.63|7.29|
| Hidden by a readable dialog |0|0.35|
| Closed |0| No helper process |

These helper CPU values correspond to approximately 0.23/0.32/0.61 percent of
the 12-logical-CPU machine while visible. Main-process CPU snapshots were 1.3–2.0
percent of the machine during visible phases and 1.4 percent closed. They are
short measurements, not a sustained audio-dropout or preset-pack benchmark.
Playback/PCM continued throughout; physical listening remains manual.

Valid Windows GPU Engine counters matched the exact owned PIDs. Helper 3D
snapshots were 1.1–7.2 percent visible and 0 percent hidden. Counter queries can
cross these short phase boundaries and include partial-invalid samples from
other Windows instances; the runner retains valid samples and records diagnostics
rather than fabricating zeros. These sparse snapshots show actual GPU work,
not a reliable FPS-to-GPU comparison. Helper working set was approximately 77–92 MiB.
The process-local high-resolution waitable timer avoids Windows' default 15.6 ms
sleep rounding, without busy spinning or changing global timer resolution.
Logs, JSON and captures remain ignored under `build/`.

The existing `tests/run-remote-release-smoke.ps1` also passed against an owned
loopback fixture: real playlist grip drags and persisted geometry at 1x/2x,
finite seek, live Original fallback, rendered notice dismissal, source-addition
modes and readable-dialog/owned-window restoration. Stalled Stop was 0 ms.
`tests/run-visualizer-smoke.ps1` passed with all 6 local skins; first FFT frame
was 34 ms after the audio timeline, and its separate FFT-on/off CPU delta was 1.30
percent of this machine. This FFT measurement is separate from projectM.
The full Flutter suite rechecks List Ops center/edge hit targets at 1x/2x,
notice expiry and readable error dialogs.

### Modular-panel follow-up, 2026-10-07

The final follow-up passes 309 Flutter tests and clean analysis, plus the complete
Windows AOT smoke and ordinary Release restoration. The smoke covers embedded
PCM rendering, the painted auxiliary resize grip, Aurora/chroma fullscreen and
native Escape return, 1x/2x viewport changes, oversized 4096×2160 output with the
render-pixel cap, separate settings/log windows without main resizing, snap/Attach
and propagation through the production moved protocol, minimization and recovery.
Both default and local `sample/base-2.91.wsz` panel captures were inspected.
The Flutter PNGs show chrome/content; WGL framebuffer captures independently prove
the rendered image. All four helper PIDs exited before cleanup, with no cleanup
errors. Local/remote PCM, shader recovery, crash isolation and settings persistence
passed again. Rust source is unchanged from the earlier validated milestone.

The smoke moves native windows then sends the production moved notification:
`window_manager` emits its movement callbacks for interactive Windows dragging,
not programmatic `SetWindowPos`. Physical titlebar dragging, foreground Escape
and Alt-Tab remain manual acceptance gates. Windows denied foreground to the
unattended helper in this run; its own thread focus and native key procedure passed.
If a user-sized group exceeds the monitor, Attach keeps main reachable; other
panels may require resizing or manual placement. Linux/macOS retain their previous
Attach fallback; their new message/log windows were not run on physical devices.

At 588×402 on the same Intel UHD 630, the approximately 4.5-second visible phases
measured 14.89/29.54/58.65 FPS for 15/30/60 caps, with helper CPU 3.12/3.82/10.07%
of one core. Hidden rendering was zero frames (0.35% of one core), and closing
removed the helper. These are short measurements, not sustained playback benchmarks.
The host now retains its last complete status on a missed bounded IPC lock instead
of inventing a zero/reset snapshot, and never replays a cached navigation event.

Run from the CrossAmp workspace root with Flutter, Python and OpenSSL on PATH.
For tools outside PATH, pass `-Flutter`, `-Python` or `-OpenSsl` to the runner.

```powershell
flutter analyze
flutter test --concurrency=1
.\tests\run-community-visualization-smoke.ps1 -FixtureEncoder C:/path/to/full/ffmpeg.exe -TimeoutSeconds 300
```

## Historical accepted-window polish validation — 2026-10-07

321 Flutter tests passed and analysis was clean. The Windows AOT smoke passed
37 checks, including actual painted-grip snapping to the visible 275×232 playlist
and release to 310×267. Under the then-current idle-freeze behavior (superseded
by visible zero-input animation), Aurora Pause/Stop, chroma Pause/Stop and
buffering retained
identical frame counters and framebuffer hashes while idle, including captures;
Aurora resumed with fresh PCM. The 275×232 panel chrome was visually inspected.
All four helper processes exited before cleanup, no cleanup errors were reported,
and the ordinary Release executable was restored. Physical mouse drag and keyboard
routing remain manual checks. No Rust/audio processing changes were needed.

## Manual acceptance

```powershell
.\build\windows\x64\runner\Release\cross_amp.exe
```

1. Play music, open Visualisation; try aurora, chroma and texture lattice. Confirm
   response by pausing/resuming; change EQ and stereo balance. Pause, Stop and an
   empty playlist must keep time-driven animation running with zero audio input.
   Try `101-per_frame` for an obvious time-driven border; audio-only presets may
   settle to a static image. Resume must restore the music response.
2. Drag the visualization's lower-right grip, switch 1x/2x, enter fullscreen from
   its button and F11, then press Escape without another click. Try Aurora too.
   Minimize/restore and Alt-Tab between CrossAmp and another app with EQ/playlist/
   visualization visible. Open an Add stream dialog and confirm group restoration.
   Open preset settings and System Logs: the main skin must keep its original size.
   Choose settings again while Logs covers it; settings must come to the front.
   Drag/snap the panels, use Attach, then move main and confirm the group follows.
   Resize near the playlist's width and height: each axis should snap within 12
   window logical pixels, and release when dragged beyond that band in either
   direction. The playlist and other resizable tool panels use the same rule.
3. Add your own `.milk` folder with textures; exercise N/P/R/L/S, favorites-only
   and timed switching. Close/reopen the visualization while music continues.
4. Close the main player; confirm no `crossamp_visualizer` process remains.
   Physical listening and visual taste remain manual acceptance gates.

## User preset library

Add effects through the preset settings panel's **.milk hozzáadása…** or
**Presetmappa hozzáadása…** controls. File import discovers PNG/JPEG files beside
the preset and in its adjacent `textures/` directory. Folder import searches
the selected folder within the depth/entry limits above. Import the folder that
contains both presets and their textures, or place required textures in an
adjacent `textures/` directory. Separate packs with conflicting texture stems
should be imported separately. ZIP files must first be extracted; AVS, Winamp
DLLs, executables and other image formats are unsupported.

Each import creates an independent managed copy. Moving or deleting the original
folder afterwards has no effect on that copy. Repeat imports intentionally add
another copy; they do not update earlier copies. Equal titles in separate packs
are shown with the source folder's basename, import date/time and a distinct
package identifier. Only the display basename is saved, not the original source
directory. Older imports use **Korábbi import** plus their package identifier.
Search filters displayed choices without selecting a preset or changing the
favorites/navigation list. Letters and arrows in the search field edit text;
the native shortcuts work when the visualization itself has keyboard focus.
N/Right means next, P/Left means previous.

The import summary reports added presets and warnings. Unsupported or malformed
files can be skipped while valid presets are imported; a package/aggregate limit
violation rejects the import before copying it. The library holds at most 512
presets in total, including the built-in starter presets. If the whole prepared
import will not fit, none of it is added. Remove unused imports and retry with a
smaller folder. Each import has the resource limits documented above; the helper
also has its own memory/rendering limits.

**Importált preset eltávolítása…** asks for confirmation and removes only that
preset's managed copy. Textures remain while another preset uses the same package;
the final removal cleans up the private package. Original files are never deleted.
Built-in presets cannot be removed here. Selection falls back to a built-in preset
when the current import is removed, and its favorite entry is removed too. An
unsaved removal leaves managed files intact. Cleanup errors leave a usable list
and report the retained files instead of following a replaced link.

**Importcsomag eltávolítása…** removes all remaining presets in the chosen import
and its shared textures. **Összes importált preset eltávolítása…** removes every
custom import. The package selector and these actions remain available regardless
of the current preset, search or favorites filter. Confirmation shows the package
name and preset count; a changed library invalidates the confirmation. Both actions
preserve built-ins and original downloads. Removing the active import switches to
a built-in preset without changing music playback. Settings are saved before
managed files are cleaned; failed saves restore the prior selection and favorites.
The active renderer must acknowledge processing the specific replacement command
and loading its preset before the previous package is cleaned. A cached matching
path alone is insufficient. A failed or timed-out switch preserves the import.

### Texture lookup and source layouts

The preset requests images by name, such as `sampler_leaf` for `leaf.png` or
`leaf.jpg`, or by a random slot such as `sampler_rand03`. Random slots use the
available image pool; one test image can make a preset load, but does not reproduce
the visual variety of the original pack. Named images must retain their expected
filename stems. Internal noise samplers do not require external image files.

Both extracted layouts work when **Presetmappa hozzáadása…** selects their common
root (shown here as `SmallPack`):

```text
SmallPack/                 SmallPack/
  effect.milk               presets/
  textures/                   effect.milk
    leaf.jpg                textures/
                              leaf.jpg
```

The importer searches inside the selected root only. Choosing just `presets/`
does not search its parent's sibling `textures/` directory. File import searches
beside selected files and in a `textures/` subfolder of that same directory. The
renderer searches the managed package's `textures/` folder after import; it never
needs to find the original layout again. Add required images before importing and
reimport earlier incomplete copies. For a large collection, prepare a small folder
with selected `.milk` files and a bounded image selection; importing thousands of
textures or the entire collection exceeds the documented limits.

### Bulk removal validation — 2026-10-09

371 Flutter tests passed and `flutter analyze` was clean. The Windows AOT smoke
passed 41 initial checks and 7 checks in a separate restarted process. The new
checks remove an active two-preset package with shared textures while preserving
another copy and the original source, then remove all 10 remaining custom presets
after restart. Both operations resume nonuniform, changing native frames with
fresh decoded PCM; the final empty custom library survives settings reload.
The normal Release entrypoint was restored and all five owned helpers exited
before cleanup. These checks use isolated application state.

For a manual check, start the normal Release from the workspace root:

```powershell
.\build\windows\x64\runner\Release\cross_amp.exe
```

Import a small complete folder twice. Remove one import package and confirm the
second copy still works. Remove all imports and confirm built-ins remain and music
continues. Restart and confirm custom presets stay removed. The original folder
must still contain its presets and images.

At startup, imports are rechecked. A malformed metadata row is skipped without
hiding later entries; missing/damaged copies remain listed with a repair warning.
Select another preset, remove the damaged copy, and reimport from a complete source.
Missing external samplers are rejected at import; active shader compile failures
are reported by the isolated renderer. Music continues while a good preset is
selected or the renderer is reopened. Compatibility remains qualified per preset,
not for every MilkDrop file.

External validation uses the [projectM Cream of the Crop collection](https://github.com/projectM-visualizer/presets-cream-of-the-crop)
and [En D collection](https://github.com/projectM-visualizer/presets-en-d).
No community pack is distributed with CrossAmp. Exact source commits, hashes,
dependencies and Windows results are in [the library validation record](user-preset-library-validation.md).

## Window menu and zero-input animation validation — 2026-10-09

375 Flutter tests passed and analysis was clean. The final Windows AOT run passed
45 initial checks and 7 checks in a separate restarted process. Every production
window-menu callback opened and closed its native panel with the corresponding
checkbox state; the test restored the initial visibility of all five windows.

Pause, Stop, buffering, disconnect and an empty playlist kept visible frames
advancing with inactive zero RMS and unchanged decoded PCM consumption. Two
empty-playlist captures of `101-per_frame` differed in 38,236 pixel bytes while
remaining nonuniform, proving time-driven animation with zero audio input. This
does not require every audio-driven preset to look animated at zero input.
Hidden/dialog/minimized no-frame checks still passed. Seven owned helpers exited
before cleanup, cleanup reported no errors, and the normal Release was restored.

Manual: open the player menu and click each of the five window checkboxes twice;
also close each window with its X and reopen the menu to check its state. Select
`101-per_frame`, Pause, Stop and clear the playlist; its border should keep moving.
Play restores music response. Minimize/restore and hide/reopen the visualization.
Physical native-popup painting, mouse focus and subjective flicker assessment
remain manual checks.

## Embedded presentation

The Flutter surface hosting projectM excludes native children from its paint
region (`WS_CLIPCHILDREN`). Without this flag, UI snapshot updates could paint
the black backing over a valid visualization between swaps, including at zero
audio input. The native frame itself remained intact. Parent clipping preserves
continuous zero-input rendering without changing preset equations or adding
audio noise. Native viewport smoke checks verify the actual host window flag.

The live embedded `CrossAmp - texture lattice` comparison recorded 10 completely
black frames in 90 display samples before parent clipping and none in the next
90 with clipping enabled. Its 36 independent native back-buffer captures were
nonblack with zero PCM throughout. The updated Windows AOT run passed all 45
initial and 7 restart checks, including parent clipping during inactive rendering
and after viewport/fullscreen changes; all 375 Flutter tests and analysis passed.

Manual: select `CrossAmp - texture lattice`, stop playback and watch the embedded
panel for several seconds. It should show a stable grid without black flashes.
Repeat after resizing, fullscreen/return, and hiding/reopening the panel.

## System Logs following

System Logs opens at the latest entry and follows new rows by default. Scrolling
to older text pauses the displayed snapshot, so incoming entries and bounded-log
rollover cannot move or replace the text being read. Logging continues in the
background. Scrolling to the bottom resumes live following and jumps to the
current latest entry. The `Szünet` and `Folytatás` buttons provide explicit control.

`Másolás` copies the displayed snapshot, including while paused. `Törlés` clears
the session log and restores following. The snapshot and row/message limits stay
bounded; pausing does not create an unbounded secondary log.

Preset errors also wait for acknowledgement of the newly queued load command.
A stale error from the preceding native snapshot must not be reported under a
newly selected preset's title. Acknowledged load failures and renderer exits are
still shown. Command-counter wrap is handled without accepting an older snapshot.

Manual: open System Logs, generate entries by changing presets, and check that
the latest row remains visible. Scroll upward, generate more entries, and verify
that the displayed text stays fixed. Scroll to the bottom or click `Folytatás` to
see the current tail; pause and copy, then clear and confirm following resumes.
