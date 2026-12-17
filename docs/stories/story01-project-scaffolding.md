# Story 01 – Project Scaffolding

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Partial — scaffolding implemented; platform validation pending
**Priority:** Critical (blocks everything else)

---

## User Story
> As a developer, I need a working Flutter Desktop project with a Rust backend bridge so that subsequent features can be built on a solid, reproducible foundation.

---

## Verified state — 2026-12-13

**Implemented:** Flutter targets, three Rust crates, bridge ping and Windows build/test workflow exist.

**Linux follow-up:** The [local beta](../public-source.md#linux-local-beta)
builds from a Git source snapshot and starts in a Debian 12 amd64 Xvfb session.
Clean-clone validation across every original target remains open.
The initial Android scaffold did not qualify an app;
the later [Android milestone](story11-android-mobile-port.md) records bounded
older physical-device proof, with current v3 acceptance still unrun.

**Evidence:** `lib/main.dart`, `native/Cargo.toml`, `native/audio_engine/src/api/simple.rs`, `tests/run-tests.ps1`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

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

- [x] 1.1: Flutter platform project scaffolds
- [x] 1.2: Three-crate Rust workspace
- [x] 1.3: Flutter Rust Bridge integration
- [x] 1.4: Rust/Flutter ping smoke test
- [x] 1.5: Document build/test commands
- [ ] 1.6: Linux launch verified under Xvfb. Complete original-target clean-clone validation.

---

## Definition of Done
All acceptance criteria are met, the project builds on both Windows and Linux, and the Flutter→Rust "ping" works.
