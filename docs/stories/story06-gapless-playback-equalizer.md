# Story 06 – Gapless Playback & 10-Band Equalizer

**Phase:** 2 – Modern Audio & Streaming  
**Status:** Partial — technical gapless and EQ implemented; radio mix and named presets missing
**Priority:** High  
**Depends on:** Story 04, Story 05

---

## User Story
> As a user, I want gapless playback between tracks and a 10-band equalizer so that my listening experience is smooth and customizable.

**Clarified requirement:** Joe means radio-style continuous listening: remove leading/trailing source silence and overlap adjacent songs, including authored fades. Avoiding a player-added buffering gap is a necessary baseline, not completion of that feature. The [radio mix implementation plan](../radio-mix-playback-plan.md) defines controls, native behavior, checkpoints and acceptance evidence. It continues on the existing branch; mixing is not implemented or switchable yet.

---

## Verified state — 2026-09-19

**Implemented:** Native queue progression, background next-track preparation, continuous EQ/analyzer PCM, queue-edit invalidation and UI snapshot synchronization. Ten real EQ bands, preamp, on/off, skin controls and current-setting persistence work.

**Remaining / scope:** Radio mix requires source-edge silence detection/removal, overlapping playback, user controls and its own audible-output tests. Named preset save/load remains a separate task; saving current settings is not preset support. Technical gapless validation and exact codec/platform limits are recorded in [gapless playback](../gapless-playback.md). UI polling only observes native transitions.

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
9. Radio mix skips detected source-edge silence and overlaps the playable end/start of consecutive songs; a fade-plus-silence fixture proves the audible outcome, not just the absence of added buffering.
10. Radio mix mode and transition length are discoverable and persist; Original / Album mode retains source content with technical gapless intact. Transport, queue edits, short tracks and transition timing follow the [radio mix contract](../radio-mix-playback-plan.md).

---

## Technical Notes

### Gapless Playback (Rust)
- A background decoder worker prepares a bounded PCM queue, including successor tracks.
- One continuous 48 kHz stereo source retains EQ/analyzer state across native boundaries.
- Generation invalidation rejects stale lookahead after queue edits; load/seek/stop replace or discard the stream.
- See [measurement and codec limits](../gapless-playback.md).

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

- [x] 6.1: Gapless next-track preparation and native transition
- [x] 6.2: Ten-band biquad EQ
- [x] 6.3: EQ/preamp/enabled bridge API
- [x] 6.4: Separate skinned EQ panel
- [x] 6.5: Ten band sliders and preamp
- [ ] 6.6: Named EQ preset save/load
- [x] 6.7: Measured gapless transition integration test
- [x] 6.8: EQ on/off and current-setting persistence
- [ ] 6.9: Source-edge analysis and bounded preparation with measured performance
- [ ] 6.10: Native overlap mixer, source clocks and queue/transport race handling
- [ ] 6.11: Radio mix controls, bridge and preference persistence
- [ ] 6.12: Rendered PCM, Release, listening and performance evidence for radio mix

---

## Definition of Done
Radio mix removes detected edge silence and audibly overlaps consecutive songs; Original / Album retains authored content without player-added gaps. Mode/length persist and transport remains correct during overlaps. EQ window opens with 10 functional bands; adjustments apply in real time; presets persist across restarts. Technical gapless evidence alone does not satisfy the continuous-listening requirement.
