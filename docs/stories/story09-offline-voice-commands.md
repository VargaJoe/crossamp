# Story 09 – Offline Voice Commands

**Phase:** 3 – AI & Mobile Port  
**Status:** Not started
**Priority:** Medium  
**Depends on:** Story 05

---

## User Story
> As a user, I want to give voice commands to the player without an internet connection so that I can control playback hands-free and privately.

---

## Verified state — 2026-09-19

**Implemented:** Only the AI workspace crate scaffold exists.

**Remaining / scope:** No microphone capture, recognition model, intent parser or voice-command UI is implemented.

**Evidence:** `native/ai_engine/src/lib.rs` is a stub. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. A **microphone button** in the skin UI activates voice capture.
2. Speech is transcribed locally using **Whisper** (small model, ≤ 150 MB) via ONNX Runtime — no internet required.
3. The following commands are recognized and executed:
   - "Play", "Pause", "Stop", "Next", "Previous"
   - "Play [artist/track name]" — searches local library
   - "Volume up / down"
   - "Shuffle on / off"
4. Unrecognized commands show a brief toast notification; the player state is unchanged.
5. Transcription latency from end-of-speech to command execution is < 2 seconds on a mid-range CPU.
6. Voice processing never blocks the audio thread.

---

## Technical Notes

### Rust: `ai_engine` crate
```
ai_engine/
└── src/
    ├── lib.rs
    ├── whisper.rs     # ONNX Whisper inference
    ├── command.rs     # Intent parsing (rule-based NLP)
    └── api.rs         # Bridge API
```

**ONNX Runtime:**
- Use `ort` crate (Rust bindings for ONNX Runtime).
- Load `whisper-small.onnx` from the app's assets at startup.
- Input: 30-second PCM float32 audio chunk at 16 kHz.
- Output: transcribed text string.

**Microphone Capture:**
- Use `cpal` (already transitively available via `rodio`) for microphone input.
- Capture audio in a dedicated thread, VAD (Voice Activity Detection) to detect start/end of speech.
- Simple energy-threshold VAD is sufficient for MVP.

**Intent Parsing (`command.rs`):**
- Rule-based: lowercase the transcription, match against a keyword map.
- For "Play [query]", extract the substring after "play" and pass to `LibraryService.search()`.
- No LLM required at this stage; keep it deterministic.

### Flutter Side
- `AiService` wraps bridge calls.
- Microphone permission request via `permission_handler`.
- Visual feedback: pulsing mic icon while recording, transcript appears as a toast.
- Long-press mic button → continuous listen mode; single tap → one-shot command.

---

## Tasks

- [ ] 9.1: Obtain / convert Whisper small ONNX model
- [ ] 9.2: Rust: `ort` + `cpal` + Whisper inference
- [ ] 9.3: Rust: energy-threshold VAD
- [ ] 9.4: Rust: intent parser (command.rs)
- [ ] 9.5: Rust: bridge API (start/stop/get_last_command)
- [ ] 9.6: Flutter: `AiService` + mic button widget
- [ ] 9.7: Flutter: microphone permission handling
- [ ] 9.8: Flutter: command toast notifications
- [ ] 9.9: Latency performance test
- [ ] 9.10: End-to-end voice command evaluation

---

## Definition of Done
User can tap the mic button, say "Next" or "Play Nirvana", and the player responds correctly within 2 s; no internet connection required; audio playback is uninterrupted.
