# Remote media sources

The shared Windows/Android [Radio center](radio-center.md) adds catalog search,
saved named stations, ICY display and bounded cancellable live reconnect. The
earlier behavior and validation below retain their dated scope.

Android A0 now implements direct HTTP/HTTPS, MP3/AAC/ICY radio and HLS through
a Media3/MediaCodec PCM adapter feeding the same Rust owner. Its stream action
and mixed queue are enabled. See [Android architecture, limits and verification](android-streaming.md).
The Windows runtime matrix and earlier evidence below retain their platform scope.

Windows source playback adds `LocalFile`, `HttpMedia` and `LiveStream` to one editable playback queue. The player's **Open media** button first offers **Open audio files**, **Add music folder**, **Open playlist**, or **Stream hozzáadása / Add stream…**; the player menu provides the same actions. An empty queue's Play button also offers this source chooser. The queue's ADD menu provides the stream action too. Choose HTTP media for finite files and Live radio / HLS for a station or live playlist. The Windows file dialog's `Files (*.mp3, *.flac, *.wav, *.ogg)` dropdown filters local formats; enter URLs in CrossAmp's Add stream dialog. `icy://` input is normalized to HTTP; ICY metadata is removed by the decoder, not played as audio. Existing queue session restoration understands both typed sources and legacy local paths; the initial remote slice excluded playlist documents. The playlist milestone added Winamp M3U/M3U8/PLS import/export; see [classic workflow](classic-workflow.md) and [playlist formats](playlist-formats.md). Account/provider integration remains deferred.

## Architecture decision

File, folder and stream actions now share a three-way [source addition mode
choice](source-addition-modes.md): replace and play, append and play, or append
while keeping the current playback state. It appears before the respective
picker or URL dialog, including playlist ADD and Ctrl+O.

