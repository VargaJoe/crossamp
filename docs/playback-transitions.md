# Playback transitions

Status: implemented; Windows automated validation recorded below, with physical music listening still awaiting manual sign-off. This handoff supersedes the original two-mode proposal in [the implementation plan](radio-mix-playback-plan.md). The technical [gapless baseline](gapless-playback.md) remains required in every mode.

## Choose a mode

Open the player menu, then **Transition between tracks**:

| Choice | What you hear |
|---|---|
| Original | The original decoded track content, including authored silence, with no deliberate player-added gap. Use this for continuous albums/live recordings. |
| Crossfade | Beginning/end silence is detected and skipped, then the playable edges overlap using complementary volume ramps. |
| Beat-synced crossfade | Crossfade plus alignment of confidently detected beats, with local tempo correction and pitch-preserving time stretching. If the rhythm cannot be aligned reliably, that transition uses ordinary crossfade and explains why. |

**Transition length** offers **Auto**, plus manual 1, 2, 3, 5, 8 and 10 seconds. Crossfade at 5 seconds is the default when no saved preference exists. Short tracks can shorten the actual overlap; short overlaps often contain too few beats for synchronization. Preferences survive restart, and startup never autoplays. The track-title tooltip shows the selected mode/length, progress or fallback explanation. Auxiliary windows route changes to the single main-window audio owner.

Source files are never rewritten. The detector only removes source-edge quiet runs; it preserves interior pauses. Initial thresholds are -60 dBFS across both channels, 10 ms windows and a minimum 150 ms quiet run, with a 20 ms guard. Quiet music near the threshold is intrinsically ambiguous: choose Original to preserve every source sample. Audible authored fades are overlapped, not classified wholesale as silence.

## Auto transition timing

Select **Transition between tracks → Crossfade**, then **Transition between tracks → Transition length → Auto**. Auto also works with Beat-synced crossfade; short automatically selected overlaps can legitimately fall back to ordinary crossfade. Existing preferences and the missing-preference default of Crossfade at 5 seconds are unchanged.

Auto chooses the overlap from the audio's sustained quiet ending instead of subtracting a fixed number of seconds. It uses decoded source PCM before EQ and output volume, so turning the player down or muting it does not trigger a transition. The existing source-edge silence trimming still applies in both manual and Auto timing.

The native planner examines up to ten seconds of retained tail after decoder EOF confirms that it is really the ending. It requires at least 200 ms of low level in 100 ms stereo windows, using the louder channel's RMS. The entry level must be below both -30 dBFS RMS and 18 dB below the track's sustained reference level. A later rise above the entry threshold plus 6 dB rejects an earlier candidate. The reference itself requires a sustained 500 ms region, so a single loud transient does not establish the comparison level. These are conservative initial constants, not configurable loudness-normalization settings.

Quiet passages followed by a louder return remain inside the song. A uniformly quiet track is not itself a fade. If no trusted terminal drop is found, Auto uses only a short 20 ms de-click overlap rather than inventing a multi-second crossfade. Actual overlaps retain the existing half-track bounds, so short incoming/outgoing tracks may shorten the transition. More than ten seconds of quiet musical ending can begin outside the retained window; this is a bounded local-file heuristic, not semantic end-of-song recognition or live-stream support.

The bridge encodes Auto as `durationMs = 0`; it is shown as **Auto**, never “0 seconds”. Preferences, auxiliary commands and checked menu state preserve this choice. Auto uses the existing maximum manual lookahead/PCM bounds and cancellation path; it adds no new full-file analysis pass.

Auto validation (2026-09-20): **47 Flutter tests**, clean full Flutter analysis and **91 Rust workspace tests** passed (four opt-in tests ignored). Five native Auto cases compare actual mixed PCM and source clocks for different fades, a short linear fade, quiet interiors, steady quiet tracks, the louder stereo channel, a transient reference and hysteresis. Heavy Auto debug fixtures run serially within their module to avoid competing with one another against the unchanged real 200 ms preparation deadline; production timing is not relaxed for tests.

