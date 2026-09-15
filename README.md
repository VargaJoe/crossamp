# CrossAmp

A Flutter + Rust music player rebuilding the classic Winamp 2.x desktop experience.

## Current recovery milestone

- Classic `.wsz` skins on separate main, equalizer and playlist windows.
- Skin bitmap controls, `numbers.bmp` / `nums_ex.bmp`, playlist colors and safe fallbacks for missing optional sprites.
- Toggle and move auxiliary windows, edge snapping, attached group movement, windowshade, 1x / 2x scale.
- Local MP3, FLAC, WAV and OGG Vorbis playback through rodio, with pause, seek, stop, volume and a real 10-band equalizer.
- File/folder import, queue reorder/remove, shuffle/repeat and saved queue/preferences. Startup never autoplays.

Windows is the validation target for this milestone. Linux runner support is implemented but not validated on Linux. Android and macOS are not validated. Modern Winamp skins (`.wal`), gapless playback, spectrum analysis, streaming services and AI features remain future work. Compatibility is checked against six local classic skins; arbitrary skin compatibility is not guaranteed.

## Build

Validated toolchain: Flutter 3.32.1 / Dart 3.8.1, Rust 1.96.0, Visual Studio C++ desktop tools. Generated Flutter Rust Bridge bindings are included (version 2.12.0).

```powershell
flutter pub get
flutter run -d windows
# Distributable output includes the entire Release directory, not just the EXE:
flutter build windows --release
```

After changing bridge API signatures:

```powershell
cargo install flutter_rust_bridge_codegen --version 2.12.0 --locked
flutter_rust_bridge_codegen generate
```

## Validate

```powershell
.\tests\run-tests.ps1
```

This checks analysis, Flutter unit/widget tests and Rust workspace tests, stopping on errors. A working audio output device is needed for the optional native device test and desktop integration test. See [the recovery handoff](docs/classic-player-recovery.md) for exact commands, implementation boundaries and manual checks. [The original audit](docs/validation-2026-09-14-hu.md) describes the pre-recovery state.

## Code map

- `lib/services/player_controller.dart`: queue, commands, persistence, native backend.
- `lib/services/player_session.dart`: native windows, state synchronization and skin selection.
- `lib/ui/skin/skin_panels.dart`: classic main / EQ / playlist controls.
- `native/audio_engine/src/player.rs`: streaming playback and equalizer.
- `native/skin_engine/src/parser.rs`: bounded WSZ archive decoding.

The repository's earlier architecture and story documents include planned capabilities; the recovery handoff is the current implementation status.
