# Original CrossAmp kickoff — historical proposal

This preserved proposal predates the implemented player. Its AI, voice and
account-based streaming ideas are aspirations, not current features or acceptance
criteria. It is retained for context; use the [current roadmap](../implementation-tasks.md),
[architecture](../architecture.md) and [documentation index](../README.md).
The scaffold instructions below describe the original start and must not be
reapplied to the existing application.

---

# PROJECT KICKOFF: CrossAmp

## 1. VISION
CrossAmp is a modern, cross-platform (Windows, Linux, Android) desktop-first music player. It combines the nostalgic aesthetics of the early 2000s (Winamp .wsz skin compatibility) with 2026 cutting-edge technology: AI-driven voice control, local LLM recommendations, and unified local/streaming library management.

---

## 2. KEY FEATURES
- Retro Skin Engine: Pixel-perfect rendering of classic .wsz (Winamp 2.x) skins.
- Hybrid Library: Unified view of local MP3/FLAC files and streaming services (API-based).
- AI Voice Layer: Local-first voice commands (e.g., "Play some 90s Grunge") using Whisper/Llama.
- Cross-Platform: Single codebase for Desktop and Mobile.
- Open Source Spirit: Community-driven, modular architecture.

---

## 3. TECH STACK
- Frontend UI: Flutter (for pixel-perfect widget positioning and cross-platform GUI).
- Audio Engine & Logic: Rust (via flutter_rust_bridge) for high-performance audio decoding and safety.
- Audio Library: miniaudio or rodio (Rust-based).
- AI Processing: ONNX Runtime (local execution of Whisper and lightweight LLMs).
- Communication: Protobuf or JSON-based bridge between Flutter and Rust.

---

## 4. USER STORIES & DEVELOPMENT PHASES

### Phase 1: The "Classic" Foundation (MVP)
- As a user, I want to load a .wsz skin file so that the player looks like classic Winamp.
- As a user, I want to play local MP3 files with basic controls (Play, Pause, Stop, Seek).
- As a developer, I need a Skin Parser that extracts .bmp files from a ZIP and maps them to Flutter widgets.

### Phase 2: Modern Audio & Streaming
- As a user, I want gapless playback and a 10-band equalizer.
- As a user, I want to connect my YouTube Music/Spotify account via API to play streams within the skin.
- As a user, I want to see a real-time spectrum analyzer (Visualizer) synced with the audio.

### Phase 3: The AI & Mobile Port
- As a user, I want to give voice commands to the player without an internet connection.
- As a user, I want an AI-generated "Smart Shuffle" based on my listening habits and mood.
- As a user, I want to use the same app on my Android phone with a touch-optimized version of the skin.

---

## 5. TECHNICAL CONSTRAINTS & GOALS
- Performance: Audio must never stutter, regardless of UI or AI load (use dedicated Rust threads).
- Accuracy: Skin elements (main.bmp, cbuttons.bmp) must match the original Winamp coordinates exactly.
- Portability: Avoid platform-specific hacks; rely on Flutter and Rust's cross-platform crates.

---

## 6. INSTRUCTIONS FOR COPILOT
1. Start by scaffolding a Flutter Desktop project named 'cross_amp'.
2. Create a 'skin_engine' module responsible for unzipping .wsz files and identifying core .bmp assets.
3. Set up the Rust bridge for the audio backend.
4. Focus on the 'Main Window' layout first, adhering to the 275x116 classic Winamp dimensions.