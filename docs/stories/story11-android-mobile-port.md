# Story 11 – Android original skin and MilkDrop proof

## First distribution follow-up — 2026-10-12

CrossAmp 0.1.0-rc.1+3 uses the approved Signal gate brand and production identity
`app.crossamp.player`, with release signing that has no debug-key fallback.
Build 3 corrects Android About/legal routes to use system Back without an app
arrow; the full offline Flutter/package licence document remains accessible.
Desktop navigation keeps its Back controls. The source passed fresh local checks.

The production phone evidence is tied to earlier builds: on moto g72, normal
human SAF selection imported an own WAV into v1 and Joe confirmed hearing it.
The exact v2 APK upgraded in place, retaining queue, EQ, repeat and selected
pinned/favourite preset, with no data clear or old-app uninstall. Joe confirmed
manually changing the app volume. V2 transport, changing own-texture native frames,
settled branded About and original base main/EQ/playlist/fullscreen were observed.
Bento selection was not completed before Joe paused. These bounded checks are
separate from both v3 and the older development checkpoints below.

Joe resumed local work with the phone disconnected. V3 device acceptance, fresh
post-EQ/mix PCM counters, the complete final two-skin/preset pair, broad lifecycle,
interruptions/resources, real 16 KiB and full old-ID library/SAF migration remain
unqualified. Android remote media is explained as unavailable. Long playback
remains deferred. See [exact artifacts and evidence](../release-validation.md)
and [remaining publication gates](../release-readiness.md).


**Status:** Partial — bounded Motorola device proof recorded; full acceptance pending

**Priority:** First, ahead of deferred long playback stabilization
**Depends on:** Windows classic player and strict projectM backend

## Product requirement

CrossAmp is a Winamp clone across platforms. Android must use the same unchanged
original `.wsz` graphics, sprite states and functional player/EQ/playlist panels,
and the same unchanged `.milk` presets and external textures as Windows.
Phone adaptation concerns panel composition, uniform scale, navigation and touch.
The rejected phone-layout mockup is not a design basis.

Historical 1.3×/1.6×/2× proposals, overlapping invisible hitboxes, broad storage
permissions and the 50 MB APK target are superseded. A build or simple spectrum
does not satisfy original skin/preset compatibility.

## Implemented local slice

- One application-owned Flutter engine/Rust player across navigation and rotation.
  JNI application context is initialized before the Rust bridge.
- Existing parsed skin panels composed inside actual safe-area/window constraints.
  Portrait supports player/playlist, player/EQ/playlist when height permits, and
  player/visualizer. Landscape uniformly fits the player; auxiliaries stay reachable.
- Original control geometry with a whole-player landscape fullscreen route.
  EQ/playlist focus starts with the entire panel fitted; additional movement/zoom
  is explicit. No enlarged invisible hitboxes. Desktop 2× controls stay on Windows.
- System document/tree pickers stream bounded byte-preserving managed copies to
  Rust. Original files are retained; URI strings are not filesystem paths.
- ARM64 strict-v4 projectM GLES3/EGL/Flutter texture adapter consumes decoded
  post-EQ/mix PCM. Shader failures are visible; hidden/background rendering stops.
- Native media session, notification, focus and mediaPlayback foreground service
  delegate to the same audio owner.

See the [Android handoff, commands and current evidence](../android-phone-proof.md).

## Acceptance gates

1. Install ARM64 APK on the Motorola. Record model/Android/API/ABI, actual dp,
   insets/font scale and GPU/GLES. Prove audible native decoding, playlist/EQ,
   play/pause/stop/seek/next/previous and saved state. Cold startup must not autoplay.
2. Compare at least two identical original `.wsz` files against Windows with
   SHA-256 receipts, parsed sprites and working controls. Capture portrait,
   landscape, focus/zoom, playlist/EQ; measure touch targets and collisions.
