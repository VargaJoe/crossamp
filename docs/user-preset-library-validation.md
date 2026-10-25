# User preset library validation — 2026-10-07

The existing managed-copy importer and isolated projectM renderer support user
effects without adding assets to the base program. This milestone fixes full-list
truncation and saved-row recovery, adds search/package labels/import summaries and
confirmed removal, and qualifies six external presets through the production
Windows audio/render path. No external preset or texture is tracked or bundled.

These are Windows results. The [Android adapter/proof handoff](android-phone-proof.md)
tracks the separate same-file GLES/PCM comparison and bounded older Motorola
evidence. Current v3 phone acceptance remains unrun; see [release qualification](release-validation.md).
The dated native revisions and measurements below are historical evidence, not
fresh qualification of every current package.

## Reproduce

Run these commands from the CrossAmp workspace root with Flutter, Python and
OpenSSL on PATH. If a tool is outside PATH, pass its executable path with
`-Flutter`, `-Python` or `-OpenSsl` to the smoke runner.

```powershell
.\tests\setup-user-preset-examples.ps1
flutter analyze
flutter test
.\tests\run-community-visualization-smoke.ps1 -FixtureEncoder C:/path/to/full/ffmpeg.exe -TimeoutSeconds 360
```

The example setup fetches six unchanged `.milk` files and one JPEG from pinned
primary sources, verifies SHA-256 (including cached copies), and writes only
ignored `build/user-preset-research/`. It preserves changed cached files instead
of overwriting them. `tests/community-preset-examples.json` contains source
paths/URLs/commits/hashes, without the downloaded assets. The smoke automatically
uses that manifest when present, or accepts `-ExternalPresetManifest <path>`.
Without a manifest the external-candidate check explicitly reports skipped.

Close a user-owned CrossAmp using this workspace's Release executable before
building. The runner refuses to replace a running user executable, never stops
that player, and uses `build/community-validation/state/` instead of user state.
Its `finally` rebuilds the ordinary Release entrypoint after owned-process cleanup.

## Exact native environment and sources

Windows x64; Intel UHD Graphics 630; OpenGL 3.3.0 driver 26.20.100.7642;
projectM 4.1.7, shared GLEW 2.2.0. Runtime revision:
`e0b0a967f0ffd7d332106c366668ed271718472b+crossamp-strict-shaders-v1`.
The tested `projectM-4.dll` SHA-256 is
`5bcd531befaed8d05791957cb368b0b102bcf3b6981ffae43dfa8d8567223f9f`.
Native PCM maximum is 480 frames/channel.

