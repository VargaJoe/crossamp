# Playback transitions

Status: implementation complete in source; final Windows validation in progress. This handoff supersedes the original two-mode proposal in [the implementation plan](radio-mix-playback-plan.md). The technical [gapless baseline](gapless-playback.md) remains required in every mode.

## Choose a mode

Open the player menu, then **Transition between tracks**:

| Choice | What you hear |
|---|---|
| Original | The original decoded track content, including authored silence, with no deliberate player-added gap. Use this for continuous albums/live recordings. |
| Crossfade | Beginning/end silence is detected and skipped, then the playable edges overlap using complementary volume ramps. |
| Beat-synced crossfade | Crossfade plus alignment of confidently detected beats, with local tempo correction and pitch-preserving time stretching. If the rhythm cannot be aligned reliably, that transition uses ordinary crossfade and explains why. |

**Transition length** offers 1, 2, 3, 5, 8 and 10 seconds. Crossfade at 5 seconds is the default when no saved preference exists. Short tracks can shorten the actual overlap; short overlaps often contain too few beats for synchronization. Preferences survive restart, and startup never autoplays. The track-title tooltip shows the selected mode/length, progress or fallback explanation. Auxiliary windows route changes to the single main-window audio owner.

Source files are never rewritten. The detector only removes source-edge quiet runs; it preserves interior pauses. Initial thresholds are -60 dBFS across both channels, 10 ms windows and a minimum 150 ms quiet run, with a 20 ms guard. Quiet music near the threshold is intrinsically ambiguous: choose Original to preserve every source sample. Audible authored fades are overlapped, not classified wholesale as silence.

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

The importer already deduplicates paths; the native API rejects duplicate queue paths. Each repeated playback occurrence still has its own native track identity and clock. Constant-format local mono/stereo WAV, FLAC, MP3 and OGG are supported through the existing decoder, with the same codec-padding/multichannel limitations recorded in the gapless handoff. Windows is the validation target; this does not validate Android or streaming.

## Validation and reproduction

Final evidence will be recorded after all integration gates pass. The tests distinguish four claims: technical gapless, source-silence removal, actual overlapping PCM, and audible beat alignment. A UI transition flag alone proves none of the last three.

```powershell
.\tests\run-tests.ps1 -SkipPubGet
.\tests\run-gapless-smoke.ps1
.\tests\run-radio-mix-smoke.ps1
.\tests\run-release-smoke.ps1
.\tests\run-visualizer-smoke.ps1
```

The radio-mix Release test uses actual bridge/device playback with muted output, runs each mode twice on the same faded percussive fixtures, and checks menu choices, source-time handover, overlap pause/seek/stop, auxiliary commands, preference persistence and spectrum. It records per-mode process CPU/private bytes separately from numerical DSP tests, then restores the normal Release executable.

Manual listening: compare a fade-plus-silence pair in all three modes; use clearly percussive songs with nearby tempos for beat synchronization, then an ambiguous/ambient pair to verify the explained fallback. Try 1/5/10-second transitions, pause/seek and queue edits around midpoint, and a continuous album in Original. Listen for cut attacks, dead air, doubled drums, pitch changes and loudness dips. Muted automation is not a physical-output listening sign-off.

## Code map

- `native/audio_engine/src/transition_dsp.rs`: edge-analysis reference, beat detector, smooth source mapping, WSOLA and rendered-signal tests.
- `native/audio_engine/src/mix_stream.rs`: bounded live decks, source-edge trimming, mix preparation and cancellation.
- `native/audio_engine/src/gapless.rs`: continuous source, queue ownership, overlap clocks and native integration tests.
- `native/audio_engine/src/mix_review_tests.rs`: independent exact-boundary/queue/seek regressions.
- `native/audio_engine/src/player.rs`, `api/player.rs`: configuration and snapshot bridge.
- `lib/services/player_controller.dart`, `player_session.dart`: persistence, native commands, checked menu and window synchronization.
- `tool/radio_mix_smoke.dart`, `tests/run-radio-mix-smoke.ps1`: Windows Release verification.

See [Story06](stories/story06-gapless-playback-equalizer.md) and [roadmap](implementation-tasks.md). Named EQ presets remain separate unfinished Story06 work.
