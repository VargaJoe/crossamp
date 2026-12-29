// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! Streaming practice audio for the decode worker. All positions are 48 kHz
//! stereo frames. Dropping the iterator drops the source and both DSP stages.

use std::f64::consts::PI;

const HOP: usize = 1_200; // 25 ms, with 50% overlap
const SEARCH: usize = 1_200; // half a cycle at 20 Hz
const TAPS: usize = 64;
const PHASES: usize = 512;

/// WSOLA changes duration by pitch / tempo, then a band-limited resampler
/// advances by pitch frames per output frame. Both stages use absolute clocks.
pub(crate) fn transform<'a>(
    mut input: impl Iterator<Item = f32> + 'a,
    tempo_percent: u32,
    semitones: i32,
) -> impl Iterator<Item = f32> + 'a {
    let mut dsp = (tempo_percent != 100 || semitones != 0)
        .then(|| Practice::<2>::new(tempo_percent, semitones));
    let mut right = None;
    std::iter::from_fn(move || {
        let Some(dsp) = &mut dsp else {
            return input.next();
        };
        if let Some(sample) = right.take() {
            return Some(sample);
        }
        let [l, r] = dsp.next_frame(&mut input)?;
        right = Some(r);
        Some(l)
    })
}

/// Choose grains on the backing, then apply each splice and filter to both
/// stereo stems together. The guide level cannot influence source timing.
pub(crate) fn transform_guided<'a>(
    mut backing: impl Iterator<Item = f32> + 'a,
    mut guide: impl Iterator<Item = f32> + 'a,
    tempo_percent: u32,
    semitones: i32,
) -> impl Iterator<Item = [f32; 2]> + 'a {
    let frames = std::iter::from_fn(move || {
        Some([
            backing.next()?,
            backing.next()?,
            guide.next()?,
            guide.next()?,
        ])
    });
    let mut input = frames.flatten();
    let mut dsp = (tempo_percent != 100 || semitones != 0)
        .then(|| Practice::<4>::new(tempo_percent, semitones));
    std::iter::from_fn(move || {
        let [l, r, gl, gr] = if let Some(dsp) = &mut dsp {
            dsp.next_frame(&mut input)?
        } else {
            [input.next()?, input.next()?, input.next()?, input.next()?]
        };
        Some([[l, gl], [r, gr]])
    })
    .flatten()
}

struct Practice<const N: usize> {
    tempo: usize,
    pitch: f64,
    kernels: Vec<[f32; TAPS]>,
    source: Vec<[f32; N]>,
    source_base: usize,
    hop: usize,
    tail: Vec<[f32; N]>,
    stretched: Vec<[f32; N]>,
    stretched_base: usize,
    output: usize,
    output_end: Option<usize>,
}

impl<const N: usize> Practice<N> {
    fn new(tempo: u32, semitones: i32) -> Self {
        let pitch = 2.0_f64.powf(semitones.clamp(-6, 6) as f64 / 12.0);
        Self {
            tempo: tempo.clamp(75, 125) as usize,
            pitch,
            kernels: if semitones == 0 {
                Vec::new()
            } else {
                sinc_bank(pitch)
            },
            source: Vec::with_capacity(2 * SEARCH + 2 * HOP + 1),
            source_base: 0,
            hop: HOP,
            tail: Vec::with_capacity(HOP),
            stretched: Vec::with_capacity(TAPS + 2 * HOP),
            stretched_base: 0,
            output: 0,
            output_end: None,
        }
    }

    fn next_frame(&mut self, input: &mut impl Iterator<Item = f32>) -> Option<[f32; N]> {
        let position = self.output as f64 * self.pitch;
        let center = position as usize;
        // Center the filter on the requested frame. Lookahead is read from the
        // worker, never emitted as leading silence or carried into a new loop.
        while center + TAPS / 2 >= self.stretched_base + self.stretched.len() {
            if !self.synthesize(input) {
                break;
            }
        }
        if self.output_end.is_some_and(|end| self.output >= end) {
            return None;
        }
        self.output += 1;
        let offset = center - self.stretched_base;
        if self.kernels.is_empty() {
            return Some(self.stretched[offset]);
        }
        let phase = (position.fract() * PHASES as f64).round() as usize;
        let mut frame = [0.0; N];
        for (tap, weight) in self.kernels[phase].iter().enumerate() {
            // Extend only the endpoint samples, never read beyond the cap.
            let index = (offset + 1 + tap)
                .saturating_sub(TAPS / 2)
                .min(self.stretched.len() - 1);
            let sample = self.stretched[index];
            for channel in 0..N {
                frame[channel] += sample[channel] * weight;
            }
        }
        Some(frame)
    }

