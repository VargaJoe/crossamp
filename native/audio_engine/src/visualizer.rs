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
}
impl Default for Analyzer {
    fn default() -> Self {
        let fft = FftPlanner::<f32>::new().plan_fft_forward(SIZE);
        Self {
            capture: Arc::default(),
            scratch: vec![Complex::default(); fft.get_inplace_scratch_len()],
            fft,
            buffer: [Complex::default(); SIZE],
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
        for channel in 0..frame.channels {
            for i in 0..SIZE {
                self.buffer[i] = Complex::new(frame.pcm[channel][i] * self.window[i], 0.);
            }
            self.fft
                .process_with_scratch(&mut self.buffer, &mut self.scratch);
            for bin in 1..=SIZE / 2 {
                let frequency = bin as f32 * frame.rate as f32 / SIZE as f32;
                if !(20. ..=upper).contains(&frequency) {
                    continue;
                }
                // Fixed audible-range log bands; those above Nyquist stay zero.
                let band = ((frequency / 20.).ln() / 1000_f32.ln() * BANDS as f32) as usize;
                let band = band.min(BANDS - 1);
                let amplitude = self.buffer[bin].norm() * (4. / SIZE as f32);
                // -60 dBFS is the display floor, full-scale sine is 1.
                let level = ((20. * amplitude.max(1e-9).log10() + 60.) / 60.).clamp(0., 1.);
                result[band] = result[band].max(level);
            }
        }
        result
    }
}

pub(crate) struct Analyzed<S> {
    source: S,
    capture: Arc<Capture>,
    pcm: [[f32; SIZE]; CHANNELS],
    channel: usize,
    frames: usize,
    channels: usize,
    rate: u32,
    generation: u64,
}
impl<S: Source<Item = f32>> Analyzed<S> {
    pub(crate) fn new(source: S, capture: Arc<Capture>) -> Self {
        Self {
            channels: source.channels().get() as usize,
            rate: source.sample_rate().get(),
            generation: capture.generation.load(Ordering::Acquire),
            source,
            capture,
            pcm: [[0.; SIZE]; CHANNELS],
            channel: 0,
            frames: 0,
        }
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
            self.generation = generation;
        }
        if self.channel < CHANNELS {
            self.pcm[self.channel][self.frames] = if sample.is_finite() { sample } else { 0. };
        }
        self.channel += 1;
        if self.channel == self.channels {
            self.channel = 0;
            self.frames += 1;
            if self.frames == SIZE {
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
    fn opposite_phase_stereo_does_not_cancel() {
        let (mut mono, mut a) = tone(1500., false);
        let (mut stereo, mut b) = tone(1500., true);
        a.by_ref().take(SIZE).for_each(drop);
        b.by_ref().take(SIZE * 2).for_each(drop);
        assert_eq!(mono.bands(), stereo.bands());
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
}