The actual muted Windows Release Auto probe passed auxiliary-window commands, saved zero-duration preferences, checked menu/tooltip state and content-driven timing: two eight-second sources with quiet endings beginning at 5 s and 6 s began overlapping at **5,084 ms and 6,084 ms**. The quiet section at 2–3 s was retained. All six existing manual-mode runs and pause/seek/stop/repeat-fallback/EQ/spectrum checks also passed; shutdown was 25 ms. See `build/recovery-validation/radio-mix-release.json`, `auto-radio-release.log` and `auto-native-final.log`. These numerical/device tests do not replace listening to real music.
## While two tracks overlap

The main title and playlist selection change at the overlap midpoint. The timeline shows position in the original source, so it may start above zero after skipped silence or midpoint handover. Pause freezes both tracks and the ramp. Seek cancels the overlap and seeks the displayed track, including explicitly requested quiet material. Stop/load/manual next/previous cancel prepared work, so it cannot restart later.

Queue edits before the first mixed frame invalidate the planned successor. Once an overlap is audible, its pair stays fixed while other queue changes apply afterward. Removing either audible participant stops playback. Removing an already finished outgoing track does not stop its successor. A setting change finishes any committed overlap smoothly and applies to subsequent preparation.

## What beat synchronization does

The native worker measures local percussive onsets from both channels, follows trusted beat intervals and builds a smooth source-time mapping. Waveform-similarity overlap-add (WSOLA) changes the timing of waveform grains while retaining their original sample spacing; simply changing playback sample rate would also change pitch and is not used for this mode.

Confidence, tempo-ratio and available-window limits are deliberate. Sustained tones, uncertain rhythms, incompatible phase/tempo, or insufficient preparation use ordinary crossfade. This implementation does not recognize musical downbeats, 8/16-bar phrases, keys or separated stems; the label describes beat synchronization, not a complete automatic DJ. It can follow gradual tempo drift within its accepted local timing limits, not arbitrary rubato or every live recording.

Complementary linear volume gains avoid boosting correlated full-scale inputs above their input peak bound before EQ. They do not guarantee constant perceived loudness for different songs; existing EQ boost/clipping behavior is unchanged. Beat detection and WSOLA need listening checks on real material in addition to synthetic numerical evidence.

## Architecture and resource limits

Rust owns all audible timing and queue progression. Flutter publishes settings and displays snapshots. The existing continuous 48 kHz stereo source, EQ and spectrum chain remain across automatic transitions. Only the decoder worker performs file access, silence analysis and mixing; the output callback consumes prepared PCM.

Rolling decoded buffers reuse the playback decoder instead of running a second full-file scan. Buffers and packet counts have fixed bounds independent of file length. The worker checks stop/generation cancellation during decoding and DSP. An explicit notice covers preparation-budget exhaustion or source silence longer than retained lookahead; it must not invent trimmed interior audio. Operating-system file I/O itself cannot be given a hard timing guarantee by this code.

Direct file/folder additions deduplicate sources. The later playlist-document
milestone preserves repeated entries with distinct queue occurrence IDs; native
queue keys must still be unique. Each repeat/overlap participant has its own
native track identity and clock. See [playlist formats](playlist-formats.md).
Constant-format local mono/stereo WAV, FLAC, MP3 and OGG are supported through
the existing decoder, with the same codec-padding/multichannel limitations
recorded in the gapless handoff. The transition measurements below target
Windows; they do not validate Android or streaming transitions.

## Validation and reproduction

The tests distinguish four claims: technical gapless, source-silence removal, actual overlapping PCM, and rendered beat alignment. A UI transition flag alone proves none of the last three.

Initial three-mode evidence at `19cd42a` (before Auto), 2026-09-20: **43 Flutter tests**, clean analysis, **86 Rust workspace tests** passed; four opt-in tests are ignored in the ordinary suite. Existing generated-FRB `frb_expand` warnings remain. Native regressions include committed and completed overlap edits, seek into source silence, paused-seek snapshot replacement, asynchronous device failure during transport, cancellation after consuming a prepared tail, and silent shuffle traversal.

