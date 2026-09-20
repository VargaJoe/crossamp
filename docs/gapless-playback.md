# Story06 — native gapless playback

**Scope:** This document preserves the technical gapless baseline and its 2026-09-19 evidence. Original, Crossfade and Beat-synced crossfade are now implemented; see [playback transitions](playback-transitions.md) for their behavior and current validation record. The historical measurements below use Original semantics and do not prove source-silence removal, overlapping PCM or beat alignment. Physical music listening and broader transition performance qualification remain open.

## Behavior and ownership

Rust owns playback progression, next/previous selection, shuffle and repeat. Flutter owns the editable playlist metadata and publishes the complete ordered path list and modes in one command. Its 250 ms poll updates the displayed track and position; it never starts the next file after EOF. Auxiliary windows still route commands through the main Flutter controller.

In Original mode, the decoder worker reads and converts local files into a bounded PCM buffer. The PCM lookahead is bounded to roughly 500 ms plus one decoded chunk, with a separate 256-chunk cap for very short files. Mixing modes additionally retain bounded rolling transition buffers and reuse the playback decoder for edge analysis, without a full-file analysis cache. A continuous 48 kHz stereo source feeds the existing EQ, PCM analyzer and output player. Automatic transitions retain their filter/capture history and output device. Files are opened and decoded outside the device callback. The callback consumes prepared samples and uses a nonblocking queue handoff; unavailable samples produce counted silence, never a blocking filesystem read.

Queue edits invalidate prepared future audio by generation while preserving the current track's samples and position. The native boundary and queue edit are serialized so removing a track that has just become current stops it even when Flutter's displayed selection is stale. Load, seek and stop discard the previous prepared stream. Pause retains it. Failed next-file preparation reports an error instead of skipping unpredictably or looping forever.

## Measurement and evidence

Measured on Windows, 2026-09-19, using optimized Rust and a 1 ms paced device-less callback. Four independently opened tracks per format exceed the 500 ms startup buffer and exercise rolling worker refill. The content sequence matches the standalone decoded/resampled reference sample-for-sample.

| Fixture | Reference samples per track (48 kHz stereo) | Four-track content samples | Inserted silence | Longest inserted run |
|---|---:|---:|---:|---:|
| PCM WAV | 24,000 | 96,000 | 0 samples / 0.000 ms | 0 samples |
| FLAC | 24,000 | 96,000 | 0 samples / 0.000 ms | 0 samples |
| MP3 (LAME fixture with trim metadata) | 24,000 | 96,000 | 0 samples / 0.000 ms | 0 samples |
| OGG Vorbis | 25,774 | 103,096 | 0 samples / 0.000 ms | 0 samples |

The <5 ms **player-added** silence criterion passes for these fixtures. Decoder gapless mode is enabled. The Vorbis decoder emits 1,774 additional interleaved samples per track compared with the 250 ms PCM original (about 18.48 ms); this is retained in the reference, not attributed to the player. It is not a claim that every extra sample is silence or that arbitrary Vorbis albums are sample-perfect. MP3 trimming is only evidenced for the generated tagged fixture; files without usable encoder delay/padding metadata may retain their encoded padding.

Additional regressions cover 100 one-millisecond tracks without status polling, bounded short-track repeat, an 8 kHz mono to 48 kHz stereo boundary, nonflat EQ history across a boundary, queue edits/removal after unpolled advancement, invalid/empty successors, seek/stop, pause and stereo alignment under contention. Constant-format mono/stereo files are supported. More than two channels and decoder-reported mid-file sample-rate/channel changes are rejected visibly; chained-container compatibility is not claimed.

Validation: **32 Flutter tests, clean analysis, 61 Rust workspace tests passed** (three environment/benchmark tests remain opt-in). The actual Windows Release gapless smoke passed automatic sequence, UI reconciliation, repeat, shuffle, reordered next selection, previous, current removal, pause/seek/stop and post-EQ spectrum; shutdown was **29 ms**. Three separate panel open/hide/reopen runs passed with **10 / 15 / 10 ms** shutdown. The normal Release build was restored after each smoke.

