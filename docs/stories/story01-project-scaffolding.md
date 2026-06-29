# Story 01 – Project Scaffolding

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Not started  
**Priority:** Critical (blocks everything else)

---

## User Story
> As a developer, I need a working Flutter Desktop project with a Rust backend bridge so that subsequent features can be built on a solid, reproducible foundation.

---

## Acceptance Criteria
1. `flutter create --template=app cross_amp` produces a buildable project targeting Windows, Linux, and Android.
2. A Rust workspace (`native/`) exists alongside the Flutter project with at least one Rust crate (`audio_engine`).
3. `flutter_rust_bridge` is configured and a minimal "ping" function call works end-to-end (Flutter calls Rust, receives a response).
4. `flutter run -d windows` and `flutter run -d linux` both launch without errors.
5. CI-friendly: `flutter test` and `cargo test` pass on a clean clone.

---

## Technical Notes

### Flutter Side
- Use Flutter SDK ≥ 3.22 (stable).
- Target platforms: `windows`, `linux`, `android` — add via `flutter create` flags.
- Minimum Dart SDK: 3.4.

### Rust Side
- Rust edition: 2021.
- Crate structure:
  ```
  native/
  ├── Cargo.toml          # workspace root
  ├── audio_engine/       # Crate: playback, decoding
  ├── skin_engine/        # Crate: .wsz parser
  └── ai_engine/          # Crate: ONNX inference (stub for now)
  ```
- Use `flutter_rust_bridge` v2 code generation.

### Bridge Setup
- Run `flutter_rust_bridge_codegen generate` after defining the first API in `src/api.rs`.
- Protobuf is preferred for complex messages; plain JSON acceptable for MVP.

---

## Tasks
- [ ] Run `flutter create` with multi-platform flags
- [ ] Initialize Rust workspace with three crates (stubs OK for non-audio crates)
- [ ] Add `flutter_rust_bridge` dependency to `pubspec.yaml` and `Cargo.toml`
- [ ] Implement `ping() -> String` in Rust, call from Flutter, verify output in console
- [ ] Add `flutter test` and `cargo test` to project README

---

## Definition of Done
All acceptance criteria are met, the project builds on both Windows and Linux, and the Flutter→Rust "ping" works.
