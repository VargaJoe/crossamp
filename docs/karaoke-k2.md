# Karaoke K2 — editing and practice

Open **Player menu → Karaoke** on Windows or **More → Karaoke settings** on
Android. The operator chooses a local queue entry. The preview and detached
stage follow the recording playing on the main player. Start with **Play
selected** if the two differ. No network account or lyric service is needed.

## 1. Prepare lyrics

1. Choose **Edit lyrics…**. Start from a saved sheet, import a plain UTF-8
   file first, or add lines with **+**. Use the pencil to correct text or
   enter the source time. Line actions allow insertion and deletion.
2. Select the first line. Play or pause the recording with the transport in
   the editor. Tap **Stamp & next** as each line starts. The tap samples the
   audio owner's current source position, including when tempo is changed.
3. **Save in app** creates an offline revision for that recording. A timed
   prefix followed by untimed lines can be resumed later. A stale editor
   cannot replace a newer revision. The editor keeps the recording correction
   separate from the timestamps.
4. Once every line has a time, **Export new LRC…** writes a UTF-8 copy.
   Choose a new name. Windows uses exclusive creation. Android uses the
   system document creator. Export and app save are separate actions.
   To verify, reopen the copy and compare the timestamps after restarting.

[Word timing](karaoke-word-timing.md) comes from explicit enhanced LRC
intervals. Editing an individual line or cutting across its interval reduces
that line to line timing. Ordinary LRC and plain text remain supported.

## 2. Repeat a section

With a finite local recording playing or paused, open **Practice**.
**Mark A** takes the start from the current source position. **Mark B**
sets the exclusive end and returns to A. Leave at least 100 ms between
marks. **Repeat a line…** lists timed lines. Select one to loop from its
corrected start to the next distinct start or the end of the track. Lines
at the same time share one interval. Display delay only moves the screen.

Pause freezes the position. Seeking inside the interval moves within the
pass. Seeking outside returns to A. **Clear loop** preserves the current key
and tempo. Stop or changing recordings clears practice. While practicing,
playback stays on the current recording and does not mix in a successor.
The controls remain in effect when the operator is hidden.

## 3. Change tempo and key

The **Tempo** slider ranges from 75% to 125%. **Key** ranges from −6 to +6
semitones. Each slider has its own reset. Release a slider to apply the
change at the source position. **Reset practice** restores ordinary playback.
Live streams and remote tracks cannot be practiced. Existing queue, EQ,
volume and normal transition preferences stay with the same audio owner.

## Implementation and checks

- The shared operator talks to `PlayerSession`. The app stores lyric revisions
  via `KaraokeRepository`. Both Android and Windows use the Rust player owner.
- `native/audio_engine/src/practice.rs` limits each decoder pass in original
  time, converts to 48 kHz stereo and prepares bounded chunks. A fresh pass
  starts with a new generation, resampler and processing state. Two 2 ms
  endpoint ramps prevent clicks without overlapping the boundaries.
- `practice_dsp.rs` uses stereo WSOLA followed by band-limited resampling.
  The original plan considered a Signalsmith C++ adapter. The Rust path
  keeps both targets on the existing toolchain and preserves cancellation
  at iterator boundaries. The transition engine handles finite crossfades.
  Practice needs bounded streaming over an entire recording.
  This streaming implementation works with the existing Rust build on both
  targets. Its finite lookahead is consumed before playback. The callback
  only consumes prepared samples. The neutral path bypasses both DSP stages.
  Stretching can change transients, especially at combined extremes.
- The callback maps consumed output samples to source time using integer
  hundredths of an original sample. Native, mobile and detached-window
  clocks share the tempo and exclusive loop end. They wait for a fresh
  generation at the boundary. Device output latency still depends on hardware.
- `tool/karaoke_practice_smoke.dart` requires `CROSSAMP_TEST=true` and an
  absolute, unused `CROSSAMP_TEST_SUPPORT` directory. Run it as a test-only
  Flutter target with an isolated profile. It uses a muted generated sweep,
  records a timestamp, saves and reads back a new LRC, exercises paused and
  playing loops, changes both controls, seeks and checks PCM and reset.
  Inspect `report.json` in that directory. Use `lib/main.dart` for normal builds.

```powershell
flutter test --no-pub test/karaoke_lyric_editor_test.dart test/karaoke_word_timing_test.dart test/karaoke_practice_test.dart
cargo test --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp practice
```

For manual acceptance, repeat a short line at both extremes, pause and seek,
reset one slider at a time and switch recordings. Listen for clicks, a
repeated syllable or a drifting highlight. Check the system save dialog with
a new filename and confirm the source file is untouched. Check a detached
Windows stage and the Android foreground and lock-screen transports separately.
