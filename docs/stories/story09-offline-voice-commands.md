# Story 09 – Offline Voice Commands

**Phase:** 3 – AI & Mobile Port  
**Status:** Not started  
**Priority:** Medium  
**Depends on:** Story 05

---

## User Story
> As a user, I want to give voice commands to the player without an internet connection so that I can control playback hands-free and privately.

---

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
- [ ] Obtain / convert Whisper small model to ONNX format
- [ ] Rust: add `ort` and `cpal` crates, implement Whisper inference in `whisper.rs`
- [ ] Rust: implement energy-threshold VAD
- [ ] Rust: implement intent parser in `command.rs`
- [ ] Rust: expose `start_listening()`, `stop_listening()`, `get_last_command()` via bridge
- [ ] Flutter: implement `AiService` and mic button widget
- [ ] Flutter: microphone permission handling
- [ ] Flutter: command toast notifications
- [ ] Performance test: measure end-to-end latency

---

## Definition of Done
User can tap the mic button, say "Next" or "Play Nirvana", and the player responds correctly within 2 s; no internet connection required; audio playback is uninterrupted.