3. Compare ordinary, active warp/composite shader and external-texture presets.
   Record unchanged preset/texture hashes, changing images, fresh decoded PCM,
   FPS and short CPU/memory measurements. No microphone source, silent fallback,
   substituted effect or rewritten preset.
4. Prove short background/locked-screen playback, media controls, focus loss and
   route changes. Hidden visualizer stops drawing. Rotation, fullscreen/back and
   reopening preserve the owner and position. Fullscreen landscape is a preference;
   honor actual window constraints when the OS ignores orientation requests.
5. Pass proportionate Flutter/Rust and Windows Release regressions, then restore
   the normal Release app. Report bounded platform/preset compatibility.

## Current qualification

Earlier ARM64 APK checkpoints installed successfully on a **Motorola moto g72**, Android
13 / API 33, with a Mali-G57 MC2 GPU and GLES 3.2. The actual Flutter viewport is
432 × 912 dp, safe top inset 42 dp, DPR 2.5 and font scale 1.0. Its page size is
4,096 bytes; 16 KiB devices are outside this proof.

- Joe confirmed audible playback. Three audio files were imported through SAF.
  Six sample `.wsz` files, four `.milk` presets and `crossamp_grid.png` retained
  their original SHA-256 hashes after copying to the phone's shared sample folder.
  Two skins and the preset/texture folder were additionally imported through SAF
  as unchanged managed copies; the other four skins were copied only.
- `base-2.91` and `Bento_Classified.wsz` were parsed and exercised on the phone:
  original main/EQ/playlist panels, transport, pause/stop, seek, next/previous
  and EQ sliders worked. ADB touches and screenshots establish functional
  geometry. Joe accepted the complete landscape fullscreen player and
  finger-operated Play/Pause/seek, plus complete original EQ/playlist usability.
  Small title controls and optional zoom/panning remain unqualified. Both original
  files passed Windows picker/main/volume/shade checks and actual main/EQ/playlist
  render captures with native EQ gain/reset. Complete manual two-skin pointer/visual
  comparison remains open.
- `101-per_frame.milk`, `Jc - Flow with the Go.milk` with active warp/composite
  shaders, `CrossAmp - texture lattice.milk` and `CrossAmp - audio chroma.milk`
  produced changing GLES pixels from fresh decoded playback PCM.
  This qualifies these tested unchanged presets and texture copies only.
- Short background and locked-screen playback advanced the music position.
  System media Pause/Play worked, and the lock-screen media notification was
  captured. Fullscreen honored landscape on this phone; Back restored the
  player view and retained the same owner and rendering. The corrected whole-player
  fullscreen also retained process/position through Back. Joe confirmed headphone
  disconnect pauses playback and does not resume without Play. A competing Files
  audio preview caused actual focus-loss pause; returning did not auto-resume.
  Actual notification Play/Pause/Next/Previous/seek and SAF playlist roundtrip
  were additionally exercised on the earlier whole-player APK checkpoint (`c1a08…`),
  before the final landscape composition change.
- An earlier backend-checkpoint visible-rendering snapshot showed approximately
  27 FPS, CPU 71–103%
  of one core and PSS 259–358 MiB. These are bounded snapshots, not a long
  stability or performance qualification.

The explicit Android support-directory alias correction uses a trusted
canonical base. All 414 Flutter tests (28 focused mobile), analysis and the ARM64 build passed.
Review's rapid-navigation finding was fixed and rechecked with no open P1/P2
findings. The initial integrated source passed Windows foundation (3), community
(45) and restart (7) checks. Final fullscreen/menu changes passed another Windows
foundation run, followed by another after the landscape correction; both rebuilt
normal Release. The final normal app was started with preserved stopped/default
state and closed cooperatively. The original-skin pair helper passed for both skins.

