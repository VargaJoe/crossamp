// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Bounded PCM capture. The audio callback only fills fixed buffers and tries a
//! mailbox copy; windowing and FFT run on the audio owner during bridge polling.
use rodio::Source;
use rustfft::{num_complex::Complex, Fft, FftPlanner};
use std::sync::{
    atomic::{AtomicU64, Ordering},
    Arc, Mutex,
};
use std::time::{Duration, Instant};

const SIZE: usize = 1024;
pub(crate) const BANDS: usize = 20;
// Include all channels of common mono/stereo/surround sources, independently:
// summing PCM before the FFT would erase opposite-phase stereo signals.
const CHANNELS: usize = 8;

// Keep capture below 24 ms at low sample rates, leaving time for bridge
// polling and painting. Normal 44.1/48 kHz sources retain all 1024 samples.
fn capture_size(rate: u32) -> usize {
    let budget = (u64::from(rate) * 24 / 1000).clamp(1, SIZE as u64) as usize;
    1 << (usize::BITS - 1 - budget.leading_zeros())
}

struct Frame {
    pcm: [[f32; SIZE]; CHANNELS],
    channels: usize,
    rate: u32,
    generation: u64,
    captured: Option<Instant>,
}
impl Default for Frame {
    fn default() -> Self {
        Self {
            pcm: [[0.; SIZE]; CHANNELS],
            channels: 0,
            rate: 0,
            generation: 0,
            captured: None,
        }
    }
}
#[derive(Default)]
pub(crate) struct Capture {
    generation: AtomicU64,
    frame: Mutex<Frame>,
}
impl Capture {
    pub(crate) fn reset(&self) {
        self.generation.fetch_add(1, Ordering::AcqRel);
    }
}

pub(crate) struct Analyzer {
    pub(crate) capture: Arc<Capture>,
    fft: Arc<dyn Fft<f32>>,
    scratch: Vec<Complex<f32>>,
    buffer: [Complex<f32>; SIZE],
    window: [f32; SIZE],
    window_size: usize,
}
impl Default for Analyzer {
    fn default() -> Self {
        let fft = FftPlanner::<f32>::new().plan_fft_forward(SIZE);
        Self {
            capture: Arc::default(),
            scratch: vec![Complex::default(); fft.get_inplace_scratch_len()],
            fft,
            buffer: [Complex::default(); SIZE],
            window_size: SIZE,
            window: std::array::from_fn(|i| {
                0.5 - 0.5 * (std::f32::consts::TAU * i as f32 / SIZE as f32).cos()
            }),
        }
    }
}
impl Analyzer {
    pub(crate) fn bands(&mut self) -> Vec<f32> {
        let mut result = vec![0.; BANDS];
        // Release the mailbox before doing any FFT; the producer never waits.
        let frame = {
            let Ok(mut slot) = self.capture.frame.lock() else {
                return result;
            };
            let Some(captured) = slot.captured.take() else {
                return result;
            };
            if captured.elapsed() > Duration::from_millis(100)
                || slot.generation != self.capture.generation.load(Ordering::Acquire)
            {
                return result;
            }
            Frame {
                pcm: slot.pcm,
                channels: slot.channels,
                rate: slot.rate,
                generation: slot.generation,
                captured: Some(captured),
            }
        };
        let upper = 20_000_f32.min(frame.rate as f32 / 2.);
        if upper <= 20. {
            return result;
        }
        let samples = capture_size(frame.rate);
        if self.window_size != samples {
            self.window_size = samples;
            for i in 0..samples {
                self.window[i] =
                    0.5 - 0.5 * (std::f32::consts::TAU * i as f32 / samples as f32).cos();
            }
        }
        for channel in 0..frame.channels {
            // The gapless output normalizes mono to stereo. Exact duplicate
            // windows cannot change our per-band maximum, so avoid a second
            // FFT for duplicated mono. Different/antiphase channels retain
            // independent analysis instead of being summed or discarded.
            if (0..channel)
                .any(|previous| frame.pcm[previous][..samples] == frame.pcm[channel][..samples])
            {
                continue;
            }
            for i in 0..samples {
                self.buffer[i] = Complex::new(frame.pcm[channel][i] * self.window[i], 0.);
            }
            // Zero padding keeps the FFT grid fixed; it adds no resolution.
            self.buffer[samples..].fill(Complex::default());
            self.fft
                .process_with_scratch(&mut self.buffer, &mut self.scratch);
            // Sample every display band's center as well as its contained
            // bins. Narrow bass bands can fall entirely between FFT bins;
            // interpolation avoids permanently empty bars without claiming
            // frequency resolution beyond the captured window. Below the
            // first non-DC bin, use that bin rather than displaying DC energy.
            for (band, value) in result.iter_mut().enumerate() {
                let frequency = 20. * 1000_f32.powf((band as f32 + 0.5) / BANDS as f32);
                if frequency > upper {
                    continue;
                }
                let position =
                    (frequency * SIZE as f32 / frame.rate as f32).clamp(1., (SIZE / 2) as f32);
                let left = position.floor() as usize;
                let right = (left + 1).min(SIZE / 2);
                let fraction = position - left as f32;
                let amplitude = (self.buffer[left].norm() * (1. - fraction)
                    + self.buffer[right].norm() * fraction)
                    * (4. / samples as f32);
                *value = value.max(display_level(amplitude));
            }
            for bin in 1..=SIZE / 2 {
                let frequency = bin as f32 * frame.rate as f32 / SIZE as f32;
                if !(20. ..=upper).contains(&frequency) {
                    continue;
                }
                // Fixed audible-range log bands; those above Nyquist stay zero.
                let band = ((frequency / 20.).ln() / 1000_f32.ln() * BANDS as f32) as usize;
                let band = band.min(BANDS - 1);
                let amplitude = self.buffer[bin].norm() * (4. / samples as f32);
                result[band] = result[band].max(display_level(amplitude));
            }
        }
        result
    }
}

