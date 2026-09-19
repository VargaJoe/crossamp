# Story06 — native gapless playback

## Behavior and ownership

Rust owns playback progression, next/previous selection, shuffle and repeat. Flutter owns the editable playlist metadata and publishes the complete ordered path list and modes in one command. Its 250 ms poll updates the displayed track and position; it never starts the next file after EOF. Auxiliary windows still route commands through the main Flutter controller.

The decoder worker reads and converts local files into a bounded PCM buffer. A continuous 48 kHz stereo source feeds the existing EQ, PCM analyzer and output player. Automatic transitions retain their filter/capture history and output device. Files are opened and decoded outside the device callback. The callback consumes prepared samples and uses a nonblocking queue handoff; unavailable samples produce counted silence, never a blocking filesystem read.

Queue edits invalidate prepared future audio by generation while preserving the current track's samples and position. The native boundary and queue edit are serialized so removing a track that has just become current stops it even when Flutter's displayed selection is stale. Load, seek and stop discard the previous prepared stream. Pause retains it. Failed next-file preparation reports an error instead of skipping unpredictably or looping forever.

## Measurement and evidence

Validation is in progress on `feature/story06-gapless`. Do not treat this checkpoint as merge-ready.

The native `gapless_boundary_measurement` compares continuous output with individually decoded and resampled reference PCM. Player-inserted silence is measured separately from samples already present in decoded files. Source silence is retained: this feature does not trim intentional silence, perform crossfades, or infer missing encoder padding metadata.

The Windows Release smoke separately exercises the real Rust bridge and audio device, UI track reconciliation, repeat, pause, seek, stop, EQ and spectrum. UI timestamps cannot prove a sub-5 ms gap. Neither test measures physical speaker/DAC latency or guarantees playback under arbitrary disk stalls or system overload.

## Reproduce

```powershell
.\tests\run-tests.ps1 -SkipPubGet
.\tests\run-gapless-smoke.ps1
.\tests\run-release-smoke.ps1
.\tests\run-visualizer-smoke.ps1
```

On a fresh worktree, run `flutter pub get` and `dart pub get --directory rust_builder/cargokit/build_tool` first. The visualizer smoke uses six local, ignored `sample/*.wsz` files. Generated reports and WAVs remain under ignored `build/recovery-validation/`. Each Release script restores the normal application build in `finally`.

Native PCM measurement without a physical device:

```powershell
cargo test --release --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp gapless_boundary_measurement -- --nocapture
```

## Joe's manual smoke

1. Open consecutive tracks from a gapless album and listen across a boundary; check the title, selection and time restart together.
2. Toggle repeat and shuffle; try previous/next. Reorder or remove the upcoming track shortly before a boundary.
3. Pause/resume, seek near the end, then stop. A prepared track must not restart playback after stop.
4. Change EQ during playback; keep the spectrum visible across a transition. Open/hide/reopen EQ and playlist, change skin, then exit.

## Scope and code map

Windows local files are the validation target. The Rust core is reusable on Android; Android builds, lifecycle/audio focus and mobile UI are a separate milestone. Named EQ presets and streaming remain outside this change. Story06 remains partial until its preset criteria are delivered.

- `native/audio_engine/src/gapless.rs`: bounded decoder worker, native queue and PCM boundary tests.
- `native/audio_engine/src/player.rs`: transport, output ownership, continuous EQ/analyzer pipeline.
- `native/audio_engine/src/api/player.rs`: queue/navigation bridge.
- `lib/services/player_controller.dart`: editable metadata, serialized commands and native snapshot adoption.
- `tool/gapless_smoke.dart`, `tests/run-gapless-smoke.ps1`: real Windows Release verification.

See [roadmap](implementation-tasks.md), [Story06](stories/story06-gapless-playback-equalizer.md), [recovery](classic-player-recovery.md) and [spectrum](spectrum-analyzer.md).
