# Story 04 – Basic Audio Playback

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Partial — Windows and Linux virtual playback validated
**Priority:** Critical  
**Depends on:** Story 01, Story 03

---

## User Story
> As a user, I want to play local MP3 files with basic controls (Play, Pause, Stop, Seek, Volume) so that I can listen to my music collection.

---

## Verified state — 2026-12-13

**Implemented:** Real MP3/FLAC/WAV/OGG playback, file picking, transport, seeking, output volume and time display are implemented; Windows device/E2E and Release evidence is recorded.

**Linux:** The [virtual desktop test](../public-source.md#isolated-linux-test-from-a-git-checkout)
clicks the release player's play, pause, resume, next and stop controls. It
samples the private PulseAudio monitor after each click and checks 440 Hz
from a local WAV, silence, 440 Hz again, 880 Hz from a loopback MP3 stream
and silence. The radio continues after the MilkDrop window closes.

**Remaining / scope:** Physical Linux input and audio checks are open.
The September 19 slice used filename titles. The later [local
library milestone](story05-local-library-management.md) added native tag/duration
probing in `native/audio_engine/src/metadata.rs`, with filename fallback for
missing tags.

**Evidence:** `native/audio_engine/src/player.rs`, `native/audio_engine/src/api/player.rs`, `lib/services/player_controller.dart`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. User can open a single MP3 or FLAC file via a native file-picker dialog.
2. Playback starts immediately after file selection.
3. Transport controls work correctly:
   - **Play** – starts or resumes playback
   - **Pause** – pauses at current position
   - **Stop** – stops and resets position to 0
   - **Seek** – dragging the position bar jumps to any point in the track
4. Volume bar (0–100%) controls output level in real time.
5. Time display updates every 500 ms showing elapsed or remaining time (toggle on click).
6. Track title marquee shows the filename (or ID3 title if available).
7. No audio glitches or stuttering under normal desktop load.
8. Playback works on Windows and Linux.

---

## Technical Notes

### Rust: `audio_engine` crate
```
audio_engine/
└── src/
    ├── lib.rs
    ├── player.rs      # State machine: Stopped/Playing/Paused
    ├── decoder.rs     # MP3/FLAC decoding via Symphonia
    └── api.rs         # Bridge API
```

**Recommended Rust crates:**
- `rodio` — high-level audio output (wraps CPAL).
- `symphonia` — pure-Rust audio decoder supporting MP3, FLAC, AAC, OGG.
- `id3` — ID3 tag reading for track metadata.

**Bridge API (Rust → Flutter):**
```rust
pub fn player_load(path: String) -> Result<TrackInfo, String>;
pub fn player_play() -> Result<(), String>;
pub fn player_pause() -> Result<(), String>;
pub fn player_stop() -> Result<(), String>;
pub fn player_seek(position_ms: u64) -> Result<(), String>;
pub fn player_set_volume(volume: f32) -> Result<(), String>; // 0.0 – 1.0
pub fn player_get_position_ms() -> u64;
pub fn player_get_duration_ms() -> u64;
```

**Thread Model:**
- Rust decoding and audio output run on a dedicated thread (not the bridge/main thread).
- Use `std::sync::Arc<Mutex<PlayerState>>` for cross-thread state sharing.
- Never block the audio callback thread with I/O.

### Flutter Side
- `PlayerService` (singleton) wraps all bridge calls.
- A `Timer.periodic(500ms)` polls `player_get_position_ms()` to update the UI.
- `file_picker` package for the open-file dialog.

### Control Button Sprites (from `cbuttons.bmp`)
Winamp 2.x button sprite offsets (161×18 px sheet, each button ~23×18 px):

| Button | X offset |
|---|---|
| Previous | 0 |
| Play | 23 |
| Pause | 46 |
| Stop | 69 |
| Next | 92 |

Use `CustomPaint` or `ClipRect`+`Positioned` to extract sprites.

---

## Tasks

- [x] 4.1: Rodio codecs for supported local formats (no separate ID3 integration)
- [x] 4.2: Rust audio-owner playback state
- [x] 4.3: Load/play/pause/stop/seek/volume bridge
- [x] 4.4: PlayerController + NativeAudioBackend (replaces planned singleton)
- [x] 4.5: Sprite transport buttons
- [x] 4.6: Seek slider
- [x] 4.7: Classic horizontal volume slider
- [x] 4.8: Native file picker action
- [x] 4.9: 250-ms status polling for time/seek UI
- [x] 4.10: Windows device/Release and user-confirmed recovery checks
- [ ] 4.11: Linux playback validation (virtual output passed, physical output pending)

---

## Definition of Done
A user can pick an MP3/FLAC file, play it, pause, seek, and stop via the skin UI; volume works; time display reflects current position; no stuttering observed.
