# Story 06 – Gapless Playback & 10-Band Equalizer

**Phase:** 2 – Modern Audio & Streaming  
**Status:** Partial — three transition modes and EQ implemented; listening/performance qualification remains
**Priority:** High  
**Depends on:** Story 04, Story 05

---

## User Story
> As a user, I want gapless playback between tracks and a 10-band equalizer so that my listening experience is smooth and customizable.

**Clarified requirement:** Radio-style continuous listening is required: remove leading/trailing source silence and overlap adjacent songs, including authored fades. The implemented choices are Original, Crossfade and Beat-synced crossfade. Avoiding a player-added buffering gap remains the baseline in each mode. The [playback transitions handoff](../playback-transitions.md) is the canonical implementation and validation record; the [radio mix plan](../radio-mix-playback-plan.md) retains design history and broader acceptance targets.

---

## Implementation and validation state — 2026-09-26

**Implemented:** Native queue progression, bounded rolling source-edge analysis using the playback decoder, overlapping PCM, midpoint source-time handover, queue/transport invalidation and continuous EQ/analyzer output. Beat-synced crossfade aligns reliable local beat estimates with pitch-preserving tempo correction and explains ordinary-crossfade fallback when confidence or preparation is insufficient. **Player menu → Transition between tracks** exposes three checked choices and Auto or manual 1/2/3/5/8/10-second lengths. Auto follows sustained quiet source endings while retaining interior pauses; fixed durations remain available. Missing preferences default to Crossfade at 5 seconds; startup never autoplays. Settings persist and auxiliary windows share the main audio owner. The track-title tooltip shows mode, progress and fallback notices. Ten real EQ bands, preamp, on/off and skin controls work. The EQ window's **PRESETS** menu applies built-in Flat, saves/replaces/deletes named presets, and restores them from JSON.

**Remaining / scope:** Physical music listening sign-off and broader long/short-file, spectrum on/off and 100-transition performance qualification remain pending. Numerical gates and dated Release results are recorded in the [transition handoff](../playback-transitions.md). Those transition measurements target Windows; the later [Android proof](../android-phone-proof.md) has separate bounded local-player evidence and does not qualify this performance matrix. Technical gapless evidence and codec limits are recorded in [gapless playback](../gapless-playback.md). UI polling only observes native transitions. Longer playback stabilization remains deferred under [the roadmap's accepted order](../implementation-tasks.md#planning-order).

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
10. Original, Crossfade and Beat-synced crossfade modes and transition length are discoverable and persist; Original retains source content with technical gapless intact. Transport, queue edits, short tracks and transition timing follow the [transition contract](../playback-transitions.md).
11. Beat synchronization uses reliable local timing with pitch-preserving tempo correction; uncertain transitions fall back to ordinary crossfade with an explanation.

---

## Technical Notes

### Gapless Playback (Rust)
- A background decoder worker prepares a bounded PCM queue, including successor tracks.
- One continuous 48 kHz stereo source retains EQ/analyzer state across native boundaries.
- Generation invalidation rejects stale lookahead after queue edits; load/seek/stop replace or discard the stream.
- See [measurement and codec limits](../gapless-playback.md).

### Equalizer (Rust)
- Implement a cascade of **10 biquad IIR peaking EQ filters** (one per band).
- Use the Audio EQ Cookbook (R. Bristow-Johnson) formulas for peaking EQ filters.
- Apply filters in the audio processing pipeline before the output sink.
- Expose per-band gain via:
  ```rust
  pub fn eq_set_band(band_index: u8, gain_db: f32);
  pub fn eq_set_preamp(gain_db: f32);
  pub fn eq_set_enabled(enabled: bool);
  ```

### Flutter: EQ Window
- Render using `eqmain.bmp` sprites from the loaded skin.
- Each band slider: vertical `GestureDetector` that maps Y-drag to ±12 dB.
- Named preset save/load uses the EQ panel's **PRESETS** menu.

---

## Tasks

- [x] 6.1: Gapless next-track preparation and native transition
- [x] 6.2: Ten-band biquad EQ
- [x] 6.3: EQ/preamp/enabled bridge API
- [x] 6.4: Separate skinned EQ panel
- [x] 6.5: Ten band sliders and preamp
- [x] 6.6: Named EQ preset save/load
- [x] 6.7: Measured gapless transition integration test
- [x] 6.8: EQ on/off and current-setting persistence
- [x] 6.9: Rolling source-edge analysis and bounded playback-decoder preparation
- [x] 6.10: Native overlap mixer, source clocks and queue/transport race handling
- [x] 6.11: Three transition modes, bridge, controls and preference persistence
- [ ] 6.12: Partial — numerical PCM tests pass; physical music listening and broader performance qualification remain; current Release evidence is in the transition handoff
- [x] 6.13: Confident beat alignment, pitch-preserving tempo correction and explained crossfade fallback

---

## Definition of Done
Crossfade removes detected edge silence and audibly overlaps consecutive songs; Original retains authored content without player-added gaps. Beat-synced crossfade aligns reliable beats and explains fallback. Mode/length persist and transport remains correct during overlaps. EQ window opens with 10 functional bands; adjustments apply in real time; named presets persist across restarts. Technical gapless evidence alone does not satisfy the continuous-listening requirement; physical listening and broader performance qualification are still required.
