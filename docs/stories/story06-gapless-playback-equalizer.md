# Story 06 – Gapless Playback & 10-Band Equalizer

**Phase:** 2 – Modern Audio & Streaming  
**Status:** Partial — EQ implemented; gapless and presets missing
**Priority:** High  
**Depends on:** Story 04, Story 05

---

## User Story
> As a user, I want gapless playback between tracks and a 10-band equalizer so that my listening experience is smooth and customizable.

---

## Verified state — 2026-09-19

**Implemented:** Ten real EQ bands, preamp, on/off, skin controls and current-setting persistence work.

**Remaining / scope:** No gapless scheduling/preload or transition test exists: queue advancement currently waits for the 250-ms Flutter status poll after EOF. Named preset save/load is missing; saving current settings is not preset support.

**Evidence:** `native/audio_engine/src/player.rs` (`Equalized`), `lib/services/player_controller.dart` (`pollNow`, `setEqualizer`), `lib/ui/skin/skin_panels.dart`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. Transitions between consecutive playlist tracks produce **no audible gap** (< 5 ms silence).
2. The **Equalizer Window** opens as a separate skin window (Winamp EQ style, 275×116 px).
3. EQ has **10 bands** at standard frequencies: 60 Hz, 170 Hz, 310 Hz, 600 Hz, 1 kHz, 3 kHz, 6 kHz, 12 kHz, 14 kHz, 16 kHz.
4. Each band slider adjusts ±12 dB in real time without audio interruption.
5. **Preamp** slider (±12 dB) applies global gain before the EQ.
6. EQ can be toggled on/off; off state applies flat (0 dB) response.
7. EQ presets can be saved and loaded (stored as JSON).
8. Current EQ settings persist across app restarts.

---

## Technical Notes

### Gapless Playback (Rust)
- Pre-decode the **next track** in a background thread while the current track is playing.
- Use a **double-buffer** strategy: when the current decoder finishes, the pre-decoded buffer is seamlessly switched in.
- `rodio` supports `Source::chain()` for basic gapless; consider custom implementation for full control.

### Equalizer (Rust)
- Implement a cascade of **10 biquad IIR bandpass filters** (one per band).
- Use the Audio EQ Cookbook (R. Bristow-Johnson) formulas for peaking EQ filters.
- Apply filters in the audio processing pipeline before the output sink.
- Expose per-band gain via:
  ```rust
  pub fn eq_set_band(band_index: u8, gain_db: f32);
  pub fn eq_set_preamp(gain_db: f32);
  pub fn eq_set_enabled(enabled: bool);
  ```

### Flutter: EQ Window
- Render using `eq.bmp` sprite from the loaded skin.
- Each band slider: vertical `GestureDetector` that maps Y-drag to ±12 dB.
- Preset save/load via a dropdown in the EQ window title bar.

---

## Tasks

- [ ] 6.1: Gapless next-track preparation and native transition
- [x] 6.2: Ten-band biquad EQ
- [x] 6.3: EQ/preamp/enabled bridge API
- [x] 6.4: Separate skinned EQ panel
- [x] 6.5: Ten band sliders and preamp
- [ ] 6.6: Named EQ preset save/load
- [ ] 6.7: Measured gapless transition integration test
- [x] 6.8: EQ on/off and current-setting persistence

---

## Definition of Done
Tracks transition without audible gap; EQ window opens with 10 functional bands; adjustments apply in real time; presets persist across restarts.