    fn synthesize(&mut self, input: &mut impl Iterator<Item = f32>) -> bool {
        let start = self.stretched_base + self.stretched.len();
        let rate = self.tempo as f64 / (100.0 * self.pitch);
        // Align grain centers to the original timeline. Searching around a
        // previous match instead would accumulate drift on periodic material.
        let center = ((start + self.hop) as f64 * rate).round() as usize;
        let predicted = center.saturating_sub(self.hop);
        let low = predicted.saturating_sub(SEARCH);
        let discard = (low - self.source_base).min(self.source.len());
        self.source.drain(..discard);
        self.source_base += discard;
        let required = predicted + SEARCH + 2 * self.hop + 1;
        let mut read_frame = || {
            let mut frame = [0.0; N];
            for channel in &mut frame {
                *channel = input.next()?;
            }
            Some(frame)
        };
        while self.output_end.is_none() && self.source_base + self.source.len() < required {
            if let Some(frame) = read_frame() {
                self.source.push(frame);
            } else {
                let frames = self.source_base + self.source.len();
                self.output_end = Some((frames * 100 + self.tempo / 2) / self.tempo);
            }
        }
        let remaining = self.output_end.map_or(usize::MAX, |end| {
            ((end as f64 * self.pitch).ceil() as usize).saturating_sub(start)
        });
        if remaining == 0 {
            return false;
        }
        if start == 0 && self.output_end.is_some() {
            // Even short selections need room for both endpoint grains.
            self.hop = self.hop.min((remaining.min(self.source.len()) / 4).max(1));
        }
        let hop = self.hop;
        let last = remaining <= 2 * hop;
        let chosen = if start == 0 {
            0
        } else if last {
            self.source.len().saturating_sub(remaining)
        } else {
            let ideal = predicted - self.source_base;
            let high = (ideal + SEARCH).min(self.source.len().saturating_sub(2 * hop));
            select_grain(
                &self.source,
                &self.tail,
                ideal.min(high),
                high,
                rate,
                start,
                self.source_base,
            )
        };
        let discard = self.stretched.len().saturating_sub(TAPS);
        self.stretched.drain(..discard);
        self.stretched_base += discard;
        let count = if last { remaining } else { hop };
        let overlap = self.tail.len().min(count);
        for j in 0..count {
            let mut frame = self.source[(chosen + j).min(self.source.len() - 1)];
            if j < overlap {
                let fade = (0.5 - 0.5 * (PI * (j + 1) as f64 / overlap as f64).cos()) as f32;
                let old = self.tail[j];
                for channel in 0..N {
                    frame[channel] = old[channel] + fade * (frame[channel] - old[channel]);
                }
            }
            self.stretched.push(frame);
        }
        if !last {
            self.tail.clear();
            self.tail
                .extend_from_slice(&self.source[chosen + hop..chosen + 2 * hop]);
        }
        true
    }
}

