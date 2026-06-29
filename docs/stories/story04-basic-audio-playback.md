# Story 04 – Basic Audio Playback

**Phase:** 1 – Classic Foundation (MVP)  
**Status:** Not started  
**Priority:** Critical  
**Depends on:** Story 01, Story 03

---

## User Story
> As a user, I want to play local MP3 files with basic controls (Play, Pause, Stop, Seek, Volume) so that I can listen to my music collection.

---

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
- [ ] Add `rodio`, `symphonia`, `id3` crates to `audio_engine/Cargo.toml`
- [ ] Implement `Player` state machine in Rust (`player.rs`)
- [ ] Implement bridge API functions in `api.rs`
- [ ] Flutter: implement `PlayerService` singleton
- [ ] Flutter: implement `ControlButtons` widget with sprite extraction
- [ ] Flutter: implement `PositionBar` (seekable slider)
- [ ] Flutter: implement `VolumeBar` (vertical slider mapped to volume)
- [ ] Integrate `file_picker` and wire up open-file action
- [ ] Wire position polling timer to `TimeDisplay` and `PositionBar`
- [ ] Manual test: play, pause, seek, stop on MP3 and FLAC files

---

## Definition of Done
A user can pick an MP3/FLAC file, play it, pause, seek, and stop via the skin UI; volume works; time display reflects current position; no stuttering observed.
