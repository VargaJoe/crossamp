# Karaoke K3 — microphone and recording

## First take

1. Plug in wired headphones before enabling input. Leave the speaker volume
   low. Open **Player menu → Karaoke** on Windows or **More → Karaoke settings**
   on Android. Play a local file on this device. A lyric sheet is optional.
2. In **Microphone & recording**, select one input and choose **Enable microphone**.
   Android asks for microphone access at that point. Declining leaves playback
   available. Refresh the list after connecting a device. Capture never falls
   back to another input. A remote controller cannot enable it.
3. Speak and check the meter. Adjust **Mic gain** and **Music** independently.
   Live monitoring, echo and reverb start off. Use wired headphones if you
   enable monitoring. There is no feedback cancellation. Monitoring follows the
   running playback bus. Mute silences the vocal branch and clears effects.
   **Turn mic off** releases the input and finalizes an open take.
4. Choose **Record…**. Select dry microphone, mixed audio or both. The dry
   file is mono after microphone gain and mute, before effects. The stereo
   mix combines music after EQ with the effected vocal even when monitoring
   is off. Speaker volume is separate. Both files are 48 kHz PCM16 WAV.
   Input compensation (0–500 ms) advances the vocal in the mix by delaying the
   backing track in the writer, then flushing its tail. It leaves the dry
   file, lyric timestamps and live output unchanged. Start with zero.
5. Pause and resume with the normal player. Seek, Next, Previous, a track
   replacement or a practice change finishes the take. A new take always
   requires another Record action. **Stop recording** keeps the mic available.
   Player Stop, closing the operator, backgrounding or input loss stops capture.
   Re-enable it explicitly after interruption. A separate stage is display only.
6. Disable the mic and choose the required WAV under **Takes**. Windows saves
   to a new file. Android uses the system document picker. Check any take
   marked incomplete or showing dropouts before using it. Interrupted folders
   offer **Recover** to keep complete frames or **Discard** after confirmation.
   If a header or metadata is unusable, recovery may fail. Free space before
   retrying after a storage error.

## Storage and signal path

The player profile holds `karaoke/takes/<id>/` with `metadata.txt` and the
selected `dry.wav` and/or `mix.wav`. Metadata includes the source, start time,
practice key and tempo, compensation, frames, dropouts and completion status.
Only the chosen WAV is exported. A bounded worker writes a sibling `.part`
directory, fixes headers, syncs and renames the directory on completion. Limits
are two hours or 2 GiB per file, whichever comes first. Allow about 1.04 GB
per hour for both files together.

Windows uses the CPAL input endpoint ID. Android uses AudioRecord and a direct
JNI buffer on a reader thread. Android needs to verify the actual routed device,
permission, recording silencing, Activity visibility and audio focus against the
same capture request. The shared CPAL interface does not expose all those
Android signals. This choice is based on route and lifecycle control. No
hardware speed comparison between adapters has been made.

A bounded ring and a small adaptive resampler feed the existing stereo music
bus. The capture reserve starts at 12 ms and doubles after an underrun or
overrun up to 96 ms. It stays learned across takes until the input closes.
An unstable route can therefore increase monitoring delay. Check alignment
again after an interruption. The tap runs
after music EQ and before visualization and speaker gain. With input disabled
the original samples pass through. The native owner handles transport and
device lifetime. The operator polls levels only while enabled.

## Reproducible checks

- Run `cargo test --locked --manifest-path native/Cargo.toml --workspace -- --test-threads=1`.
  Synthetic samples cover two clock rates, drift, starvation, overflow, mute,
  effect resets, stereo limits, pause, boundary handling, raw and mixed PCM,
  compensation, queue saturation and partial-file recovery.
- Run `flutter test --no-pub test/karaoke_vocal_controls_test.dart test/karaoke_vocal_session_test.dart`.
  Includes small and large views, delayed permission, denial, stale interruption
  and restrictions on export and recovery.
- After a Windows release build, run the packaged bridge check in PowerShell.

```powershell
$env:CROSSAMP_VOCAL_DLL = (Resolve-Path build/windows/x64/runner/Release/rust_lib_cross_amp.dll).Path
flutter test --no-pub tool/karaoke_vocal_smoke.dart
```

## Physical acceptance still required

For each Windows and physical Android configuration, log OS, named input/output,
route, sample rate, buffer sizes and device firmware. Test denial and revocation,
unplug, focus loss, background, minimizing, pause, Stop, changing songs and
closing controls with a detached stage. Confirm normal playback and no automatic
mic restart. Listen for glitches with effects on and off, compare exported
signals, and check alignment against a known transient before and after compensation.

For latency, use an isolated low-level wired loopback and an external two-channel
recorder. Capture the reference pulse and monitored output simultaneously,
measure sample offsets for at least 100 pulses, and report p95, worst offset
and dropout count. Repeat at the end of a long take to check drift. The live
monitoring target is at most 30 ms p95 with clean listening and no underruns.
No device has been qualified here. Bluetooth live monitoring is unqualified.
If delayed, leave monitoring off or use hardware direct monitoring.
