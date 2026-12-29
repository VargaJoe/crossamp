# CrossAmp — Implementation Roadmap

## Karaoke K4 — portable songs (development)

Windows prepares backing tracks and optional guides. Both Windows and Android
import and play the validated package locally. The guide shares the music
clock, seek, practice processing and output. Center extraction and optional
offline transcription are experimental. See the [K4 workflow](karaoke-k4.md).

## Karaoke K3 — microphone and recording (development)

Windows and Android support explicit local microphone selection, optional
monitoring, vocal effects, dry and mixed WAV recording, recovery and export.
See the [K3 guide and hardware checks](karaoke-k3.md). Physical latency and
listening qualification remain open.

## Karaoke K2 — practice (development)

Windows and Android share the lyric editor, new LRC export, A–B and line
practice, independent tempo and key, and imported word highlighting.
See the [K2 guide and checks](karaoke-k2.md).

## Device playback follow-up (development)

The Player's local controls and the paired Controller's main window both
operate the Player's playback. Device Link also supports opt-in music
browsing and streaming, offline preparation and handoff without
audio uploads at departure. See the [usage and test guide](device-link.md).
Physical Windows/Android network acceptance remains open. For a separate Linux
desktop trial see the [Hungarian VM guide](linux-first-test.hu.md).

## Karaoke K1 — 2026-10-31 (unreleased)

2026-11-01: Joe merged seek PR33; its develop commit `ac63cb5` was merged normally
into `feature/karaoke-k1` as `6874527`. Joe also commissioned optional LRCLIB
search/preview/download directly in the shared Windows/Android karaoke operator.
Accepted lyrics stay offline; K2–K4 remain later milestones.

Joe authorized the next K1 implementation on Windows and Android in a separate
branch, independently of the unperformed seek PR33 physical retest. It adds
offline LRC/plain lyrics, per-recording correction and source-time stage with
one native owner. See [behavior and Hungarian owner smoke](karaoke-k1.md) and
[exact validation boundaries](karaoke-k1-validation.md). K2–K4 remain later work;
merge/release/deploy are not authorized by this implementation commission.

## Feature sequence — 2026-10-28 (unreleased)

A0 Android streaming is followed by **1 — Radio center**, implemented for Windows
and Android: open catalog search/discovery/failover, manual stations, local
favorites/logos/history, ICY now-playing and bounded cancellable reconnect.
See [behavior, architecture and bounded evidence](radio-center.md). Frozen beta
packages remain separate. **2 — Media library** adds a separate persistent,
searchable Windows-folder/Android-SAF index, source rescans/change tracking,
artist/album/genre/year views, covers, favorites and saved playlists. See the
[media library contract and bounded validation](media-library.md).
**4 — Collection tools** adds explicit local tag/cover writes on Windows and
Android SAF, ratings and actual play/skip history, rule-based smart lists,
stable-identity relinking and non-destructive duplicate suggestions. See the
[collection contract and bounded validation](collection-tools.md).
**5 — System controls** adds shared queue play-next/append/search/jump,
Windows global/media keys, tray, per-app output selection and sleep timer;
Android media-session/lockscreen metadata, system output picker/settings and
native background sleep timer. See [platform behavior and evidence](system-controls.md).
**6 — Device link** adds explicitly enabled Windows–Android private-LAN pairing,
visible/revocable permissions, remote controls, verified queue/track copies and
actual position/status handoff through the existing audio owner. See the
[device-link contract and bounded evidence](device-link.md). This closes the
approved A0→1→2→4→5→6 feature sequence; no next feature starts automatically.
Account-provider integration remains outside this sequence.

## Current qualification — 2026-10-25