/// Choose a single offset for both channels. A stereo dot product keeps
/// anti-phase material audible to the search, unlike a mono downmix.
fn select_grain<const N: usize>(
    source: &[[f32; N]],
    tail: &[[f32; N]],
    ideal: usize,
    high: usize,
    rate: f64,
    start: usize,
    base: usize,
) -> usize {
    let hop = tail.len();
    // Isolated attacks have almost no useful correlation. Lock the strongest
    // one to its clock position in both adjacent grains to avoid a double hit.
    let center = ideal + hop;
    let radius = (hop as f64 * rate.max(1.0)).ceil() as usize;
    let low = center.saturating_sub(radius);
    let end = (center + radius).min(source.len());
    let mut peak = 0;
    let mut power = 0.0;
    let mut sum = 0.0;
    for (i, sample) in source[low..end].iter().enumerate() {
        let (l, r) = (sample[0], sample[1]);
        let energy = l * l + r * r;
        sum += energy;
        if energy > power {
            power = energy;
            peak = low + i;
        }
    }
    if power * (end - low) as f32 > 32.0 * sum {
        let offset = (base + peak) as f64 / rate - start as f64;
        return ((peak as f64 - offset).round() as usize).min(high);
    }
    let score = |candidate: usize| {
        let mut dot = 0.0;
        let mut energy = 0.0;
        for (old, new) in tail.iter().zip(&source[candidate..]).step_by(13) {
            let (a, b, x, y) = (old[0], old[1], new[0], new[1]);
            dot += a * x + b * y;
            energy += a * a + b * b + x * x + y * y;
        }
        let distance = candidate.abs_diff(ideal) as f32 / SEARCH as f32;
        2.0 * dot / energy.max(1e-14) - 0.03 * distance * distance
    };
    let mut best = ideal;
    let mut best_score = score(best);
    for stride in [8, 1] {
        let (from, to) = if stride == 8 {
            (0, high)
        } else {
            (best.saturating_sub(7), (best + 7).min(high))
        };
        for candidate in (from..=to).step_by(stride) {
            let value = score(candidate);
            if value > best_score {
                best_score = value;
                best = candidate;
            }
        }
    }
    best
}

