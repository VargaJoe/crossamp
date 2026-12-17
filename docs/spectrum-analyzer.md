# Spectrum analyzer — Story07

This handoff preserves the Windows Story07 behavior and September 2026 validation.
Later Android evidence is recorded separately in [phone proof](android-phone-proof.md);
the [release ledger](release-validation.md) qualifies the current candidate.

## Implemented behavior

The main window displays 20 real PCM spectrum bars in its 75×16 logical-pixel area. The signal is measured after EQ and before output volume, so muting does not stop visualization. Peaks hold briefly, then fall with elapsed time. Classic `viscolor.txt` provides the background, gradient and peak colors; missing/invalid entries retain defaults. Without a skin, bars are green, peaks white and background black.

Click the spectrum to turn polling off/on. Pause/stop clears it. Minimize suspends polling; shade removes the hidden widget. Restoring resumes analysis. The toggle is temporary UI state, not a saved preference.

## Audio and rendering boundaries

A fixed PCM mailbox and `try_lock` drop a frame instead of blocking audio. Hann FFT runs on the audio owner. Flutter uses a display ticker and polls at most about 30 times/second with one call pending. Spectrum frames do not broadcast to the EQ/playlist windows.

The 1024-point FFT captures 1024 samples at 44.1/48 kHz. Lower rates use a power-of-two window within 24 ms and zero-pad the FFT; 8/16 kHz takes 16 ms. Interpolation avoids permanently empty low bars without inventing finer bass resolution. Bands above source Nyquist remain zero. Up to eight channels are analyzed separately; opposite-phase stereo does not cancel. This is a music visualizer, not a calibrated spectrum instrument.

Story06's [gapless source](gapless-playback.md) normalizes playback to 48 kHz stereo before EQ and capture. The analyzer therefore observes that continuous output format, including any resampling artifacts; its low-rate bounds apply to the rate it actually receives. Automatic track boundaries retain capture and filter history. Exact duplicate captured channels share one FFT result; distinct and opposite-phase channels remain independently analyzed. The Story06 rerun measured 67 ms and 1.0113% whole-machine CPU delta; see the gapless handoff for the baseline comparison and the unresolved original <1% CPU target.

## Historical validation evidence — September 2026

- Flutter analysis clean; 27 Flutter tests passed.
- Rust workspace: 40 tests passed. Device/fixture tests and the manual capture benchmark are opt-in.
- Windows Release smoke, 2026-09-15: actual canvas size, mounted painter driven by real audio, pause/resume/stop, toggle, panel open/hide/reopen, six local WSZ palettes and six inspected screenshots passed.
- First visible response was **70 ms** from the native audio timeline's tone onset; this is not a physical speaker/display latency measurement.
- Alternating five-second on/off intervals, excluding warmup, measured **0.9242% whole-machine CPU** (11.0902% of one core) on an Intel Core i7-8700K with 12 logical processors. Baseline includes the always-on PCM tap.
- Separate optimized capture benchmark, 2026-09-19: 720 seconds simulated stereo 48 kHz, baseline 95.192 ms, analyzed 340.816 ms, incremental 245.624 ms: **0.0341% of one core**, an elapsed-time estimate including scheduling. Divided across 12 logical processors this is approximately 0.0028%; the combined estimate remains under 1% whole-machine CPU. These measurements are host-specific, not a guarantee for every device.
- Release shutdown took **35 ms**; the normal Release application was restored successfully after the test.

Machine-readable results and screenshots stay in `build/recovery-validation/`: `visualizer-release.json`, its `.cpu.json` and `.skin-*.png` siblings, and `capture-benchmark.log`. Local skin packages and generated media are not shipped.

## Reproduce

```powershell
.\tests\run-tests.ps1 -SkipPubGet
.\tests\run-visualizer-smoke.ps1
cargo test --release --manifest-path native/Cargo.toml -p rust_lib_cross_amp capture_cpu_overhead_benchmark -- --ignored --nocapture
```

The Release smoke requires a working Windows audio output and the local `sample/*.wsz` fixtures. It plays generated audio muted, uses real Rust/bridge/UI code, and isolates state under `build/`. The normal Release app is rebuilt in `finally`. CPU uses process CPU time divided by wall time and logical processor count. The separate native benchmark accounts for capture cost excluded by UI on/off comparison.

## Manual check

1. Run `build/windows/x64/runner/Release/cross_amp.exe`; open local music and observe moving bars.
2. Pause/stop must clear bars; resume and click off/on. Change EQ while playing and listen for clean playback.
3. Switch skin, try 1×/2×, shade and minimize/restore. Check the spectrum fits and colors follow the skin.
4. Open/close playlist and EQ; confirm prompt application exit.

PR #5 was the historical Story07 handoff. Use the current session's branch/PR
and [release gates](release-readiness.md) for present work; merge and promotion
remain the maintainer's decisions.

## Platform scope

The measurements above qualify Windows on the named host. Linux and macOS remain
unqualified. The later [Android milestone](android-phone-proof.md) adds mobile
panel composition and bounded earlier Motorola evidence; its current v3 candidate
device acceptance remains unrun. Windows latency/CPU figures do not qualify phone
behavior. Remote playback, transitions and projectM visuals have separate handoffs;
WAL skins and AI remain future work.

## Code map

- `native/audio_engine/src/visualizer.rs`: capture, FFT, log sampling, low-rate bounds and tests/benchmark.
- `native/audio_engine/src/player.rs`: transport reset and EQ/tap ordering.
- `native/skin_engine/src/parser.rs`: bounded `viscolor.txt` parsing and fallbacks.
- `lib/ui/skin/spectrum_analyzer.dart`: ticker, async guard, peak hold and painter.
- `tool/visualizer_smoke.dart`, `tests/run-visualizer-smoke.ps1`: Release checks and CPU measurement.
