# Karaoke K4 — prepare once, play offline

Windows prepares a local recording. Both Windows and Android import the same
portable package. The phone needs neither a PC connection nor inference tools
during playback. Preparation does not open a microphone or send audio elsewhere.

## Make a version on Windows

1. Open **Player menu → Karaoke**. Choose a local queue item. Use **Import
   lyrics…** or **Edit lyrics…** first if you already have text. Saved lyrics
   take priority. For a supplied pair, select the backing track in the queue.
2. Choose **Create karaoke version…**. **Backing only** preserves the selected
   music. **Add a vocal stem…** takes a second file with matching duration and
   starting point. **Separate center vocals** estimates a guide from a stereo
   mix using frequency-dependent mid/side masking. Centered instruments can
   leak into the guide, while wide voices can remain in the backing. Mono
   material needs a manually prepared backing.
3. Allow up to 660 MiB for intermediate audio and another 661 MiB for a new
   package. One job runs at a time for up to 30 minutes of source audio. The
   conversion percentage is an estimate. Cancel to stop a job. Closing the
   operator removes the current working draft.
4. Review the title, included tracks and lyric text. LRC timestamps use
   `[mm:ss.xxx]`. Scrub the timing preview or choose **Follow source playback**
   to check line changes with the selected source. Plain text works without
   timed highlighting. Existing lyric and source files stay unchanged.
5. For a vocal stem without supplied lyrics, **Install offline transcription…**
   is an optional, separate network action. **Draft lyrics locally…** then
   produces editable segment timestamps. Check every line, particularly around
   backing vocals, language changes and instrumental sections. The review
   reports uncertain or omitted segments. No draft is approved automatically.
6. **Approve and save package…** creates a fresh `.crossamp-karaoke.zip`.
   Use a new filename. The Save dialog cannot replace an existing package.

## Play on either device

1. Put the ZIP on the device using a transfer method of your choice. In the
   karaoke operator, choose **Open karaoke package…**. Android uses its system
   document picker. Leave enough room for both the selected archive and the
   extracted files. The temporary Android import copy is removed afterwards.
2. The package is verified locally and its backing is added to the queue.
   Choose **Play selected**. The song is also listed in **Saved on this device**,
   so removing the ZIP or the queue entry does not remove the installed copy.
3. **Guide vocal** appears only for an installed vocal stem and starts at zero.
   Raise it to learn a part and lower it as you practice. The setting is per
   package and lasts for the player session. Try pause, seek and A–B repeat
   with a nonzero guide. Normal transitions outside karaoke may already have
   rendered a short amount of audio with the previous gain.
4. The K3 recording panel uses the same music bus. Device Link does not
   automatically share managed karaoke stems or takes.

## Runtime and data

- Windows uses the application's audio-only FFmpeg and a bounded conversion
  isolate. The experimental center estimator uses 2048-sample windows with
  50% overlap. It keeps both outputs on the same grid, including start padding.
  No learned separation model is included.
- The optional CPU transcription installer verifies the SHA-256 hashes of the
  [whisper.cpp 1.8.2 Windows x64 archive](https://github.com/ggml-org/whisper.cpp/releases/tag/v1.8.2),
  its selected binaries and the [multilingual tiny model](https://huggingface.co/ggerganov/whisper.cpp/blob/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-tiny.bin).
  The pinned notices and files are stored under the local karaoke tools
  directory. Inference rechecks the installation. See
  `lib/services/karaoke/whisper_draft.dart` for hashes and endpoints.
- Version 1 accepts canonical stored ZIP32 entries only. Flat names are
  `manifest.json`, `backing.wav`, optional `guide.wav` and optional
  `lyrics.lrc`. Each WAV is stereo PCM16, 48 kHz with the same frame count.
  The manifest records version, title, provenance, sample rate, frames and
  SHA-256 per asset. The reader checks both ZIP directories, entry ranges,
  CRC, hashes, format, length and cue bounds. Repacking or adding files may
  invalidate the archive. Checksums check integrity, not authorship.
- Import uses a temporary directory, followed by a rename into
  `karaoke/packages/<local-id>`. Separate installations can have identical
  backing audio without sharing edited lyrics. The paired native decoder reads
  both stems at corresponding frames and uses the same practice transform.

## Checks

Run `flutter test --no-pub test/karaoke_package_session_test.dart test/karaoke_portable_package_test.dart test/karaoke_stem_worker_test.dart`.
Use `CROSSAMP_FFMPEG_PATH` for a non-default packaged FFmpeg executable. Run
`cargo test --locked --manifest-path native/Cargo.toml --workspace -- --test-threads=1`.
The Windows integration check uses only synthetic tones.

```powershell
$env:CROSSAMP_PACKAGE_WINDOWS = (Resolve-Path build/windows/x64/runner/Release).Path
$env:CROSSAMP_PACKAGE_TEST = Join-Path $PWD 'build/k4/fixture'
$env:CROSSAMP_PACKAGE_PLAY = '1'
flutter test --no-pub tool/karaoke_package_smoke.dart
```

For the separate transcription test, set `CROSSAMP_TEST_SPEECH` to a generated
English sample containing the word “test” and run
`flutter test --no-pub tool/karaoke_transcription_smoke.dart`. The first run
downloads the pinned tools. Listening quality, real singing recognition and
device latency need separate checks with authorized recordings.
