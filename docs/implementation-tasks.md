# CrossAmp – Implementation Tasks

Progress tracker for all stories and tasks. Update this file as work progresses.

Current implemented behavior and platform limits: [classic player recovery](classic-player-recovery.md) and [spectrum analyzer](spectrum-analyzer.md). Older story checklists describe the original plan, not release guarantees.

**Legend:** ⬜ Not started | 🔄 In progress | ✅ Done | ❌ Blocked

---

## Phase 1: Classic Foundation (MVP)

### Story 01 – Project Scaffolding
[docs/stories/story01-project-scaffolding.md](stories/story01-project-scaffolding.md)  
**Status:** ✅ Done

| # | Task | Status |
|---|---|---|
| 1.1 | Run `flutter create` with multi-platform flags | ✅ |
| 1.2 | Initialize Rust workspace with 3 crates | ✅ |
| 1.3 | Add `flutter_rust_bridge` to pubspec + Cargo | ✅ |
| 1.4 | Implement `ping()` Rust→Flutter smoke test | ✅ |
| 1.5 | Document build commands in README | ✅ |

---

### Story 02 – WSZ Skin Parser
[docs/stories/story02-wsz-skin-parser.md](stories/story02-wsz-skin-parser.md)  
**Status:** ✅ Done

| # | Task | Status |
|---|---|---|
| 2.1 | Add `zip` and `image` crates to `skin_engine` | ✅ |
| 2.2 | Implement `SkinAsset` enum and ZIP extraction | ✅ |
| 2.3 | Implement fallback placeholder bitmaps | ✅ |
| 2.4 | Expose `load_skin(path)` via bridge API | ✅ |
| 2.5 | Unit tests with known `.wsz` fixture | ✅ |
| 2.6 | Flutter `SkinProvider` + `SkinImageCache` | ✅ |

---

### Story 03 – Main Window Layout
[docs/stories/story03-main-window-layout.md](stories/story03-main-window-layout.md)  
**Status:** 🔄 In progress

| # | Task | Status |
|---|---|---|
| 3.1 | Add `window_manager`, configure fixed 275×116 window | ✅ |
| 3.2 | Create `WinampCoords` constants file | ✅ |
| 3.3 | Implement `MainWindow` Stack layout | ✅ |
| 3.4 | Implement `SkinBackground` widget | ✅ |
| 3.5 | Implement `TitleBar` (draggable + close) | ✅ |
| 3.6 | Implement `TimeDisplay` (digit sprites) | ✅ |
| 3.7 | Implement `TrackTitleMarquee` | ✅ |
| 3.8 | Pixel accuracy verification vs Winamp 2.x reference | ⬜ |

---

### Story 04 – Basic Audio Playback
[docs/stories/story04-basic-audio-playback.md](stories/story04-basic-audio-playback.md)  
**Status:** ⬜ Not started

| # | Task | Status |
|---|---|---|
| 4.1 | Add `rodio`, `symphonia`, `id3` to `audio_engine` | ⬜ |
| 4.2 | Implement `Player` state machine in Rust | ⬜ |
| 4.3 | Implement bridge API (load/play/pause/stop/seek/volume) | ⬜ |
| 4.4 | Flutter `PlayerService` singleton | ⬜ |
| 4.5 | `ControlButtons` widget with sprite extraction | ⬜ |
| 4.6 | `PositionBar` (seekable slider) | ⬜ |
| 4.7 | `VolumeBar` (vertical slider) | ⬜ |
| 4.8 | Integrate `file_picker` for open-file action | ⬜ |
| 4.9 | Position polling timer → `TimeDisplay` + `PositionBar` | ⬜ |
| 4.10 | Manual test: MP3 + FLAC on Windows and Linux | ⬜ |

---

### Story 05 – Local Library Management
[docs/stories/story05-local-library-management.md](stories/story05-local-library-management.md)  
**Status:** ⬜ Not started