The first public beta is **0.1.0-rc.2+4**, Android identity `app.crossamp.player`,
available at [crossamp.vargajoe.eu](https://crossamp.vargajoe.eu/). Five MEGA
packages and SHA-256 checksums cover the Windows installer/portable app, Android
APK and matching source/notices; the repository stays private. `main` is the
release branch; `develop` holds ongoing work.
[Release validation](release-validation.md) records accepted bounded Windows
package checks and final no-PVR Motorola API33/4KiB playback/listening, visualizer
and same-key code2→4 retained-preference upgrade. The [Android handoff](android-phone-proof.md)
preserves earlier development evidence separately. That frozen beta lacks Android
remote playback; the new [A0 Android streaming implementation](android-streaming.md)
is separate, unreleased feature work. Actual 16KiB devices, clean Windows machines and broader reliability
remain untested; the next stabilization scope still needs measured acceptance
criteria. See [release scope](release-readiness.md) and the optional
[five-minute beta check](beta-testing.md).

This is the status inventory; acceptance targets and dated evidence remain in
each story. See [gapless evidence](gapless-playback.md) for the technical baseline
and [playback transitions](playback-transitions.md) for transition behavior.
The [radio mix plan](radio-mix-playback-plan.md) retains design history and
broader acceptance targets.

**Story status:** Partial means an implemented subset exists but the full original acceptance scope is not complete. Done is explicitly platform-scoped. Validation pending is not a failed test.

**Task legend:** ✅ implemented/evidenced | 🔄 partial implementation | ⬜ not implemented | 🔎 validation not evidenced | ↪ original design superseded by the documented implementation.

## At a glance

| Story | Current status | Main remaining work |
|---|---|---|
| [Story 01 – Project Scaffolding](stories/story01-project-scaffolding.md) | Linux release-mode executable starts under Xvfb | Clean-clone checks across original targets |
| [Story 02 – WSZ Skin Parser](stories/story02-wsz-skin-parser.md) | Parser implemented; acceptance checks pending | Parser timing, warning-log criterion; bounded compatibility |
| [Story 03 – Main Window Layout](stories/story03-main-window-layout.md) | Windows and virtual Linux desktop checked | Exact reference comparison and physical Linux desktop |
| [Story 04 – Basic Audio Playback](stories/story04-basic-audio-playback.md) | Windows and Linux virtual output checked | Physical Linux playback |
| [Story 05 – Local Library Management](stories/story05-local-library-management.md) | Done — Windows | Other platforms unvalidated |
| [Story 06 – Gapless Playback & 10-Band Equalizer](stories/story06-gapless-playback-equalizer.md) | Partial: three transition modes, EQ and named presets implemented | Physical music listening and broader performance qualification; other platforms unvalidated |
| [Story 07 – Spectrum Analyzer Visualizer](stories/story07-spectrum-analyzer.md) | Done — Windows | Other platforms outside validated scope |
| [Story 08 – Streaming Service Integration](stories/story08-streaming-integration.md) | Not started | Provider feasibility, OAuth and playback integration |
| [Story 09 – Offline Voice Commands](stories/story09-offline-voice-commands.md) | Not started | Voice recognition and controls |
| [Story 10 – AI Smart Shuffle](stories/story10-ai-smart-shuffle.md) | Not started | AI selection and evaluation |
| [Story 11 – Android original skin and MilkDrop proof](stories/story11-android-mobile-port.md) | Partial — final rc.2+4 accepted on moto g72/API33/4KiB within the beta scope | Wider skin/preset comparison, small title/focus comfort, broader lifecycle and actual 16KiB-device checks |

## Platform validation

| Platform | Evidence / status |
|---|---|
| Windows | Recovery playback/window integration, Story07 spectrum and Story06 native gapless Release checks; final rc.2 portable playback/renderer and local per-user install/reinstall/uninstall retained-data checks passed. Clean machine and cross-version installer update remain unrun. See [release validation](release-validation.md). |
| Linux | Local Debian 12 amd64 beta. See [build and virtual desktop checks](public-source.md#linux-local-beta). Physical device and desktop acceptance remain open. |
| macOS | No validated current build/runtime. |
| Android | Final rc.2+4 no-PVR APK accepted on moto g72 / Android 13 / API33 / 4KiB / Mali-G57 MC2 GLES3.2: audible local playback, texture rendering, pause/fullscreen/system Back and same-key code2→4 retained skin/queue/EQ/volume/balance/repeat. Earlier original-skin, SAF, notification/focus and landscape checks keep their dated scope in the [handoff](android-phone-proof.md). Small title/focus comfort, broader lifecycle, actual 16KiB devices and other phones remain pending. |

## Planning order

The bounded Windows–Motorola result is accepted for the public beta. Wider original-skin/preset comparison and lifecycle/device coverage remain open; longer playback/transition stabilization needs an agreed measured scope. Optional coworker testing can follow the live site without a tester-group prerequisite. Typed mixed local/HTTP/live playback and actual remote decoding are qualified separately on Windows; see [remote media sources and the support matrix](remote-media-sources.md). Streaming-provider integration remains future work.

## Detailed tasks

### Story 01 – Project Scaffolding

[Story specification](stories/story01-project-scaffolding.md)

**Status:** Partial — scaffolding implemented; platform validation pending

Flutter targets, three Rust crates, bridge ping and Windows build/test workflow exist.

**Remaining:** The Linux release bundle starts under Xvfb from a Git source snapshot. Clean-clone validation across all original targets is still open. Android has the bounded physical-device proof documented in [Story 11](stories/story11-android-mobile-port.md).

| # | Task | Status |
|---|---|---|
| 1.1 | Flutter platform project scaffolds | ✅ |
| 1.2 | Three-crate Rust workspace | ✅ |
| 1.3 | Flutter Rust Bridge integration | ✅ |
| 1.4 | Rust/Flutter ping smoke test | ✅ |
| 1.5 | Document build/test commands | ✅ |
| 1.6 | Linux launch verified under Xvfb. Original-target clean-clone validation remains open | 🔎 |

### Story 02 – WSZ Skin Parser

[Story specification](stories/story02-wsz-skin-parser.md)

**Status:** Partial — parser implemented; remaining acceptance checks pending

Bounded WSZ decoding, generated sprite fallbacks, Flutter image cache/provider and parser tests exist; six local skins were inspected in Windows integration.

**Remaining:** The original under-200-ms parser criterion has no recorded benchmark. Compatibility is limited by archive/image safety limits and tested fixtures, not every possible valid ZIP. The original missing-bitmap warning-log criterion is not evidenced.

| # | Task | Status |
|---|---|---|
| 2.1 | ZIP/image dependencies | ✅ |
| 2.2 | Bounded SkinAsset extraction | ✅ |
| 2.3 | Generated sprite fallback bitmaps | ✅ |
| 2.4 | Skin load bridge API | ✅ |
| 2.5 | Parser unit tests and local WSZ fixture coverage | ✅ |
| 2.6 | Flutter SkinProvider / SkinImageCache | ✅ |
| 2.7 | Measure original 500 KB / under 200 ms parser target | 🔎 |
| 2.8 | Verify original missing-bitmap warning-log requirement | 🔎 |

### Story 03 – Main Window Layout

[Story specification](stories/story03-main-window-layout.md)

**Status:** Partial — Windows and virtual Linux desktop checked

Classic main/EQ/playlist windows, sprites, transport regions, marquee, shade and 1x/2x scale are implemented and tested on Windows.

**Remaining:** Six-skin visual inspection is recorded. Exact Winamp-reference
comparison and physical Linux desktop validation remain open. The original separate
O/A/I/D/V clutter-control criterion is not implemented in `ClassicMainPanel`;
the recovered panel provides **Player menu**.

| # | Task | Status |
|---|---|---|
| 3.1 | Fixed logical window dimensions via window_manager | ✅ |
| 3.2 | Classic coordinates and sprite atlas | ✅ |
| 3.3 | ClassicMainPanel Stack layout in MainWindowPage | ✅ |
| 3.4 | Skin background painting | ✅ |
| 3.5 | Window drag and close controls | ✅ |
| 3.6 | Sprite digit time display | ✅ |
| 3.7 | Track title marquee | ✅ |
| 3.8 | Exact Winamp reference comparison | 🔎 |
| 3.9 | Night Shift, docking, panel visibility and shade verified under Xvfb/Openbox. Physical desktop pending | 🔎 |

### Story 04 – Basic Audio Playback

[Story specification](stories/story04-basic-audio-playback.md)

**Status:** Partial — Windows and Linux virtual playback validated

Real MP3/FLAC/WAV/OGG playback, file picking, transport, seeking, output volume and time display are implemented; Windows device/E2E and Release evidence is recorded.

**Remaining:** Physical Linux input and audio checks remain open. The initial
audio slice used filename titles. The later [local
library milestone](stories/story05-local-library-management.md) added native
title/artist/album/duration probing with filename fallback for missing tags.

| # | Task | Status |
|---|---|---|
| 4.1 | Rodio codecs for supported local formats (no separate ID3 integration) | ✅ |
| 4.2 | Rust audio-owner playback state | ✅ |
| 4.3 | Load/play/pause/stop/seek/volume bridge | ✅ |
| 4.4 | PlayerController + NativeAudioBackend (replaces planned singleton) | ✅ |
| 4.5 | Sprite transport buttons | ✅ |
| 4.6 | Seek slider | ✅ |
| 4.7 | Classic horizontal volume slider | ✅ |
| 4.8 | Native file picker action | ✅ |
| 4.9 | 250-ms status polling for time/seek UI | ✅ |
| 4.10 | Windows device/Release and user-confirmed recovery checks | ✅ |
| 4.11 | Local WAV and loopback MP3 radio measured through a private PulseAudio monitor. Physical output pending | 🔎 |

### Story 05 – Local Library Management

[Story specification](stories/story05-local-library-management.md)

**Status:** Done — Windows

Recursive folder/file import, pre-load tag metadata and durations, variable playlist height, double-click play, drag reorder, previous/next and persisted queue/preferences are implemented.

**Validation:** The Windows Release smoke imported 1000 distinct files in 389 ms, restored a 275×348 playlist window, and exercised the real Rust bridge. Other platforms remain unvalidated.

| # | Task | Status |
|---|---|---|
| 5.1 | Original Rust walkdir scanner replaced by Dart addFolder | ↪ |
| 5.2 | Original scan_folder bridge not needed by current design | ↪ |
| 5.3 | PlayerController recursive folder import and persistence | ✅ |
| 5.4 | ClassicPlaylistPanel with variable-height viewport | ✅ |
| 5.5 | Drag-and-drop reorder | ✅ |
| 5.6 | Previous/next navigation | ✅ |
| 5.7 | Persist/restore queue without startup autoplay | ✅ |
| 5.8 | Populate duration and tag metadata for every imported track, before loading | ✅ |
| 5.9 | Resizable playlist width and height | ✅ |
| 5.10 | Benchmark 1000-file scan against 5-second target | ✅ 389 ms Windows Release smoke |

October 3 follow-up: keyboard/multiple selection, atomic batch removal, M3U/M3U8/PLS document import/export with repeated occurrences, real balance/input indicators, readable expiring errors and Windows owned-panel restoration are implemented. See [classic workflow and Winamp research](classic-workflow.md) and [playlist format compatibility](playlist-formats.md).

### Story 06 – Gapless Playback & 10-Band Equalizer

[Story specification](stories/story06-gapless-playback-equalizer.md)

**Status:** Partial — three transition modes, EQ and named presets implemented; listening/performance qualification remains

Ten real EQ bands, preamp, on/off, skin controls, current-setting persistence and named JSON presets work.

Native background preparation and queue transitions replace Flutter EOF advancement. [Gapless validation](gapless-playback.md) separates player-inserted silence from codec padding and states supported formats.

Original preserves decoded content; Crossfade removes detected edge silence and overlaps tracks; Beat-synced crossfade adds confident beat alignment with ordinary-crossfade fallback. The menu exposes all three modes and Auto or manual 1/2/3/5/8/10-second durations, defaults to Crossfade at 5 seconds, and persists choices without startup autoplay. The title tooltip explains fallback. Rolling bounded analysis reuses the playback decoder without a full-file analysis cache.

**Remaining:** Physical music listening and broader long/short-file, spectrum on/off and 100-transition performance qualification. Current numerical gates and Release evidence are recorded in [playback transitions](playback-transitions.md). Other platforms are unvalidated.

| # | Task | Status |
|---|---|---|
| 6.1 | Gapless next-track preparation and native transition | ✅ |
| 6.2 | Ten-band biquad EQ | ✅ |
| 6.3 | EQ/preamp/enabled bridge API | ✅ |
| 6.4 | Separate skinned EQ panel | ✅ |
| 6.5 | Ten band sliders and preamp | ✅ |
| 6.6 | Named EQ preset save/load | ✅ |
| 6.7 | Measured gapless transition integration test | ✅ |
| 6.8 | EQ on/off and current-setting persistence | ✅ |
| 6.9 | Rolling source-edge analysis and bounded playback-decoder preparation | ✅ |
| 6.10 | Native overlap mixer, clocks and queue/transport race handling | ✅ |
| 6.11 | Three transition modes, bridge, controls and persistence | ✅ |
| 6.12 | Transition PCM/Release/listening/performance evidence | 🔄 Numerical tests pass; listening and broader performance qualification pending; current Release evidence in handoff |
| 6.13 | Confident beat alignment, pitch-preserving tempo correction and explained crossfade fallback | ✅ |

### Story 07 – Spectrum Analyzer Visualizer

[Story specification](stories/story07-spectrum-analyzer.md)

**Status:** Done — Windows validated

PCM spectrum, skin palette, peak hold, lifecycle handling and Windows Release performance checks are complete.

**Remaining:** Scope is Windows; finite FFT bass resolution, host-specific CPU measurement and timeline-versus-physical-latency limits are documented in the spectrum handoff.

| # | Task | Status |
|---|---|---|
| 7.1 | Rust: `rustfft` + Hann FFT on audio owner; bounded callback capture | ✅ |
| 7.2 | Rust: 20-band log-spaced mapping from FFT bins | ✅ |
| 7.3 | Rust: `visualizer_get_bands()` bridge function | ✅ |
| 7.4 | Rust: `viscolor.txt` parser in `skin_engine` | ✅ |
| 7.5 | Flutter: `SpectrumAnalyzer` `CustomPainter` | ✅ |
| 7.6 | Flutter: display `Ticker` + bounded ~30 Hz polling | ✅ |
| 7.7 | Flutter: peak-hold decay logic | ✅ |
| 7.8 | Performance test: CPU delta measurement | ✅ |

### Story 08 – Streaming Service Integration

[Story specification](stories/story08-streaming-integration.md)

**Status:** Not started

No account-based streaming service implementation exists. Direct HTTP/HTTPS media, ICY radio and HLS playback are separately implemented; see [remote media sources](remote-media-sources.md).

**Remaining:** OAuth, provider-specific playback feasibility, queue integration and token storage remain future work. Technical notes below are proposals requiring revalidation before implementation.

| # | Task | Status |
|---|---|---|
| 8.1 | Register OAuth apps (Spotify + Google Console) | ⬜ |
| 8.2 | Custom URI scheme on all platforms | ⬜ |
| 8.3 | `SpotifyService` (PKCE auth + playlist fetch) | ⬜ |
| 8.4 | `YouTubeMusicService` (OAuth + stream URL) | ⬜ |
| 8.5 | `flutter_secure_storage` for token storage | ⬜ |
| 8.6 | Extend `PlaylistWindow` with Streaming section | ⬜ |
| 8.7 | Show streaming metadata in skin UI | ⬜ |
| 8.8 | Offline / token-expired error handling | ⬜ |

### Story 09 – Offline Voice Commands

[Story specification](stories/story09-offline-voice-commands.md)

**Status:** Not started

Only the AI workspace crate scaffold exists.

**Remaining:** No microphone capture, recognition model, intent parser or voice-command UI is implemented.

| # | Task | Status |
|---|---|---|
| 9.1 | Obtain / convert Whisper small ONNX model | ⬜ |
| 9.2 | Rust: `ort` + `cpal` + Whisper inference | ⬜ |
| 9.3 | Rust: energy-threshold VAD | ⬜ |
| 9.4 | Rust: intent parser (command.rs) | ⬜ |
| 9.5 | Rust: bridge API (start/stop/get_last_command) | ⬜ |
| 9.6 | Flutter: `AiService` + mic button widget | ⬜ |
| 9.7 | Flutter: microphone permission handling | ⬜ |
| 9.8 | Flutter: command toast notifications | ⬜ |
| 9.9 | Latency performance test | ⬜ |
| 9.10 | End-to-end voice command evaluation | ⬜ |

### Story 10 – AI Smart Shuffle

[Story specification](stories/story10-ai-smart-shuffle.md)

**Status:** Not started

Ordinary random shuffle exists.

**Remaining:** AI selection, feature extraction, embeddings, mood input and evaluation are not implemented. Random shuffle does not complete this story.

| # | Task | Status |
|---|---|---|
| 10.1 | Research & select ONNX embedding model (< 50 MB) | ⬜ |
| 10.2 | Rust: track feature extraction (BPM, energy) | ⬜ |
| 10.3 | Rust: cosine similarity ranking | ⬜ |
| 10.4 | Rust: mood text embedding (sentence transformer) | ⬜ |
| 10.5 | Rust: history and skip tracking | ⬜ |
| 10.6 | Flutter: `SmartShuffleService` | ⬜ |
| 10.7 | Flutter: Smart Shuffle toggle + mood prompt UI | ⬜ |
| 10.8 | Flutter: "AI Pick" badge on now-playing | ⬜ |
| 10.9 | Subjective evaluation with 50+ tracks | ⬜ |

### Story 11 – Android Mobile Port

[Story specification](stories/story11-android-mobile-port.md)

**Status:** Partial — original-panel/audio/GLES implementation with bounded moto g72 device proof

The public rc.2+4 no-PVR APK passed normal playback/listening, visualizer and
fullscreen/system Back checks on the Motorola API33/4KiB device. The same-key
code2→4 update retained original skin, queue, EQ, volume, balance and repeat.
See the [final release trial](release-validation.md#final-no-pvr-candidate-and-phone-trials--2026-10-25).
Broader device/lifecycle/skin/preset coverage remains open. The following
paragraphs preserve the earlier implementation checkpoints.

See [Android proof handoff](android-phone-proof.md) and the
[current qualification](stories/story11-android-mobile-port.md#current-qualification)
for the installed APK, same-file samples, native PCM/GLES evidence and limits.
Joe confirmed audible playback. ADB interaction verified two original skins;
four unchanged presets rendered changing images with decoded PCM. Short
background/locked playback, system media Pause/Play and landscape fullscreen/Back
worked with the retained owner. Joe accepted whole-player landscape fullscreen
and finger-operated Play/Pause/seek, and confirmed headphone disconnection pauses
without auto-resume. A real competing Files media preview caused focus-loss pause
and returning did not resume. Actual notification transport/seek and SAF playlist
roundtrip passed on the earlier whole-player APK checkpoint (`c1a08…`).
Joe accepted original EQ/playlist visibility and finger operation.
Windows base/Bento main/EQ/playlist renders and native EQ gain/reset passed; full
manual pointer/visual comparison remains open. Landscape defaults to main; explicit
visualization fills its safe body without the main. Three real view cycles, rotation
and Home/reopen retain position/process with one observed renderer/audio thread.
Joe accepted the separate landscape views. The earlier follow-up removed the preset
fullscreen app Back overlay; actual system Back retained music/process and
restored normal view/system UI. All 414 tests and analysis passed again.
Small title/focus comfort remains pending.
The 2026-10-11 follow-up removes the main fullscreen header and redundant app
Back arrows from mobile focus/menu/settings/logs/details pages. System Back is
the return action and unwinds menu sublevels. Analysis, 414 Flutter tests and
ARM64/Windows Release builds passed; five native runtime libraries and the
Flutter lockfile are unchanged, and all 24 bundled visualization files match
source bytes. Internal review has no open P1/P2 issue. The Motorola was later
connected and upgraded without data deletion. The whole main has no header/app
Back overlay; main/EQ/playlist/settings/logs/details returns and nested-menu
one-level Back navigation passed. Same process/track continued playing during
main fullscreen/Back; paused diagnostic trials retained 87,945 ms. A short
stereo-aurora ordinary/fullscreen Back trial also passed. Joe accepted the complete
fullscreen main and its own-system-Back return; broader acceptance remains partial.
Historical touch-scale and APK-size proposals are superseded by the unchanged
original asset requirement.

The phone reports 432 × 912 dp, safe top 42 dp, DPR 2.5, font scale 1.0 and
4,096-byte pages. An earlier backend-checkpoint visible-rendering snapshot was
approximately 27 FPS with CPU 71–103%
of one core and PSS 259–358 MiB in short snapshots. All 414 Flutter tests,
analysis, the ARM64 build and review recheck passed. The initial integrated source
passed Windows foundation (3), community (45) and restart (7) checks. Final
fullscreen/menu changes and the landscape correction each passed another
foundation run and rebuilt normal Release. The normal app was actually started
with preserved stopped/default state, verified and closed cooperatively.
These measurements do not
establish long stability, 16 KiB support, other-phone support or preset universality.

Final whole-PR review fixes at `6c6d585` add real-snapshot focus cleanup,
pending-start invalidation and one navigation guard for original skin routes.
Fresh analysis, 422 Flutter tests, six Android JUnit tests, ARM64 APK and one
Windows foundation smoke passed; normal Release was rebuilt, started and closed
cooperatively. Independent fix review has no open P1/P2. That review's APK was
26,702,036 bytes (`4c80a4b…2a9ee`), locally built only because no phone was connected.
Earlier installed APK/device evidence and the remaining gates are preserved in
the [final review handoff](android-phone-proof.md#final-pr-review-follow-up--2026-10-11).

| # | Task | Status |
|---|---|---|
| 11.1 | Android Flutter target scaffold | ✅ |
| 11.2 | ARM64 Rust/Flutter/Kotlin APK and strict projectM GLES compilation | ✅ |
| 11.3 | Original main Play/Pause/seek and EQ/playlist accepted; landscape main/preset separation evidenced; landscape views accepted; small title/focus pending | 🔄 |
| 11.4 | Same owner through fullscreen/Back, three view cycles, rotation, Home/reopen and short background/lock; broader lifecycle checks pending | 🔄 |
| 11.5 | Actual notification transport/seek, competing media-focus pause and human headphone route-loss pause evidenced; broader interruptions unqualified | 🔄 |
| 11.6 | SAF audio import (three files), unchanged skin/preset/texture copies with SHA-256 receipts; foreground service | ✅ |
| 11.7 | moto g72 Android 13/API 33 ARM64/GLES 3.2 on 4,096-byte pages; 16 KiB and other phones pending | 🔄 |
| 11.8 | Current production rc.2+4 APK device-tested; normal listening and same-key code2→4 retained-data update accepted. Older navigation/review APK receipts remain historical | ✅ |
| 11.9 | Two original skins and four PCM-fed GLES presets plus paired Windows panel renders evidenced; full manual pointer/visual comparison pending | 🔄 |

## Verification sources

- [Classic recovery handoff](classic-player-recovery.md): Windows native audio/windows, codec tests and shutdown regression.
- [Spectrum handoff](spectrum-analyzer.md): 27 Flutter / 40 Rust tests and Release spectrum/CPU evidence.
- [Historical pre-recovery audit](validation-2026-09-14-hu.md): historical findings, not current status.

A documentation reconciliation does not rerun runtime tests or upgrade untested platforms to supported status. Each future story must update its checked tasks, remaining acceptance work and this inventory together.