// -60 dBFS is the display floor, full-scale sine is 1.
fn display_level(amplitude: f32) -> f32 {
    ((20. * amplitude.max(1e-9).log10() + 60.) / 60.).clamp(0., 1.)
}

pub(crate) struct Analyzed<S> {
    source: S,
    capture: Arc<Capture>,
    pcm: [[f32; SIZE]; CHANNELS],
    channel: usize,
    frames: usize,
    frame_size: usize,
    channels: usize,
    rate: u32,
    generation: u64,
    community_epoch: u64,
    synthetic_samples: Option<Arc<AtomicU64>>,
    last_synthetic_samples: u64,
    #[cfg(test)]
    community_publications: u64,
}
impl<S: Source<Item = f32>> Analyzed<S> {
    pub(crate) fn new(source: S, capture: Arc<Capture>) -> Self {
        Self {
            channels: source.channels().get() as usize,
            frame_size: capture_size(source.sample_rate().get()),
            rate: source.sample_rate().get(),
            generation: capture.generation.load(Ordering::Acquire),
            community_epoch: crate::community_pcm::new_source(),
            synthetic_samples: None,
            last_synthetic_samples: 0,
            #[cfg(test)]
            community_publications: 0,
            source,
            capture,
            pcm: [[0.; SIZE]; CHANNELS],
            channel: 0,
            frames: 0,
        }
    }

    pub(crate) fn with_synthetic_samples(mut self, counter: Arc<AtomicU64>) -> Self {
        self.last_synthetic_samples = counter.load(Ordering::Relaxed);
        self.synthetic_samples = Some(counter);
        self
    }

