# CrossAmp – Architecture Overview

## Vision
CrossAmp is a modern, cross-platform (Windows, Linux, Android) music player that combines the nostalgic aesthetics of early 2000s Winamp skins (.wsz) with 2026-era technology: AI voice control, local LLM recommendations, and a unified local/streaming library.

---

## Tech Stack

| Layer | Technology | Purpose |
|---|---|---|
| UI / Frontend | Flutter | Cross-platform pixel-perfect GUI |
| Audio Engine | Rust (`rodio` / `miniaudio`) | High-performance, stutter-free audio |
| Flutter ↔ Rust Bridge | `flutter_rust_bridge` + Protobuf/JSON | Safe FFI communication |
| AI / Speech | ONNX Runtime (Whisper, lightweight LLM) | Local offline AI processing |
| Streaming APIs | YouTube Music API, Spotify Web API | External stream integration |

---

## High-Level Module Breakdown

```
crossamp/
├── lib/                        # Flutter app (Dart)
│   ├── ui/
│   │   ├── skin/               # Skin rendering widgets
│   │   ├── player/             # Main window, equalizer, playlist
│   │   └── settings/           # App settings screen
│   ├── services/
│   │   ├── library_service.dart
│   │   ├── streaming_service.dart
│   │   └── ai_service.dart
│   └── bridge/                 # flutter_rust_bridge generated glue
├── native/                     # Rust workspace
│   ├── audio_engine/           # Playback, EQ, gapless
│   ├── skin_engine/            # .wsz parser
│   └── ai_engine/              # ONNX Whisper + LLM inference
└── docs/
    ├── architecture.md         # This file
    ├── stories/                # User story specs
    └── implementation-tasks.md # Progress tracker
```

---

## Development Phases

| Phase | Theme | Status |
|---|---|---|
| Phase 1 | Classic Foundation (MVP) | Not started |
| Phase 2 | Modern Audio & Streaming | Not started |
| Phase 3 | AI & Mobile Port | Not started |

---

## Key Constraints
- **Audio thread isolation**: Rust audio engine runs in dedicated threads; never blocked by UI or AI workloads.
- **Skin pixel accuracy**: Main window is exactly 275×116 px; sprite coordinates must match original Winamp 2.x layout.
- **Portability**: No platform-specific hacks — Flutter + Rust cross-platform crates only.
- **Local-first AI**: All AI features (voice, recommendations) work fully offline.

## Implemented remote source architecture — 2026-09-30

Local audio retains Rodio/Symphonia. Remote audio uses a Rust certificate-verifying HTTP ingress, a cancellable FFmpeg subprocess and the existing bounded PCM/EQ/spectrum/transition chain. The typed queue distinguishes local files, finite HTTP media and live streams. Live/unknown boundaries use Original; provider account integration remains future work. See [the architectural decision, qualified runtime and support matrix](remote-media-sources.md).