Visualizer regression: six skins and inspected screenshots passed. Final spectrum response was **67 ms** against the native timeline, with **1.0113%** whole-machine on/off CPU delta (12.1357% of one core on this 12-logical-processor host). Exact duplicate channel windows now skip redundant FFTs after mono-to-stereo normalization; distinct/antiphase channel tests remain independent.

Two earlier gapless runs measured 1.0673% / 1.2354%; an isolated same-host `27f6e85` develop run measured 0.1954%, with substantially different off-phase CPU costs. These runs pass the existing 3% smoke guard, but **do not establish CPU non-regression or reaffirm Story07's original <1% CPU target**. The known redundant FFT work is fixed; broader process/UI CPU variability remains an explicit validation limitation, not a claim of equivalent performance. Baseline artifacts are retained locally under `build/visualizer-baseline/build/recovery-validation/`.

The historical review found no blocking functional issue for the documented Windows technical gapless baseline. Its merge recommendation covered only that baseline. Joe chose to keep the fix and implement the transition modes on this branch. Current feature readiness and evidence are tracked in [playback transitions](playback-transitions.md); merge and main promotion remain manual.

The native `gapless_boundary_measurement` compares Original-mode continuous output with individually decoded and resampled reference PCM. Player-inserted silence is measured separately from samples already present in decoded files. Original retains source silence and performs no crossfade; mixing modes have their own numerical and Release tests. No mode infers missing encoder padding metadata.

The Windows Release smoke separately exercises the real Rust bridge and audio device, UI track reconciliation, repeat, pause, seek, stop, EQ and spectrum. UI timestamps cannot prove a sub-5 ms gap. Neither test measures physical speaker/DAC latency or guarantees playback under arbitrary disk stalls or system overload.

## Reproduce

```powershell
.\tests\run-tests.ps1 -SkipPubGet
.\tests\run-gapless-smoke.ps1
.\tests\run-release-smoke.ps1
.\tests\run-visualizer-smoke.ps1
```

On a fresh worktree, run `flutter pub get` at the repository root, then `dart pub get` inside `rust_builder/cargokit/build_tool/`. The visualizer smoke uses six local, ignored `sample/*.wsz` files. Generated reports and WAVs remain under ignored `build/recovery-validation/`. Each Release script restores the normal application build in `finally`.

Native PCM measurement without a physical device:

```powershell
cargo test --release --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp gapless_boundary_measurement -- --nocapture
```

## Joe's manual smoke

1. Select **Player menu → Transition between tracks → Original**, then open consecutive tracks from a gapless album and listen across a boundary; check the title, selection and time restart together. Original must be selected explicitly because a missing preference now defaults to Crossfade at 5 seconds.
2. Toggle repeat and shuffle; try previous/next. Reorder or remove the upcoming track shortly before a boundary.
3. Pause/resume, seek near the end, then stop. A prepared track must not restart playback after stop.
4. Change EQ during playback; keep the spectrum visible across a transition. Open/hide/reopen EQ and playlist, change skin, then exit.

## Scope and code map

Windows local files are the validation target. The Rust core is reusable on Android; Android builds, lifecycle/audio focus and mobile UI are a separate milestone. Named EQ presets and streaming remain outside this baseline change. Story06 remains partial: transition modes are implemented, but physical music listening, broader performance qualification and named presets remain outstanding. Current numerical gates pass 43 Flutter and 86 Rust tests, with four Rust tests ignored/opt-in; these counts supersede the historical baseline counts above without rewriting its dated Release measurements.

- `native/audio_engine/src/gapless.rs`: bounded decoder worker, native queue and PCM boundary tests.
- `native/audio_engine/src/player.rs`: transport, output ownership, continuous EQ/analyzer pipeline.
- `native/audio_engine/src/api/player.rs`: queue/navigation bridge.
- `lib/services/player_controller.dart`: editable metadata, serialized commands and native snapshot adoption.
- `tool/gapless_smoke.dart`, `tests/run-gapless-smoke.ps1`: real Windows Release verification.

See [roadmap](implementation-tasks.md), [Story06](stories/story06-gapless-playback-equalizer.md), [recovery](classic-player-recovery.md) and [spectrum](spectrum-analyzer.md).
