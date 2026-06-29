# Story 07 – Spectrum Analyzer Visualizer

**Phase:** 2 – Modern Audio & Streaming  
**Status:** Not started  
**Priority:** Medium  
**Depends on:** Story 04

---

## User Story
> As a user, I want to see a real-time spectrum analyzer synced with the audio so that I have a visual representation of the music I'm playing.

---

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

### Rust: FFT Processing
- Apply a **Fast Fourier Transform (FFT)** to PCM audio chunks in the audio thread.
- Use the `rustfft` crate (zero-allocation FFT).
- Window function: Hann window applied before FFT to reduce spectral leakage.
- FFT size: 1024 samples → 512 frequency bins; map to 20 log-spaced display bands.
- Expose current band magnitudes via a shared `Arc<Mutex<[f32; 20]>>` read by the bridge polling call.

**Bridge API:**
```rust
pub fn visualizer_get_bands() -> Vec<f32>; // 20 values, 0.0–1.0 normalized
```

### Flutter: Rendering
- Use `CustomPainter` for the 75×16 canvas.
- Refresh rate: driven by `Ticker` (60 fps) — poll `visualizer_get_bands()` on each frame.
- Bar height mapped from normalized magnitude to the 16 px height.
- Peak hold: maintain a separate `List<double> peakHeights` that decays at 2 px/frame.

### Skin Colors
- Read `viscolor.txt` from the `.wsz` archive (if present) for custom bar/peak colors.
- Fallback: green bars (`#00FF00`), peak in white (`#FFFFFF`), background black.

---

## Tasks
- [ ] Rust: add `rustfft` crate, implement FFT processing in audio thread
- [ ] Rust: implement 20-band log mapping from FFT bins
- [ ] Rust: expose `visualizer_get_bands()` bridge function
- [ ] Rust: parse `viscolor.txt` in `skin_engine`
- [ ] Flutter: implement `SpectrumAnalyzer` `CustomPainter`
- [ ] Flutter: wire `Ticker` for 60 fps refresh
- [ ] Flutter: implement peak-hold decay logic
- [ ] Performance test: measure CPU delta with analyzer running

---

## Definition of Done
The spectrum analyzer renders 20 animated bars in the main window in real time; peak hold works; CPU impact is within limits; colors respect the loaded skin.
