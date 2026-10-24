# CrossAmp

A Flutter + Rust music player rebuilding the classic Winamp 2.x desktop experience.

**CrossAmp — Classic player feel, new platforms.**

The first Windows x64 / Android ARM64 distribution is under [partial local release preparation](docs/release-readiness.md), version 0.1.0-rc.1. The original Signal gate brand is approved; public publication remains blocked by explicit device/legal/hosting gates. [Exact local artifacts and validation](docs/release-validation.md) · [Licences](docs/release-licenses.md) · [Privacy](docs/privacy.md) · [HU/EN download site](website/README.md).

Start with the [documentation index](docs/README.md) for the code map, build/test
guides, current support and historical proof. Current feature status and open
acceptance work: [Implementation roadmap](docs/implementation-tasks.md).

The repository cleanup continues on release-readiness PR #13. Its
[redacted audit and action list](docs/repository-cleanup.md) covers documentation,
sensitive content/history, GitHub surfaces and repository organization. Historical
machine-path references and the public source route still need a publication
decision; repository visibility remains private.

## Current desktop milestone

- Classic `.wsz` skins on separate main, equalizer and playlist windows.
- Skin bitmap controls, `numbers.bmp` / `nums_ex.bmp`, playlist colors and safe fallbacks for missing optional sprites.
- Toggle and move auxiliary windows, edge snapping, attached group movement, windowshade, 1x / 2x scale.
- Local MP3, FLAC, WAV and OGG Vorbis playback through rodio, with pause, seek, stop, volume and a real 10-band equalizer.
- Typed mixed local/HTTP media/live queues, a separate Add stream dialog, and actual HTTP/HTTPS, ICY and HLS audio playback. See the [qualified support matrix and setup](docs/remote-media-sources.md).
- Real PCM spectrum: 20 bars with peak hold, skin `viscolor.txt` colors, click to toggle, clearing on pause/stop.
- Windows MilkDrop through projectM 4.1.8 in a skinned, resizable panel: licensed starter presets, bounded `.milk`/folder and texture import, fullscreen, favorites, lock and timed random switching. Separate skinned preset settings and System Logs join EQ/playlist in snapping and Attach. See [architecture, compatibility and validation](docs/community-visualizations.md).
- File/folder import, queue reorder/remove, shuffle/repeat and saved queue/preferences. Startup never autoplays.
- Choose replacement and play, append and play, or append while keeping playback for files, folders and streams; see [source addition modes](docs/source-addition-modes.md).
- Keyboard/range/multiple playlist selection and batch deletion; resize from the bottom-right grip with nearby panel-size and edge snapping. Visible visualizations keep animating with zero audio input on Pause/Stop; hidden or minimized panels stop rendering. The player menu groups all five windows as checked open/close toggles.
- Winamp M3U/M3U8/PLS import/export preserving repeated entries, real stereo balance and input bitrate/sample-rate/channel indicators. See [classic workflow](docs/classic-workflow.md) and [playlist format rules](docs/playlist-formats.md).
- Pre-load title, artist, album and duration extraction with filename fallback.
- Named EQ presets through the EQ window's **PRESETS** menu, including built-in Flat plus save, replace and delete.
- Original, Crossfade and Beat-synced crossfade modes in **Player menu → Transition between tracks**. Crossfade at 5 seconds is the default; Auto (sustained quiet ending) and manual 1/2/3/5/8/10-second settings persist, and the track-title tooltip explains uncertain-beat fallback.

Windows is the validation target for this milestone. Linux runner support is implemented but not validated on Linux. Android has bounded, historical API33 original-skin/native-PCM proof; final release/device acceptance remains partial. macOS is not validated. Technical gapless playback and radio-style transitions are implemented; [gapless evidence and codec limits](docs/gapless-playback.md) distinguish inserted silence from source padding. See the [playback transitions handoff](docs/playback-transitions.md) for silence removal, overlap, beat synchronization and current validation evidence. Physical music listening and broader performance qualification remain pending. Modern Winamp skins (`.wal`), account-based streaming services and AI features remain future work. Compatibility is checked against six local classic skins; arbitrary skin compatibility is not guaranteed.

## Build

Run the build and validation commands in this documentation from the CrossAmp
workspace root. Keep command-line tools on PATH; the community smoke runner also
accepts explicit executable paths through `-Flutter`, `-Python` and `-OpenSsl`.

Validated toolchain: Flutter 3.32.1 / Dart 3.8.1, Rust 1.96.0, Visual Studio C++ desktop tools. Generated Flutter Rust Bridge bindings are included (version 2.12.0).

```powershell
flutter pub get
# Docker Linux containers + Python 3.12+; exact toolchain/setup: docs/ffmpeg-source-build.md
python tools/build_ffmpeg_source.py --output build/ffmpeg-source --build --package
powershell -File tests/setup-remote-backend.ps1
powershell -File tests/setup-visualization-backend.ps1
flutter run -d windows
# Local build output includes the entire Release tree, not just the EXE:
flutter build windows --release
```

For distribution, use the [release packaging process](docs/release-readiness.md)
to stage the pinned runtime, notices and source materials. A raw build directory
is not a qualified release package.

After changing bridge API signatures:

```powershell
cargo install flutter_rust_bridge_codegen --version 2.12.0 --locked
flutter_rust_bridge_codegen generate
```

## Validate

```powershell
.\tests\run-tests.ps1
.\tests\run-gapless-smoke.ps1
.\tests\run-radio-mix-smoke.ps1
.\tests\run-community-visualization-smoke.ps1 -FixtureEncoder C:/path/to/full/ffmpeg.exe
```

This checks analysis, Flutter unit/widget tests and Rust workspace tests, stopping on errors. A working audio output device is needed for the optional native device test and desktop integration test. See [the recovery handoff](docs/classic-player-recovery.md) for exact commands, implementation boundaries and manual checks. See [spectrum implementation and validation](docs/spectrum-analyzer.md) for Release performance checks and the merge checklist. [The original audit](docs/validation-2026-09-14-hu.md) describes the pre-recovery state.

## Code map

- `lib/services/player_controller.dart`: queue, commands, persistence, native backend.
- `lib/services/player_session.dart`: native windows, state synchronization and skin selection.
- `lib/ui/skin/skin_panels.dart`: classic main / EQ / playlist controls.
- `lib/ui/skin/spectrum_analyzer.dart`: spectrum painting and polling.
- `native/audio_engine/src/visualizer.rs`: bounded PCM capture and FFT.
- `native/audio_engine/src/player.rs`: streaming playback and equalizer.
- `native/skin_engine/src/parser.rs`: bounded WSZ archive decoding.

The roadmap and each story distinguish implemented behavior from remaining acceptance work; recovery and spectrum handoffs hold validation evidence. PRs target `develop`; the maintainer promotes `main` manually after validation.

## Android status

Android has a mobile layout, classic skin panels, visualization navigation and
bounded physical API 33 evidence, recorded against specific earlier
APKs in the [phone proof](docs/android-phone-proof.md). This local release
candidate uses the approved `app.crossamp.player` identity and a production key.
Its final playback, state-preserving upgrade and device acceptance are recorded
separately in the [release validation ledger](docs/release-validation.md).
Android remote audio is unsupported. Other phones, real 16 KiB devices, broader
lifecycle/interruptions and arbitrary skin/preset compatibility remain
unqualified; successful build/signature/alignment checks do not establish them.