The real Windows Release radio test passed all six runs (two per mode), with no fallback on the reliable faded-percussion fixture. Original took about 20.01 s; Crossfade about 15.03 s; Beat-synced crossfade about 15.14 s. It also verified pause/seek/stop during overlap, one-track repeat with uncertain-rhythm fallback, persisted auxiliary-window commands, checked menus, source clocks and EQ/spectrum. Shutdown was **36 ms**. Output was muted; this is device/bridge verification, not listening sign-off.

Process measurements on the same host, spectrum enabled throughout:

| Mode | Mean CPU, percent of one logical core | Peak private bytes across its two runs |
|---|---:|---:|
| Original | 14.70% | 117,538,816 |
| Crossfade | 15.82% | 119,996,416 |
| Beat-synced crossfade | 14.88% | 120,164,352 |

This host has 12 logical processors. These are short sequential whole-process measurements, including UI, spectrum and decoder work, not isolated DSP benchmarks or proof that beat synchronization is cheaper than crossfade. They do not establish a long-session memory plateau or CPU non-regression against another release. Rolling PCM caps are independent of file length; maximum lookahead is 20 seconds, and outgoing buffers are reduced before incoming/DSP buffers coexist. The bounded transition working set is approximately 15.6 MB of PCM including the output queue, excluding decoder/device/metadata allocations.

Local machine-readable reports: `build/recovery-validation/radio-mix-release.json` and `.cpu.json`. Generated fixtures and reports are ignored; the scripts recreate them.

Final baseline regressions also passed: WAV/FLAC/MP3/OGG yielded **0 inserted samples / 0.000 ms** in Original; the real gapless transport/queue/EQ/spectrum run shut down in 29 ms. Three panel runs shut down in 16/10/10 ms. The six-skin visualizer run measured 87 ms response, 0.6124% whole-machine CPU delta and 14 ms shutdown; screenshots were inspected. This single Original-mode run passes the existing 3% guard and is below the historical 1% target, but is not a controlled cross-version CPU comparison.

The visualizer latency fixture now explicitly selects Original, because its fixed source-time marker requires preserving the authored 500 ms leading silence. An earlier run with the new default Crossfade observed the first lit UI frame late (534 ms offset); trimming leaves only 20 ms before the first tone, so that run does not establish mixing-mode startup visualization latency. Independent exact-PCM/source-clock tests passed in both mixing modes. Radio-mode tests verify spectrum activity through transitions, not a separate sub-100 ms startup guarantee.

Optimized, paced native rendering of the same two source fixtures produced:

| Mode | Output stereo frames at 48 kHz | Preparation wall time | Inserted silence samples | Fallback notices |
|---|---:|---:|---:|---:|
| Original | 768,000 (16 s) | 1.488 ms | 0 | 0 |
| Crossfade | 528,000 (11 s) | 11.053 ms | 0 | 0 |
| Beat-synced crossfade | 528,480 (11.01 s) | 11.350 ms | 0 | 0 |

The matching WAVs and `measurements.json` are generated under `build/radio-mix-evidence/`. Exact PCM tests separately compare trimmed source offsets and complementary overlapping gains against the reference signal. Beat stretching can change output duration, as shown above. Eleven optimized DSP tests passed: independently located rendered pulse peaks matched 11 of 12 outgoing beats in the accepted subset with median 4.583 ms and maximum 5.146 ms error on the varying-tempo synthetic fixture. Pitch checks cover a 440 Hz tone at both faster and slower time mappings; stationary/beating tones are rejected as unreliable rhythm. A maximum ten-second synthetic beat transition rendered in 42.93 ms on this host. These fixture-specific results do not guarantee every musical transition.

```powershell
.\tests\run-tests.ps1 -SkipPubGet
.\tests\run-gapless-smoke.ps1
.\tests\run-radio-mix-smoke.ps1
.\tests\run-release-smoke.ps1
.\tests\run-visualizer-smoke.ps1
```

Render reproducible PCM without an output device:

```powershell
$env:CROSSAMP_MIX_EVIDENCE_DIR = Join-Path (Get-Location) 'build/radio-mix-evidence'
cargo test --release --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp radio_mix_render_measurement -- --ignored --nocapture
cargo test --release --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp transition_dsp::tests -- --nocapture
```