The audited baseline at `9689178` opened only absolute files using `Decoder<BufReader<File>>`. Rodio 0.22.2 and Symphonia 0.5.5 enabled MP3, FLAC, WAV and Ogg/Vorbis. Neither the application transport nor this feature configuration implemented HTTP, ICY or HLS segment fetching; changing the queue to accept URLs would not produce sound. See [Rodio decoder documentation](https://docs.rs/rodio/0.22.2/rodio/decoder/) and [FFmpeg protocol documentation](https://ffmpeg.org/ffmpeg-protocols.html).

Local files retain Rodio/Symphonia. Remote sources use a separately cancellable FFmpeg process returning 48 kHz stereo float PCM to the same bounded worker, mixer, ten-band EQ and spectrum path. Only the Rust audio owner creates the output device. The audio callback consumes prepared PCM and performs no network or decoder work.

A Rust HTTP ingress worker owns every remote request, validates TLS using the platform trust roots, follows bounded redirects and rewrites HLS segment/variant/key URLs into opaque loopback routes. FFmpeg can use only HTTP/TCP/crypto against that ingress. This is necessary because the pinned FFmpeg's default TLS verification is disabled, and its HLS implementation does not propagate TLS verification options to nested resources. The application therefore verifies redirects and nested requests itself, rather than depending on a flag on the first URL. The ingress is per decoder, bound to loopback with an unguessable route token, bounded request concurrency and bounded manifest size. It streams media bodies; it does not cache a whole file or decoded track. Source references in manifests may use HTTP/HTTPS only.

The owner returns promptly even when a short local item has a remote successor. Network and body reads have bounded inactivity waits; Stop/load/navigation invalidate the decode worker and terminate its child and ingress. Failed automatic successors retain the failed queue identity, so Next proceeds past them. There is no infinite retry loop. Play retries the source; Next/Previous select another queue item.

Remote duration arrives asynchronously from decoder metadata. Live sources always report zero duration; unknown-length sources disable seek and use Original (Eredeti) at the boundary. The selected Radio/Crossfade or DJ/Beat-synced preference remains selected for later finite boundaries. The UI shows the fallback reason. Outgoing authored PCM is preserved while a remote successor's length is uncertain; finite overlaps can still occur after classification. Finite seek reopens the remote decoder at the requested source position, using server range access or decoder skipping as available. Unsupported or interrupted decoding yields a terminal, recoverable error.

## Qualified runtime

New Windows builds select the separately source-built **7.1.1-crossamp-audio-1**
CLI, LGPL-2.1-or-later. Follow [source build](ffmpeg-source-build.md), then run
`tests/setup-remote-backend.ps1`; setup verifies the executable and complete
source/runtime/build ZIP. The executable SHA-256 is:

```text
be645874d64b404400c8b0a454889528fce540c1720e713e5333ad9f02d77d31
```

CMake refuses an absent/different binary and installs the executable, full
notices, receipts and exact source ZIP. Artifacts remain ignored under
`vendor/ffmpeg`. CrossAmp communicates through ordinary PCM pipes. The final source
ZIP was rebuilt independently and the same executable passed all 24 HTTP/HTTPS
production-decoder tests, including ICY/HLS. Historical frozen RCs retain the old
Gyan binary and its unresolved source obligation; the new source does not cover
those bytes. Future backend changes require repeating the relevant matrix and pins.

`CROSSAMP_FFMPEG` selects a developer/test executable. `CROSSAMP_CA_FILE` adds a test/private CA while retaining certificate verification. Normal users need neither variable. Windows is qualified; Linux/Android/macOS packaging and device acceptance remain open.

## Support matrix

These rows describe actual fixture decoding and source control, not a claim about every codec FFmpeg lists. All network rows use both loopback HTTP and certificate-verified HTTPS unless stated otherwise.

| Source / format | Actual check | Duration / seek | Boundary |
| --- | --- | --- | --- |
| Local WAV, MP3, FLAC, Ogg/Vorbis | Existing decoder, queue and PCM regressions | Known duration; seek | Existing Original/Radio/DJ |
| HTTP(S) WAV PCM, MP3, FLAC, Ogg/Vorbis | Nonzero decoded PCM | Finite duration; seek/replay | Mixed local/remote queue; finite Original/Radio/DJ |
| HTTP(S) AAC ADTS, AAC in M4A | Nonzero decoded PCM | Finite duration; seek | Finite remote decoder |
| Extensionless MP3, redirect to MP3, FLAC with generic MIME | Sniffing, redirect and actual PCM | Finite duration; seek | Same queue path |
| Continuous HTTP(S) MP3 radio | Continuous PCM | Live: no fabricated duration or seek | Original fallback |
| ICY status + interleaved station metadata, MP3 | Continuous PCM with metadata present | Live: no seek | Original fallback |
| HLS AAC in MPEG-TS, VOD `ENDLIST` | Segment decode | HTTP media: finite duration and seek; Live choice: duration hidden | Finite or Original according to actual/source length |
| HLS AAC in MPEG-TS, changing live media sequence | Multiple playlist reloads and continuous PCM | Live, no seek | Original fallback |
| HTTP→HTTPS redirect; nested HTTPS HLS segment | Trusted certificate plays, untrusted certificate rejected | Recoverable error for invalid trust | Every request verified |
| 404, disconnect, stalled body, forbidden nested file URL | Terminal errors, timeout, cancellation | UI stays responsive; Next usable | No busy retry |

Other codecs/containers, adaptive multi-rendition HLS, encrypted HLS, DRM, authenticated services and long-duration public-station reliability are not qualified by this matrix. Public music listening remains a manual acceptance check; automated device runs are muted. ICY station-title display is not added; the UI uses a safe source title.

## Reproduce validation

Classic workflow and playlist interoperability follow-up on 2026-10-03:
190 Flutter tests, clean analysis, 112 Rust workspace tests and 12 HTTP + 12
HTTPS fixture tests passed. The Windows Release AOT smoke also verifies native
balance/input information, repeated imported occurrences, batch removal, two-axis
playlist size and dialog/owned-panel lifecycle. See
[the final validation and manual acceptance checklist](classic-workflow.md).

Validation on 2026-09-30: Flutter analysis found no issues and all 66 Flutter tests passed. The Rust workspace passed 103 tests (87 audio, 15 skin, 1 AI); opt-in tests are qualified separately. The network runner passed 10 tests on HTTP and 10 on trusted HTTPS, including untrusted-certificate rejection. Clippy completed with existing bridge/style/test warnings. The Windows Release AOT smoke passed the real bridge/device/EQ path and measured stalled Stop at 0 ms with millisecond resolution; the normal Release application was restored. Rust formatting and fixture/script syntax checks passed. A strict diff and source-secret review found no remaining blockers.

Source-chooser follow-up on 2026-10-02: analysis remained clean and all 69 Flutter tests passed, including Open-button/native-menu dispatch for all three sources in full and shaded views, empty-queue Play and the Flutter fallback. The normal Windows Release build passed; a real window check confirmed Open offers all three actions and Stream opens the URL dialog. The native decoder is unchanged by this UI correction.

```powershell
./tests/setup-remote-backend.ps1
flutter analyze --no-pub
flutter test --no-pub
cargo test --locked --manifest-path native/Cargo.toml --workspace
cargo clippy --locked --manifest-path native/Cargo.toml --workspace --all-targets
./tests/run-remote-tests.ps1 -FixtureEncoder C:/path/to/full/ffmpeg.exe
flutter build windows --release --no-pub
```

The fixture runner generates deterministic sine audio and real MP3/FLAC/Vorbis/AAC/HLS files, starts loopback HTTP, trusted TLS and untrusted TLS servers, runs the opt-in Rust production-decoder checks and stops only its own servers. Logs and generated fixtures stay under `build/remote-test-run`. The tests exercise actual PCM, seeks, live clocks, mixed queue transitions, cancellation and failure navigation, including TLS redirect and segment trust.

For the real Flutter AOT/bridge/device path, start the fixture server below and run `./tests/run-remote-release-smoke.ps1` in another terminal. The smoke mutes output and restores the ordinary Release application afterward. It checks remote PCM in EQ/spectrum, seek, live pause/play/navigation/stop, stalled Stop, failed URL and progression into live HLS.

## Manual smoke

```powershell
python tests/remote_fixture_server.py --ffmpeg C:/path/to/full/ffmpeg.exe
# In another terminal:
& ./build/windows/x64/runner/Release/cross_amp.exe
```

1. Open a local audio file. Add `http://127.0.0.1:18765/extensionless` as **HTTP media file**, and `http://127.0.0.1:18765/icy` as **Live radio / HLS**. Play and navigate the mixed queue.
2. Seek within the HTTP file. Choose Radio or DJ, then play the live item: verify LIVE, disabled seek and the visible Original/Eredeti explanation. Exercise Pause, Play, Previous, Next and Stop.
3. Add `http://127.0.0.1:18765/live.m3u8` as live. Listen through playlist reloads.
4. Add `http://127.0.0.1:18765/missing`, then a valid item. Confirm the error is understandable and Next works. Add `http://127.0.0.1:18765/stall` and confirm Stop returns immediately. Restore the local file and verify its playback/EQ still work.
5. Click the player's Open media button, then choose files, folder, playlist and stream in turn. Repeat with the main window shaded: the chooser should offer all four actions and Stream should open CrossAmp's URL dialog. With an empty queue, Play should offer the same choices. Open Add stream from the queue's ADD menu too. Confirm the dialog fits and the shaded size is restored after cancel/add.