Landscape now defaults to the complete original main. Explicit visualization
shows only the preset across the available safe body; settings select the preset,
and Player/Back returns to main. Menu/EQ/playlist-covered rotation also defaults
to main; delayed opens can be cancelled without reviving hidden rendering. Actual
Landscape-checkpoint (`245c9a…`) Motorola captures show a 2,175 × 900 Jc render with 1,944,436 changing pixels and
fresh decoded PCM. Three view cycles, paused rotation and Home/reopen retained
the process/position with one observed projectM and AudioTrack thread. Broader
resource qualification remains open. Joe accepted the separate landscape views.
The earlier follow-up removed the preset fullscreen app Back overlay; actual Android
system Back restored the normal view with the same track/process and advancing
position (52.7→65.9 s). Fullscreen fills its safe body, retains the owner and
restores the unrestricted orientation/system UI policy. Analysis and all 414
Flutter tests passed again. Native runtime bytes and bundled original assets
remain unchanged; the previous Windows checkpoints above remain separate.

The 2026-10-11 follow-up removes the main fullscreen return header and the app
Back arrows in EQ/playlist focus, Player menu, Visualization settings, System logs
and Phone proof details. The whole original main fits the entire safe viewport;
Android system Back returns from routes and unwinds one menu level at a time.
Analysis, all 414 Flutter tests and ARM64/Windows Release builds passed. The five
native runtime libraries are unchanged and all 24 bundled visualization files
match source bytes. Internal review has no open P1/P2 issue.

The last device-tested navigation APK is 26,636,500 bytes, SHA-256
`9b62fe7227921a52c4d603c8930978bb0f4b135c22493e15993c02fb7ad7d62d`.
The Motorola was connected after initial ADB unavailability and upgraded to this
APK without data deletion. Its complete base main fullscreen capture is
2,295 × 968 pixels, without an app header/Back overlay; system Back returned with
the same process/track as playback advanced 6.4→70.6 s. EQ/playlist focus,
settings/logs/details and two nested menu levels also returned via system Back,
with paused diagnostic-trial position fixed at 87,945 ms. Bundled stereo aurora
rendered during a short ordinary/fullscreen Back trial. One projectM/AudioTrack
and, while playing, one decoder thread were observed. Joe accepted the complete
fullscreen main and its system-Back return. These navigation trials do not repeat
the broader shader/texture/PCM qualification. The preceding installed APK was
`9540d6aafb58d4ba434c911fcf2d96b8ddf16e1975496fbbbae9cf2810eb5a3e`;
the earlier four-preset/lifecycle results belong to that or earlier named checkpoints.
Build, asset-copy, device and control evidence are summarized in the
[phone proof handoff](../android-phone-proof.md).

Final whole-PR review then fixed three P2 focus/navigation findings at source
`6c6d585`: real-snapshot failure cleanup, invalidation of pending starts after
focus/route loss, and a shared guard for original skin route entry points.
Fresh clean analysis, 422 Flutter tests, six Android JUnit tests, ARM64 APK and
one Windows foundation smoke passed. Normal Windows Release was restored,
actually opened and closed cooperatively. Independent fix review has no open
P1/P2. The new 26,702,036-byte APK (`4c80a4b…2a9ee`) is locally built only;
the phone was unavailable for this follow-up. The preceding installed APK and
its device proof above remain separate. Full acceptance stays partial; see the
[final review qualification and retest steps](../android-phone-proof.md#final-pr-review-follow-up--2026-10-11).

Small title/focus comfort, complete paired Windows pointer/visual comparison,
broader lifecycle/resource checks and 16 KiB devices,
other phones and broader preset compatibility remain unqualified. API29 minimum
and ARM64/GLES3 are build constraints, not all-device support guarantees. The
acceptance gates above remain the full target; these bounded results do not
silently complete the milestone.

Finish the remaining Windows–Motorola comparison and phone acceptance checks,
then obtain Joe's acceptance of the bounded result. Longer playback stabilization
remains deferred until that gate passes. Partial or failed proof does not change
the priority.