The radio-mix Release test uses actual bridge/device playback with muted output, runs each mode twice on the same faded percussive fixtures, and checks menu choices, source-time handover, overlap pause/seek/stop, auxiliary commands, preference persistence and spectrum. It records per-mode process CPU/private bytes separately from numerical DSP tests, then restores the normal Release executable.

Manual listening: compare a fade-plus-silence pair in all three modes; use clearly percussive songs with nearby tempos for beat synchronization, then an ambiguous/ambient pair to verify the explained fallback. Try 1/5/10-second transitions, pause/seek and queue edits around midpoint, and a continuous album in Original. Listen for cut attacks, dead air, doubled drums, pitch changes and loudness dips. Muted automation is not a physical-output listening sign-off.

## Historical PR #7 review and final verification

The full PR review on 2026-09-20 fixed five regression classes: startup and shutdown preference ordering, obsolete skin application after asynchronous resize, 44.1 kHz resampler phase changes after queue edits, stale overlap telemetry after stop/device failure, and bass pitch drift during beat synchronization. Targeted tests reproduce these cases. The smoke harness also closes its own test process before restoring the normal executable after a failure.

The final standard gate passes **51 Flutter tests**, clean full Flutter analysis, and **96 Rust workspace tests** (four opt-in tests ignored). All **12 optimized DSP tests** pass. Independent pulse matching measures median **2.583 ms**, maximum **6.604 ms** error in the accepted synthetic subset. Pitch/RMS/stereo tests cover 20–12,000 Hz at both slower and faster mappings. The bounded WSOLA phase search now spans ±25 ms, using a hierarchical search; the ten-second synthetic transition took **76.487 ms** in this test run. This is fixture-specific wall time, not an isolated real-time performance guarantee. Earlier measurements below retain their identified historical revision.

A new native visualization regression produces nonzero bands at source 530 ms after trimming playback to 480 ms. This rules out the previously suspected half-second capture delay in that native fixture; it does not establish mixing-mode UI startup latency. Physical listening and the broader long-session performance matrix remain release qualification work.

The final actual Windows Release radio probe passes all six mode runs without fallback on the reliable rhythm fixture, overlap pause/seek/stop, repeat fallback, checked menus, auxiliary preferences and EQ/spectrum. Auto follows the two quiet endings at **5,094 / 6,084 ms** while retaining the interior pause; shutdown is **30 ms**. Output is muted; this verifies the device/bridge path, not physical listening.

The final Original-mode WAV/FLAC/MP3/OGG measurement again reports zero player-added samples. The actual gapless Release test passes sequence, queue edits/removal, shuffle/repeat, next/previous, pause/seek/stop and EQ/spectrum. Three EQ/playlist open-hide-reopen runs pass with 17/10/16 ms shutdown. The normal Release executable is restored in the CrossAmp workspace.

The historical review recommended PR #7 for merge into develop after its fixes
and verification. That recommendation qualified the reviewed transition slice,
not a current release or physical listening. Named EQ presets were completed in
a later change; current readiness remains in [the roadmap](implementation-tasks.md)
and [release gates](release-readiness.md).

Logs: `build/recovery-validation/pr-review-tests.log`, `pr-review-dsp-release.log`, `pr-review-radio-release.log`, `pr-review-gapless-release.log` and `pr-review-panels-release.log`.
## Code map

- `native/audio_engine/src/transition_dsp.rs`: edge-analysis reference, beat detector, smooth source mapping, WSOLA and rendered-signal tests.
- `native/audio_engine/src/mix_stream.rs`: bounded live decks, source-edge trimming, mix preparation and cancellation.
- `native/audio_engine/src/gapless.rs`: continuous source, queue ownership, overlap clocks and native integration tests.
- `native/audio_engine/src/mix_review_tests.rs`: independent exact-boundary/queue/seek regressions.
- `native/audio_engine/src/player.rs`, `api/player.rs`: configuration and snapshot bridge.
- `lib/services/player_controller.dart`, `player_session.dart`: persistence, native commands, checked menu and window synchronization.
- `tool/radio_mix_smoke.dart`, `tests/run-radio-mix-smoke.ps1`: Windows Release verification.

See [Story06](stories/story06-gapless-playback-equalizer.md) and [roadmap](implementation-tasks.md). Named EQ presets were completed in the later foundation-completion change.
