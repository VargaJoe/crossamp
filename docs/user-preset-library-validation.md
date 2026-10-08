# User preset library validation — 2026-10-07

The existing managed-copy importer and isolated projectM renderer support user
effects without adding assets to the base program. This milestone fixes full-list
truncation and saved-row recovery, adds search/package labels/import summaries and
confirmed removal, and qualifies six external presets through the production
Windows audio/render path. No external preset or texture is tracked or bundled.

## Reproduce

Run these commands from the CrossAmp workspace root with Flutter, Python and
OpenSSL on PATH. If a tool is outside PATH, pass its executable path with
`-Flutter`, `-Python` or `-OpenSsl` to the smoke runner.

```powershell
.\tests\setup-user-preset-examples.ps1
flutter analyze
flutter test
.\tests\run-community-visualization-smoke.ps1 -TimeoutSeconds 360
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
Pause/Stop/buffering freeze and resume, grip resize, 1×/2× skin scale, fullscreen,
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
3. Listen while changing EQ/balance; Pause/Stop must freeze and Play must resume.
   Resize, fullscreen, close/reopen; music should continue normally.
4. Physically click the renderer and try N/P/arrows/R/L/S/F/F11/Escape, then type
   in search and use arrows there. Exercise mouse dragging and Alt-Tab. Native
   message dispatch passed automatically; physical foreground routing, OS chooser
   gestures, mouse behavior, listening and subjective visual quality remain manual.
