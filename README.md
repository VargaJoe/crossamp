# CrossAmp

**A modern, cross-platform music player with retro Winamp skin support, AI voice control, and unified local/streaming library.**

> Windows · Linux · Android · Flutter + Rust · ONNX AI

---

## What is CrossAmp?

CrossAmp brings back the iconic Winamp 2.x experience with a 2026-era tech stack. Load any classic `.wsz` skin and get pixel-perfect rendering — then go further with gapless playback, a 10-band equalizer, real-time spectrum analyzer, Spotify/YouTube Music integration, and fully offline AI voice commands.

---

## Features

| Feature | Status |
|---|---|
| `.wsz` Winamp skin rendering | 🔲 Planned |
| Local MP3/FLAC playback | 🔲 Planned |
| Gapless playback + 10-band EQ | 🔲 Planned |
| Real-time spectrum analyzer | 🔲 Planned |
| Spotify & YouTube Music streaming | 🔲 Planned |
| Offline AI voice commands (Whisper) | 🔲 Planned |
| AI Smart Shuffle (local LLM) | 🔲 Planned |
| Android touch-optimized skin | 🔲 Planned |

---

## Tech Stack

- **UI:** Flutter ≥ 3.22 (Dart 3.4)
- **Audio Engine:** Rust 2021 (`rodio`, `symphonia`)
- **Flutter ↔ Rust Bridge:** `flutter_rust_bridge` v2
- **AI Inference:** ONNX Runtime (`ort` crate) — Whisper + sentence transformers
- **Streaming:** Spotify Web API, YouTube Data API v3

---

## Project Structure

```
crossamp/
├── lib/                    # Flutter/Dart application
│   ├── ui/                 # Skin widgets, player UI
│   ├── services/           # Library, streaming, AI services
│   └── bridge/             # flutter_rust_bridge generated code
├── native/                 # Rust workspace
│   ├── audio_engine/       # Playback, decoding, EQ, FFT
│   ├── skin_engine/        # .wsz parser, bitmap extraction
│   └── ai_engine/          # ONNX Whisper + LLM inference
└── docs/                   # Architecture docs + user stories
    ├── architecture.md
    ├── implementation-tasks.md
    └── stories/
```

---

## Getting Started

### Prerequisites
- Flutter SDK ≥ 3.22 ([install](https://docs.flutter.dev/get-started/install))
- Rust toolchain ≥ 1.78 ([install](https://rustup.rs))
- `flutter_rust_bridge_codegen` CLI

```bash
cargo install flutter_rust_bridge_codegen
```

### Build (Desktop)

```bash
# Clone
git clone https://github.com/VargaJoe/crossamp.git
cd crossamp

# Install Flutter deps
flutter pub get

# Generate Rust bridge bindings
flutter_rust_bridge_codegen generate

# Run on Windows
flutter run -d windows

# Run on Linux
flutter run -d linux
```

### Build (Android)

```bash
# Install cargo-ndk
cargo install cargo-ndk
rustup target add aarch64-linux-android armv7-linux-androideabi

# Build APK
flutter build apk --release
```

### Tests

```bash
flutter test          # Dart unit tests
cargo test            # Rust unit tests (from native/ directory)
```

Unified test runner (recommended on Windows):

```powershell
./tests/run-tests.ps1
```

Optional: skip dependency refresh when already up to date:

```powershell
./tests/run-tests.ps1 -SkipPubGet
```

---

## Branch Strategy

| Branch | Purpose |
|---|---|
| `main` | Stable releases — merged manually by maintainer |
| `develop` | Integration branch — every commit = one completed feature |
| `feature/*` | Individual feature development |

**Workflow:**
1. Branch off `develop`: `git checkout -b feature/my-feature develop`
2. Develop and commit freely on the feature branch
3. Open a PR from `feature/*` → `develop`
4. PR is merged via **squash merge** (one clean commit per feature)
5. `main` receives periodic merges from `develop` at stable milestones

---

## Roadmap

See [docs/implementation-tasks.md](docs/implementation-tasks.md) for the detailed task tracker.

- **Phase 1 (MVP):** Skin rendering, local playback, playlist
- **Phase 2:** Gapless EQ, spectrum analyzer, streaming services
- **Phase 3:** Offline AI voice commands, Smart Shuffle, Android port

---

## License

MIT License — see [LICENSE](LICENSE) for details.

---

## Contributing

Contributions welcome! Please read the branch strategy above and open a PR against `develop`.