- [Cream of the Crop](https://github.com/projectM-visualizer/presets-cream-of-the-crop/tree/0180df21f5e0bd39b9060cc5de420ed2f1f9e509),
  commit `0180df21f5e0bd39b9060cc5de420ed2f1f9e509`.
- [En D](https://github.com/projectM-visualizer/presets-en-d/tree/fff71ea81223109f3558351667eef851f2781c96),
  commit `fff71ea81223109f3558351667eef851f2781c96`.

Both repositories' license notes assume public-domain status where original
authors supplied no specific license. That does not establish each author's
permission to redistribute. These are local validation inputs, not a starter-pack
distribution decision.

| ID / named author credit | Pinned repository-relative file | Dependency / active shader | Windows outcome; changed framebuffer bytes |
| --- | --- | --- | --- |
| cream-spectrum / Jc | `Waveform/Spectrum/Jc - Flow with the Go.milk` | Built-in noise; warp/comp PS2 | Rendered; 1,236,009 |
| cream-geometry / Martin | `Geometric/Cathedral/Martin - underwater cathedral.milk` | Built-in noise; warp/comp PS3 | Rendered; 1,084,235 |
| cream-particles / Stahlregen, germinalth | `Particles/Blobby/Stahlregen - Treb Spectre PS2 nz+ gorgeous germinalth.milk` | Built-in volume noise; warp/comp PS2 | Rendered; 1,086,298 |
| cream-textured-candidate / LuX_exi, Redi Jedi, Geiss | `Waveform/Spectrum/LuX_exi, Redi Jedi + Geiss - dual random textured tokamak b.milk` | Internal samplers; warp PS2/comp PS3 | Rendered; 1,153,789 |
| en-d-spectrum / En D, Martin | `MD Episode 1 - New Millenium/Presets/En D + Martin - Perfect Simple Spectrum .milk` | Spectrum custom wave; warp/comp PS3 | Rendered; 408,527 |
| en-d-texture / En D | `MD Episode 2 - out of Da club into da head/Presets/En D - Wild Why At the Artist Development center.milk` | `Textures/ADC.JPG`, 966×457; comp PS2, no warp shader | Rendered; 1,240,510 |

The texture's exact repository path is
`MD Episode 2 - out of Da club into da head/Textures/ADC.JPG`;
SHA-256 `c05d710d3c7f978689e2ad04376765be86b70933d11a00be01ac9b531d050691`.
Its managed import resides under `textures/ADC.jpg` and resolves `sampler_ADC`.
All six imported without metadata warnings or native shader errors. This
qualifies these files on this DLL/GPU, not every file in either collection.

## Recorded evidence

Clean `flutter analyze`; **338 Flutter tests passed**. The full Windows AOT
smoke passed **40 initial checks** and the separate actual-process restart passed.
Both application processes and all five owned renderer processes exited before
cleanup. No cleanup errors; ordinary Release restoration succeeded. Backend `-CheckOnly` independently
confirmed the exact version/revision above.

The first external example uses the production file-import action; the other
examples use its folder-import action. A fixture file picker supplies the chosen
paths, while the production command dispatch, bounded validation, copies, saved
metadata, native decoding, PCM transport and WGL rendering all run normally.
Unicode file/folder imports with shared PNG textures, repeated names and multiple
presets create distinct IDs/package labels. The source fixture folder is renamed
before selecting its managed copy and remains absent at the original path during
the second process launch.

Each new external capture deletes its exact previous output before requesting
readback. Two full 32-bit BMP pixel payloads must differ and contain nonuniform
colors; a moving frame counter or the native 64×64 hash alone is insufficient.
Waveform, geometry and the actual JPEG-textured captures were visually inspected.
The restart's managed texture preset changed 709,128 pixel bytes with fresh 48 kHz
PCM. Its persisted selection, complete import list, favorites, dimensions and FPS
were checked before native reopening. A deliberately corrupted sibling copy was
reported at startup and removed without disturbing the good preset or its shared
textures. Unit regressions also cover failed persistence, normalized/case-alias
package paths, foreign paths, replaced texture links and full-library rejection
before copying.

Missing texture, malformed text and a >1 MiB preset were rejected with an import
summary while playback advanced. Imported invalid active warp/composite shaders
produced native stage diagnostics; subsequent good selection rendered again.
Existing real local/HTTP/HTTPS/ICY/HLS PCM, EQ/balance plus independent FFT,
At this earlier checkpoint, Pause/Stop/buffering freeze and resume, grip resize,
1×/2× skin scale, fullscreen,
native F11/Escape message dispatch, close/reopen and owned-helper crash recovery
passed again. No audio-engine, projectM patch or native-renderer source changed.

Short 4.5-second chroma phases measured 14.89/29.55/58.64 FPS for 15/30/60 caps;
helper CPU 2.78/4.17/7.29% of one core. Hidden rendering produced zero frames;
closed helpers were absent. These short samples do not qualify sustained
performance of every external effect.

Evidence remains ignored under `build/community-validation/`: `smoke.json`,
`restart-smoke.json`, `telemetry.json`, `external-*-before.bmp`, `external-*.bmp`,
`imported-managed*.bmp` and `restart-library*.bmp`. Logs are
`build/user-preset-analyze.log`, `user-preset-tests.log`, `user-preset-native.log`.

## Manual acceptance

```powershell
.\build\windows\x64\runner\Release\cross_amp.exe
```

1. Play real music; open preset settings. Import a chosen `.milk`, then a small
   multi-preset folder with PNG/JPEG textures using the actual OS chooser. Search,
   distinguish repeated names, choose and favorite a preset.
2. Close CrossAmp; rename the original source folder; reopen. Verify selection,
   favorites and rendering. Confirm imported-preset removal leaves originals and
   other presets intact. Remove/reimport a deliberately incomplete test copy.
3. Listen while changing EQ/balance. Under the current policy, Pause/Stop keep the
   visible preset animating with zero input; Play restores its audio response.
   Hidden/minimized panels must stop rendering. See the current
   [visualization behavior](community-visualizations.md).
   Resize, fullscreen, close/reopen; music should continue normally.
4. Physically click the renderer and try N/P/arrows/R/L/S/F/F11/Escape, then type
   in search and use arrows there. Exercise mouse dragging and Alt-Tab. Native
   message dispatch passed automatically; physical foreground routing, OS chooser
   gestures, mouse behavior, listening and subjective visual quality remain manual.


## MilkDrop import follow-up — 2026-10-09

The runtime used for this initial qualification was projectM 4.1.8, GLEW 2.2.0, PCM maximum
576 frames/channel. Revision:
`4967dc003e5206d7df3ff447287f7609c47d2343+crossamp-strict-shaders-v3`.
The tested and restored Release `projectM-4.dll` SHA-256 at that milestone was
`ab0ce88acd8b5accc495ee8e6684f90c2415f7be5c40f0fd30ef425a77a79ee2`.
[The pinned patch and provenance](../tests/patches/README.md) preserve strict
shader rejection, expose the first parser cause/transpiled line before the full
source, and resolve random texture aliases across shader stages without changing
preset bytes. A real WGL regression fails on v2 and passes on v3; qualified/plain
aliases and prefix filtering render, while missing prefixes/empty pools reject.

Single-file imports skip unrelated sibling presets during texture scanning.
Imports show progress, permit cancellation before saving, reset filters to reveal
new entries, and display the critical limit/error reason near the import controls.
MilkDrop PSVERSION 4 is correctly recognized as the encoded Shader Model 3.0.
Active `sampler_rand00`–`sampler_rand15` and `texsize_rand00`–`texsize_rand15` need
a copied PNG/JPEG texture pool; import now explains missing pools and prefixes.
The 512-preset library and existing texture/file/depth bounds remain in place.

Final validation: 354 Flutter tests and clean analysis; Rust workspace
114 passed / 19 opt-in ignored, plus the isolated real Stream/FFI capture regression
passed. Rust formatting passed; Clippy retained its existing 8 library / 15 test
warnings. Native tokenizer/parser and WGL random-sampler regressions passed.
The PCM capture rejects buffers containing synthetic pause/decoder-underrun
silence while preserving real decoded silent audio and source-epoch protection.

The full Windows AOT smoke passed 40 initial checks and five checks in a second
actual application process. Its controlled manifest asserts all 32 outcomes:

| Inputs | Actually rendered | Expected rejections |
| --- | ---: | ---: |
| Six pinned external reference presets | 6 | 0 |
| Thirteen local preset copies, no image pool | 3 | 10 |
| The same thirteen unchanged presets, one real pack JPEG | 13 | 0 |

Every successful render used fresh PCM and fresh, nonuniform, changing full-frame
BMP payloads. Each rejected input identified an undeclared random texture symbol
in the native diagnostic, and every candidate recovered to good rendering/fresh
PCM. Buffering now yields inactive audio and an unchanged image/frame counter;
decoded audio resumes normally. Restart/persistence, imported textures, shader
error recovery, EQ/balance/FFT, local and remote streams, lifecycle/fullscreen and
helper-crash isolation passed again. All five owned helpers exited before cleanup;
no cleanup errors; ordinary Release restored. Original local preset SHA-256
values were unchanged. These local assets remain ignored and are not distributed.

Run from the CrossAmp workspace root:

```powershell
.\tests\setup-visualization-backend.ps1
.\tests\run-visualization-parser-tests.ps1
flutter analyze
flutter test
cargo test --manifest-path native/Cargo.toml --workspace
cargo test --manifest-path native/Cargo.toml -p rust_lib_cross_amp gapless::tests::community_lane_rejects_real_stream_underruns_but_keeps_decoded_silence -- --exact --ignored --test-threads=1
.\tests\run-community-visualization-smoke.ps1 -FixtureEncoder C:/path/to/full/ffmpeg.exe -TimeoutSeconds 600
```

The smoke accepts an optional ignored local comparison manifest through
`-ExternalPresetManifest`; it can assert `expected_outcome` and
`expected_error_contains` per candidate. Detailed reports/captures stay in
`build/community-validation/`; comparison inputs in
`build/local-preset-qualification/`; final test logs use `build/preset-import-*.log`.

For a downloaded megapack, import a small working folder containing chosen
`.milk` files and a `textures/` subfolder with bounded PNG/JPEG images. Images
added to the original source after an earlier import require reimporting the
presets, because managed copies are independent. Actual OS chooser gestures,
foreground interaction, listening and subjective visual quality remain manual.

## GLSL compatibility and log following — 2026-10-09

The pinned projectM revision is now
`4967dc003e5206d7df3ff447287f7609c47d2343+crossamp-strict-shaders-v4`.
The dependency DLL SHA-256 is
`1851cbca0f4a2de65c1d991f0c5aedd6bb48ed48319569b73312e0d5da64ff67`;
the canonical patch SHA-256 is
`81547abd073f59bffe276a9aea7708c0dab9a023f48ba5c931b3098f6ed3b540`.
The original upstream archive and imported preset bytes remain unchanged.

`martin - glassworks 2` and `martin - glassworks 3` define HLSL `noise3`
functions whose return types conflict with GLSL built-ins. The generator uses its
existing collision-aware identifier mapping for `noise1` through `noise4`.
`martin - enlighten me` uses Boolean input to `saturate`; the generator now retains
an explicit conversion to the selected float overload, including when the input
contains its own Boolean cast. Generated scalar/vector regression inputs verify
true/false conversion to numeric one/zero; invalid shaders remain rejected.

The unchanged `martin - juggernaut` and `martin - fulldome (flexis fractal distortion)`
already loaded in the isolated v3 renderer. Their apparent prior error association
was caused by a poll receiving the preceding load error before the newly selected
preset command was acknowledged. The service now waits for that acknowledgement
before attributing a load error, handles counter wrap, and still exposes process
death during a pending load.

System Logs follows the tail by default and freezes a bounded reading snapshot
on older navigation. New entries continue collecting; bottom scrolling or
`Folytatás` restores the live tail. Copy uses the displayed snapshot; clear
restores following. Five widget tests exercise navigation, rollover, copy/clear
and lifecycle; three service tests cover pending errors, wrap and process exit.

Validation: 383 Flutter tests passed and analysis was clean. The native parser
and eight final-framebuffer WGL cases passed, including strict rejection and
scalar/vector Boolean one/zero output. All five unchanged reported presets
rendered in an owned standalone helper with the final DLL, advancing frames and
explicit test PCM and producing changing nonblack captures. This probe is
separate from real decoded playback. The integrated Windows AOT run at source
checkpoint `7bf9a9c` passed 45 initial checks and seven checks in a separately
restarted application. All 11 comparison inputs (six pinned references and the
five unchanged reported presets) rendered with advancing real decoded PCM and
changing, nonuniform final-frame captures. Menu toggles, zero-input animation,
hidden/dialog/minimized suspension, imports/removal/persistence, shader recovery,
local and remote playback, EQ/balance/FFT and renderer lifecycle passed again.
The time-driven empty-playlist captures differed in 37,727 pixel bytes with zero
RMS and an unchanged decoded PCM counter.

All seven owned helpers exited before cleanup; there were no cleanup errors. The
ordinary Release entrypoint was restored with the v4 DLL hash above. Evidence
remains ignored under `build/community-validation/`; the integrated build log is
`build/log-shader-native.log`. Scrolling gestures are covered by widget tests;
physical desktop interaction and subjective visual quality remain manual.
