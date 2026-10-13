# Story 07 – Spectrum Analyzer Visualizer

**Phase:** 2 – Modern Audio & Streaming  
**Status:** Done — Windows validated
**Priority:** Medium  
**Depends on:** Story 04

---

## User Story
> As a user, I want to see a real-time spectrum analyzer synced with the audio so that I have a visual representation of the music I'm playing.

---

## Verified state — 2026-09-19

**Implemented:** PCM spectrum, skin palette, peak hold, lifecycle handling and Windows Release performance checks are complete.

**Remaining / scope:** Scope is Windows; finite FFT bass resolution, host-specific CPU measurement and timeline-versus-physical-latency limits are documented in the spectrum handoff.

**Evidence:** [Spectrum handoff](../spectrum-analyzer.md). See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. The spectrum analyzer renders in the **75×16 px** area of the main window (Winamp standard position).
2. It displays **20 frequency bars** covering the audible range (20 Hz – 20 kHz, log scale).
3. Bars animate in real time, synchronized with the audio output (latency < 100 ms visual delay).
4. Each bar shows a **peak hold** indicator that falls slowly after the peak.
5. Bar colors match the loaded skin's palette or a default green-on-black.
6. When playback is stopped, the analyzer shows a flat line (all bars at zero).
7. CPU usage for the analyzer does not exceed 3% on a mid-range CPU.

---

## Technical Notes

### Rust: capture and FFT
- Capture finite PCM after EQ and before output volume into a fixed mailbox. Audio capture uses `try_lock` and does not wait for FFT.
- Compute Hann-windowed `rustfft` on the audio owner when polled; reuse scratch storage. The bridge returns 20 normalized values.
- 1024 samples at 44.1/48 kHz. Lower rates use a power-of-two capture window within 24 ms, zero-padded to 1024 FFT points; 8/16 kHz capture takes 16 ms.
- Interpolate logarithmic band centers and retain contained-bin peaks. Narrow bass bands share measured support where FFT resolution is insufficient. Bands above source Nyquist remain zero.
- Analyze up to eight channels separately to avoid opposite-phase stereo cancellation; reject consumed/stale frames and reset after seek/source changes.

### Flutter: Rendering
- `CustomPainter` in a 75×16 logical-pixel `RepaintBoundary` at (24,43).
- Display `Ticker` drives animation; native polling is bounded to about 30 Hz with one request in flight. No per-frame queue/window broadcast.
- Peak hold is 180 ms, then time-based decay of 0.7 normalized units/second.
- Pause/stop clears bars and peaks. Clicking toggles polling; minimize suspends it and shade removes the hidden widget. Late replies cannot revive stopped bars.

### Skin Colors
- Read `viscolor.txt` from the `.wsz` archive (if present) for custom bar/peak colors.
- Fallback: green bars (`#00FF00`), peak in white (`#FFFFFF`), background black.

---

## Tasks

- [x] 7.1: Rust: `rustfft` + Hann FFT on audio owner; bounded callback capture
- [x] 7.2: Rust: 20-band log-spaced mapping from FFT bins
- [x] 7.3: Rust: `visualizer_get_bands()` bridge function
- [x] 7.4: Rust: `viscolor.txt` parser in `skin_engine`
- [x] 7.5: Flutter: `SpectrumAnalyzer` `CustomPainter`
- [x] 7.6: Flutter: display `Ticker` + bounded ~30 Hz polling
- [x] 7.7: Flutter: peak-hold decay logic
- [x] 7.8: Performance test: CPU delta measurement

---

## Definition of Done
The spectrum analyzer renders 20 animated bars in the main window in real time; peak hold works; CPU impact is within limits; colors respect the loaded skin.

## Validation and handoff

See [Spectrum analyzer](../spectrum-analyzer.md) for historical Release latency/CPU,
checks, limitations and manual smoke. Performance percentages use whole-machine
CPU; one-core equivalents are reported separately. Timeline validation does not
measure physical speaker/display latency. PR #5 was this story's historical
handoff; current candidate qualification is in [release readiness](../release-readiness.md).