/// Polyphase Blackman-windowed sinc. Roll off before the lower Nyquist
/// frequency and normalize each phase for unity DC gain.
fn sinc_bank(pitch: f64) -> Vec<[f32; TAPS]> {
    let cutoff = 0.92 / pitch.max(1.0);
    (0..=PHASES)
        .map(|phase| {
            let mut kernel = [0.0; TAPS];
            let mut sum = 0.0;
            for (i, tap) in kernel.iter_mut().enumerate() {
                let x = (i + 1) as f64 - TAPS as f64 / 2.0 - phase as f64 / PHASES as f64;
                let angle = 2.0 * PI * x / TAPS as f64;
                let window = 0.42 + 0.5 * angle.cos() + 0.08 * (2.0 * angle).cos();
                *tap = if x == 0.0 {
                    cutoff
                } else {
                    window * (PI * x * cutoff).sin() / (PI * x)
                } as f32;
                sum += *tap;
            }
            for tap in &mut kernel {
                *tap /= sum;
            }
            kernel
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    fn tone(hz: f64, frames: usize) -> impl Iterator<Item = f32> {
        (0..frames).flat_map(move |i| {
            let s = (2.0 * PI * hz * i as f64 / 48_000.0).sin() as f32 * 0.6;
            [s, -0.5 * s]
        })
    }

    #[test]
    fn neutral_is_sample_exact_and_lazy() {
        let input = [-0.0, 0.25, -0.21, 0.6, 0.0, 1.0];
        let reads = Cell::new(0);
        let mut output = transform(
            input.into_iter().inspect(|_| reads.set(reads.get() + 1)),
            100,
            0,
        );
        for (i, sample) in input.into_iter().enumerate() {
            assert_eq!(output.next().unwrap().to_bits(), sample.to_bits());
            assert_eq!(reads.get(), i + 1);
        }
        assert_eq!(output.next(), None);
    }

    #[test]
    fn silence_and_partial_grains_have_exact_duration() {
        for tempo in [75, 96, 100, 125] {
            for key in [-6, 0, 6] {
                for n in [0, 1, 2, 3, 10, 479, 1_199, 2_400, 3_601, 4_521, 14_381] {
                    let mut output = transform(std::iter::repeat_n(0.0, n * 2), tempo, key);
                    let count = output.by_ref().inspect(|s| assert_eq!(*s, 0.0)).count();
                    let expected = (n as f64 * 100.0 / tempo as f64).round() as usize;
                    assert_eq!(count, expected * 2, "frames={n}, tempo={tempo}, key={key}");
                    assert!(output.next().is_none());
                }
            }
        }
    }

    #[test]
    fn dc_gain_is_unity() {
        for (tempo, key) in [(75, 6), (125, -6), (80, 0)] {
            let input = std::iter::repeat_n([0.3, -0.75], 27_913).flatten();
            let output: Vec<_> = transform(input, tempo, key).collect();
            for pair in output.chunks_exact(2) {
                assert!((pair[0] - 0.3).abs() < 1e-5 && (pair[1] + 0.75).abs() < 1e-5);
            }
        }
    }

    #[test]
    fn first_and_last_frames_belong_to_the_selection() {
        for (tempo, key) in [(75, 6), (125, -6), (75, 0), (125, 0)] {
            let input = (0..13_577).flat_map(|i| match i {
                0..240 => [0.5, 0.0],
                13_337.. => [0.0, -0.5],
                _ => [0.0; 2],
            });
            let output: Vec<_> = transform(input, tempo, key).collect();
            assert!((output[0] - 0.5).abs() < 1e-5);
            assert_eq!(output[1], 0.0);
            assert_eq!(output[output.len() - 2], 0.0);
            assert!((output[output.len() - 1] + 0.5).abs() < 1e-5);
        }
    }

    #[test]
    fn bass_and_voice_keep_requested_pitch_and_stereo_relationship() {
        for (tempo, key) in [(75, 6), (125, -6), (75, 0), (125, 0), (100, -3), (100, 4)] {
            for hz in [41.2, 440.0, 2_000.0] {
                let samples: Vec<_> = transform(tone(hz, 48_000), tempo, key).collect();
                let frames = samples.len() / 2;
                let mut crossings = 0;
                let mut power = 0.0;
                let mut prev = 0.0;
                for pair in samples.chunks_exact(2) {
                    assert_eq!(pair[0], -2.0 * pair[1]);
                    assert!(pair[0].abs() < 0.7);
                    crossings += usize::from(prev <= 0.0 && pair[0] > 0.0);
                    prev = pair[0];
                    power += pair[0] * pair[0];
                }
                let measured = crossings as f64 * 48_000.0 / frames as f64;
                let expected = hz * 2.0_f64.powf(key as f64 / 12.0);
                assert!(
                    (measured - expected).abs() < 2.0,
                    "tempo={tempo}, key={key}, expected={expected}, measured={measured}"
                );
                assert!(power / frames as f32 > 0.15);
            }
        }
    }

    #[test]
    fn single_attacks_follow_source_time_without_echoes() {
        for (tempo, key) in [(75, 6), (125, -6), (78, 0), (116, 0)] {
            let input =
                (0..48_000).flat_map(|i| [if i % 12_000 == 6_000 { 1.0 } else { 0.0 }, 0.0]);
            let output: Vec<_> = transform(input, tempo, key).step_by(2).collect();
            let mut found = [false; 4];
            for (i, sample) in output.iter().enumerate() {
                if sample.abs() > 0.15 {
                    let beat = i as f64 * tempo as f64 / 100.0 / 12_000.0;
                    assert!(
                        (beat.fract() - 0.5).abs() < 0.001,
                        "tempo={tempo}, key={key}, beat={beat}"
                    );
                    found[beat as usize] = true;
                }
            }
            assert!(found.into_iter().all(|hit| hit), "tempo={tempo}, key={key}");
        }
    }

    #[test]
    fn pitch_up_filters_frequencies_above_output_nyquist() {
        let samples: Vec<_> = transform(tone(21_000.0, 24_000), 100, 6)
            .step_by(2)
            .collect();
        let power = samples[128..samples.len() - 128]
            .iter()
            .map(|s| s * s)
            .sum::<f32>();
        assert!(power / (samples.len() as f32) < 1e-5);
    }

    #[test]
    fn bounded_lookahead_and_drop_cancel_an_infinite_source() {
        struct Source<'a>(&'a Cell<usize>, &'a Cell<bool>);
        impl Iterator for Source<'_> {
            type Item = f32;
            fn next(&mut self) -> Option<f32> {
                self.0.set(self.0.get() + 1);
                Some(0.25)
            }
        }
        impl Drop for Source<'_> {
            fn drop(&mut self) {
                self.1.set(true);
            }
        }
        let (reads, dropped) = (Cell::new(0), Cell::new(false));
        let mut output = transform(Source(&reads, &dropped), 125, -6);
        assert_eq!(reads.get(), 0);
        for n in 0..10 {
            assert!(output.nth(if n == 0 { 0 } else { 9_599 }).is_some());
            assert!(reads.get() <= 2 * (n * 6_000 + 5_000));
        }
        drop(output);
        assert!(dropped.get());
    }
}
