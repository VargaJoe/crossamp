# Story 11 – Android original skin and MilkDrop proof

**Status:** Partial — local implementation; physical phone acceptance pending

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
- Original control geometry with a focused 6× skin view, separate view movement and
  slider operation, full-panel fit and reset; no overlapping enlarged hitboxes.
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

No phone was available. All physical gates above are **unverified**, including
installation, listening, original asset comparison, touch, lifecycle, model/API/
ABI/GPU, FPS and resource measurements. API29 minimum and ARM64/GLES3 are build
constraints, not all-device support guarantees.

Complete local work and prepare the PR without hardware. Resume deferred longer
playback stabilization only after this Windows–Motorola proof passes and Joe
accepts its bounded result. Partial or failed proof does not change the priority.