| # | Task | Status |
|---|---|---|
| 5.1 | Rust: `walkdir` crate + `scan_folder` implementation | ⬜ |
| 5.2 | Rust: expose `scan_folder` via bridge | ⬜ |
| 5.3 | Flutter: `LibraryService` with persistence | ⬜ |
| 5.4 | Flutter: `PlaylistWindow` widget | ⬜ |
| 5.5 | Drag-and-drop track reordering | ⬜ |
| 5.6 | Previous/Next navigation wired to playlist | ⬜ |
| 5.7 | Persist and restore playlist on startup | ⬜ |

---

## Phase 2: Modern Audio & Streaming

### Story 06 – Gapless Playback & 10-Band Equalizer
[docs/stories/story06-gapless-playback-equalizer.md](stories/story06-gapless-playback-equalizer.md)  
**Status:** ⬜ Not started

| # | Task | Status |
|---|---|---|
| 6.1 | Rust: double-buffer gapless pre-decoding | ⬜ |
| 6.2 | Rust: 10-band biquad IIR EQ filter chain | ⬜ |
| 6.3 | Rust: EQ bridge API (set_band, preamp, enabled) | ⬜ |
| 6.4 | Flutter: `EQWindow` widget (skin-accurate) | ⬜ |
| 6.5 | Flutter: 10 vertical band sliders + preamp | ⬜ |
| 6.6 | Flutter: EQ preset save/load | ⬜ |
| 6.7 | Integration test: gapless transition | ⬜ |

---

### Story 07 – Spectrum Analyzer Visualizer
[docs/stories/story07-spectrum-analyzer.md](stories/story07-spectrum-analyzer.md)  
**Status:** ✅ Done (Windows validated)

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

---

### Story 08 – Streaming Service Integration
[docs/stories/story08-streaming-integration.md](stories/story08-streaming-integration.md)  
**Status:** ⬜ Not started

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

---

## Phase 3: AI & Mobile Port

### Story 09 – Offline Voice Commands
[docs/stories/story09-offline-voice-commands.md](stories/story09-offline-voice-commands.md)  
**Status:** ⬜ Not started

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

---

### Story 10 – AI Smart Shuffle
[docs/stories/story10-ai-smart-shuffle.md](stories/story10-ai-smart-shuffle.md)  
**Status:** ⬜ Not started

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

---

### Story 11 – Android Mobile Port
[docs/stories/story11-android-mobile-port.md](stories/story11-android-mobile-port.md)  
**Status:** ⬜ Not started

| # | Task | Status |
|---|---|---|
| 11.1 | Add Android platform to Flutter project | ⬜ |
| 11.2 | Set up `cargo-ndk` for ARM cross-compilation | ⬜ |
| 11.3 | Adaptive scale logic in `MainWindow` | ⬜ |
| 11.4 | Integrate `audio_service` for background playback | ⬜ |
| 11.5 | `AudioHandler` delegating to `PlayerService` | ⬜ |
| 11.6 | `AndroidManifest.xml` permissions + foreground service | ⬜ |
| 11.7 | Manual test on Android 10, 12, 14 | ⬜ |
| 11.8 | APK size measurement and optimization | ⬜ |

---

## Summary

| Story | Phase | Status | Priority |
|---|---|---|---|
| Story 01 – Project Scaffolding | 1 | ✅ Done | Critical |
| Story 02 – WSZ Skin Parser | 1 | ✅ Done | Critical |
| Story 03 – Main Window Layout | 1 | ⬜ Not started | Critical |
| Story 04 – Basic Audio Playback | 1 | ⬜ Not started | Critical |
| Story 05 – Local Library Management | 1 | ⬜ Not started | High |
| Story 06 – Gapless Playback & EQ | 2 | ⬜ Not started | High |
| Story 07 – Spectrum Analyzer | 2 | ✅ Done (Windows) | Medium |
| Story 08 – Streaming Integration | 2 | ⬜ Not started | Medium |
| Story 09 – Offline Voice Commands | 3 | ⬜ Not started | Medium |
| Story 10 – AI Smart Shuffle | 3 | ⬜ Not started | Low |
| Story 11 – Android Mobile Port | 3 | ⬜ Not started | Medium |