    #[cfg(test)]
    pub(crate) fn community_publications(&self) -> u64 {
        self.community_publications
    }
}
impl<S: Source<Item = f32>> Iterator for Analyzed<S> {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        let sample = self.source.next()?;
        let generation = self.capture.generation.load(Ordering::Acquire);
        let channels = self.source.channels().get() as usize;
        let rate = self.source.sample_rate().get();
        if channels != self.channels || rate != self.rate || generation != self.generation {
            self.frames = 0;
            for channel in &mut self.pcm {
                channel[0] = 0.;
            }
            // Generation changes can arrive between interleaved channel samples;
            // preserve channel alignment unless the source format changed.
            if channels != self.channels || rate != self.rate {
                self.channel = 0;
            }
            self.channels = channels;
            self.rate = rate;
            self.frame_size = capture_size(rate);
            self.generation = generation;
        }
        if self.channel < CHANNELS {
            self.pcm[self.channel][self.frames] = if sample.is_finite() { sample } else { 0. };
        }
        self.channel += 1;
        if self.channel == self.channels {
            self.channel = 0;
            self.frames += 1;
            if self.frames == self.frame_size {
                let synthetic_samples = self
                    .synthetic_samples
                    .as_ref()
                    .map_or(0, |counter| counter.load(Ordering::Relaxed));
                // Equalized consumes exactly one Stream sample per next().
                // Skip any capture containing inserted pause/underrun silence,
                // while allowing genuine decoded silence. No IPC or blocking
                // work is added to the callback, and FFT capture is unchanged.
                if synthetic_samples == self.last_synthetic_samples {
                    #[cfg(test)]
                    {
                        self.community_publications += 1;
                    }
                    crate::community_pcm::publish(
                        &self.pcm,
                        self.frames,
                        self.channels,
                        self.rate,
                        self.community_epoch,
                    );
                }
                self.last_synthetic_samples = synthetic_samples;
                if let Ok(mut slot) = self.capture.frame.try_lock() {
                    slot.pcm = self.pcm;
                    slot.channels = self.channels.min(CHANNELS);
                    slot.rate = self.rate;
                    slot.generation = self.generation;
                    slot.captured = Some(Instant::now());
                }
                self.frames = 0;
            }
        }
        Some(sample)
    }
    fn size_hint(&self) -> (usize, Option<usize>) {
        self.source.size_hint()
    }
}
impl<S: Source<Item = f32>> Source for Analyzed<S> {
    fn current_span_len(&self) -> Option<usize> {
        self.source.current_span_len()
    }
    fn channels(&self) -> rodio::ChannelCount {
        self.source.channels()
    }
    fn sample_rate(&self) -> rodio::SampleRate {
        self.source.sample_rate()
    }
    fn total_duration(&self) -> Option<Duration> {
        self.source.total_duration()
    }
    fn try_seek(&mut self, position: Duration) -> Result<(), rodio::source::SeekError> {
        self.source.try_seek(position)?;
        self.capture.reset();
        self.generation = self.capture.generation.load(Ordering::Acquire);
        self.frames = 0;
        self.channel = 0;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rodio::buffer::SamplesBuffer;
    fn tone(frequency: f32, stereo: bool) -> (Analyzer, Analyzed<SamplesBuffer>) {
        let analyzer = Analyzer::default();
        let samples: Vec<_> = (0..SIZE * 3)
            .flat_map(|i| {
                let v = (std::f32::consts::TAU * frequency * i as f32 / 48000.).sin() * 0.5;
                if stereo {
                    vec![v, -v]
                } else {
                    vec![v]
                }
            })
            .collect();
        let source = SamplesBuffer::new(
            (if stereo { 2 } else { 1 }).try_into().unwrap(),
            48000.try_into().unwrap(),
            samples,
        );
        let tap = Analyzed::new(source, analyzer.capture.clone());
        (analyzer, tap)
    }
    #[test]
    fn silence_and_consumed_frames_are_zero() {
        let (mut analyzer, mut tap) = tone(0., false);
        tap.by_ref().take(SIZE).for_each(drop);
        assert_eq!(analyzer.bands(), vec![0.; BANDS]);
        assert_eq!(analyzer.bands(), vec![0.; BANDS]);
    }
    #[test]
    fn real_low_and_high_tones_peak_in_expected_log_bands() {
        for frequency in [187.5_f32, 6000.] {
            let (mut analyzer, mut tap) = tone(frequency, false);
            tap.by_ref().take(SIZE).for_each(drop);
            let bands = analyzer.bands();
            let peak = bands
                .iter()
                .enumerate()
                .max_by(|a, b| a.1.total_cmp(b.1))
                .unwrap()
                .0;
            let expected = ((frequency / 20.).ln() / 1000_f32.ln() * BANDS as f32) as usize;
            assert_eq!(peak, expected);
            assert!(bands[peak] > 0.85);
            assert!(bands
                .iter()
                .all(|v| v.is_finite() && (0. ..=1.).contains(v)));
            assert_eq!(analyzer.bands(), vec![0.; BANDS]);
        }
    }
    #[test]
    fn low_sample_rates_publish_normalized_spectra_within_32_ms() {
        assert_eq!(capture_size(48000), SIZE);
        // Reuse the analyzer across format changes to also exercise window
        // resizing and clearing FFT padding after a larger preceding frame.
        let mut analyzer = Analyzer::default();
        for rate in [48000_u32, 8000, 16000, 48000] {
            let count = capture_size(rate);
            assert!(count * 1000 <= rate as usize * 32);
            let source = SamplesBuffer::new(
                1.try_into().unwrap(),
                rate.try_into().unwrap(),
                (0..count)
                    .map(|i| (std::f32::consts::TAU * 1500. * i as f32 / rate as f32).sin() * 0.5)
                    .collect::<Vec<_>>(),
            );
            let mut tap = Analyzed::new(source, analyzer.capture.clone());
            tap.by_ref().take(count - 1).for_each(drop);
            assert_eq!(analyzer.bands(), vec![0.; BANDS]);
            assert!(tap.next().is_some());
            let bands = analyzer.bands();
            let (peak, level) = bands
                .iter()
                .enumerate()
                .max_by(|a, b| a.1.total_cmp(b.1))
                .unwrap();
            assert_eq!(peak, 12, "rate {rate}");
            let expected = (20. * 0.5_f32.log10() + 60.) / 60.;
            assert!((level - expected).abs() < 0.001, "rate {rate}: {level}");
            assert_eq!(analyzer.bands(), vec![0.; BANDS]);
        }
    }

    #[test]
    fn bass_bands_between_fft_bins_still_respond_to_audio() {
        // At 48 kHz the first FFT bin is 46.875 Hz. Display bands 0, 1,
        // and 3 contain no bin centers, but must not remain permanently flat.
        let (mut analyzer, mut tap) = tone(46.875, false);
        tap.by_ref().take(SIZE).for_each(drop);
        let bands = analyzer.bands();
        for band in [0, 1, 3] {
            assert!(bands[band] > 0.5, "bass band {band}: {}", bands[band]);
        }
        // Interpolation is display sampling, not invented finer resolution:
        // both sub-bin bands share the first measured non-DC bin.
        assert_eq!(bands[0], bands[1]);
        assert_eq!(analyzer.bands(), vec![0.; BANDS]);
    }

    #[test]
    fn opposite_phase_stereo_does_not_cancel() {
        let (mut mono, mut a) = tone(1500., false);
        let (mut stereo, mut b) = tone(1500., true);
        a.by_ref().take(SIZE).for_each(drop);
        b.by_ref().take(SIZE * 2).for_each(drop);
        assert_eq!(mono.bands(), stereo.bands());
    }

    #[test]
    fn duplicated_mono_matches_mono_across_capture_sizes() {
        for rate in [8000_u32, 48000] {
            let count = capture_size(rate);
            let mono_pcm: Vec<_> = (0..count)
                .map(|i| (std::f32::consts::TAU * 1500. * i as f32 / rate as f32).sin() * 0.5)
                .collect();
            let mut results = Vec::new();
            for channels in [1_u16, 2] {
                let mut analyzer = Analyzer::default();
                let pcm: Vec<_> = mono_pcm
                    .iter()
                    .flat_map(|sample| std::iter::repeat_n(*sample, channels as usize))
                    .collect();
                let source =
                    SamplesBuffer::new(channels.try_into().unwrap(), rate.try_into().unwrap(), pcm);
                let mut tap = Analyzed::new(source, analyzer.capture.clone());
                tap.by_ref().take(count * channels as usize).for_each(drop);
                results.push(analyzer.bands());
            }
            assert_eq!(results[0], results[1], "duplicated mono at {rate} Hz");
            assert!(results[1].iter().any(|level| *level > 0.85));
        }
    }

    #[test]
    fn distinct_stereo_channels_each_contribute_their_own_peaks() {
        let mut expected = vec![0_f32; BANDS];
        for frequency in [187.5, 6000.] {
            let (mut analyzer, mut tap) = tone(frequency, false);
            tap.by_ref().take(SIZE).for_each(drop);
            for (expected, value) in expected.iter_mut().zip(analyzer.bands()) {
                *expected = expected.max(value);
            }
        }
        let mut analyzer = Analyzer::default();
        let samples: Vec<_> = (0..SIZE)
            .flat_map(|i| {
                [187.5, 6000.].map(|frequency| {
                    (std::f32::consts::TAU * frequency * i as f32 / 48000.).sin() * 0.5
                })
            })
            .collect();
        let source = SamplesBuffer::new(2.try_into().unwrap(), 48000.try_into().unwrap(), samples);
        let mut tap = Analyzed::new(source, analyzer.capture.clone());
        tap.by_ref().take(SIZE * 2).for_each(drop);
        assert_eq!(analyzer.bands(), expected);
    }
    #[test]
    fn trimmed_twenty_ms_preroll_produces_first_bands_without_old_source_delay() {
        // Same two-tone signal as tool/visualizer_smoke.dart, after Crossfade
        // removes 480 ms from its 500 ms authored leading silence.
        let mut analyzer = Analyzer::default();
        let pcm: Vec<f32> = (0..4800)
            .flat_map(|frame| {
                let source_time = (23_040 + frame) as f32 / 48_000.;
                let value = if frame < 960 {
                    0.
                } else {
                    ((std::f32::consts::TAU * 187.5 * source_time).sin()
                        + (std::f32::consts::TAU * 6000. * source_time).sin())
                        * 0.22
                };
                [value, value]
            })
            .collect();
        let source = SamplesBuffer::new(2.try_into().unwrap(), 48_000.try_into().unwrap(), pcm);
        let mut tap = Analyzed::new(source, analyzer.capture.clone());
        // Load resets the capture before Play; it must not inherit a full
        // source-time or a previous decoder's partially accumulated FFT window.
        analyzer.capture.reset();
        let mut first_lit_ms = None;
        for elapsed_ms in 1..=100 {
            tap.by_ref().take(96).for_each(drop);
            if elapsed_ms % 10 == 0 && analyzer.bands().iter().any(|level| *level > 0.1) {
                first_lit_ms = Some(elapsed_ms);
                break;
            }
        }
        let first_lit_ms = first_lit_ms.expect("trimmed intro never reached capture");
        assert!(
            first_lit_ms <= 50,
            "first native bands delayed {first_lit_ms} ms"
        );
        eprintln!(
            "Trimmed source starts at480ms; first native bands at{}ms source time",
            480 + first_lit_ms
        );
    }

    #[test]
    fn reset_seek_and_expiry_discard_old_audio() {
        let (mut analyzer, mut tap) = tone(1500., false);
        tap.by_ref().take(SIZE).for_each(drop);
        analyzer.capture.reset();
        assert_eq!(analyzer.bands(), vec![0.; BANDS]);
        tap.by_ref().take(SIZE).for_each(drop);
        tap.try_seek(Duration::ZERO).unwrap();
        assert_eq!(analyzer.bands(), vec![0.; BANDS]);
        tap.by_ref().take(SIZE).for_each(drop);
        analyzer.capture.frame.lock().unwrap().captured =
            Some(Instant::now() - Duration::from_secs(1));
        assert_eq!(analyzer.bands(), vec![0.; BANDS]);
    }

    #[test]
    #[ignore = "manual Release benchmark of incremental PCM capture cost"]
    fn capture_cpu_overhead_benchmark() {
        assert!(!cfg!(debug_assertions), "run this benchmark with --release");
        const RATE: u32 = 48000;
        const SECONDS: usize = 30;
        const ROUNDS: usize = 24;
        let samples: Vec<f32> = (0..RATE as usize * SECONDS)
            .flat_map(|i| {
                let sample = (std::f32::consts::TAU * 1500. * i as f32 / RATE as f32).sin();
                [sample, -sample]
            })
            .collect();
        let mut baseline = Duration::ZERO;
        let mut captured = Duration::ZERO;
        for round in 0..=ROUNDS {
            // Source construction, data allocation/copying, and tap allocation
            // are outside both timed regions. Round zero warms both paths.
            let mut source = SamplesBuffer::new(
                2.try_into().unwrap(),
                RATE.try_into().unwrap(),
                samples.clone(),
            );
            let mut tap = Analyzed::new(
                SamplesBuffer::new(
                    2.try_into().unwrap(),
                    RATE.try_into().unwrap(),
                    samples.clone(),
                ),
                Arc::default(),
            );
            let mut measure_baseline = || {
                let start = Instant::now();
                for sample in std::hint::black_box(&mut source) {
                    std::hint::black_box(sample);
                }
                start.elapsed()
            };
            let mut measure_capture = || {
                let start = Instant::now();
                for sample in std::hint::black_box(&mut tap) {
                    std::hint::black_box(sample);
                }
                start.elapsed()
            };
            // Alternate order to reduce systematic warm-cache/frequency bias.
            let (plain, analyzed) = if round % 2 == 0 {
                (measure_baseline(), measure_capture())
            } else {
                let analyzed = measure_capture();
                (measure_baseline(), analyzed)
            };
            if round > 0 {
                baseline += plain;
                captured += analyzed;
            }
        }
        let audio_seconds = (SECONDS * ROUNDS) as f64;
        let overhead = (captured.as_secs_f64() - baseline.as_secs_f64()).max(0.);
        println!(
            "PCM capture, stereo {RATE} Hz, {audio_seconds:.0} seconds simulated: \
             baseline={:.3} ms, analyzed={:.3} ms, incremental={:.3} ms; \
             realtime single-core overhead={:.4}% (elapsed-time estimate; includes scheduling)",
            baseline.as_secs_f64() * 1000.,
            captured.as_secs_f64() * 1000.,
            overhead * 1000.,
            overhead / audio_seconds * 100.,
        );
    }
}
