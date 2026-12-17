// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Bounded worker-side transition DSP. All positions use 48 kHz stereo PCM frames.
//! No allocation, analysis, or time stretching belongs on the device callback.
//! WSOLA algorithm background: Roelands & Verhelst, Eurospeech 1993,
//! https://www.isca-archive.org/eurospeech_1993/roelands93_eurospeech.html
//! This implementation does not identify musical downbeats, bars, or phrases.

pub const SAMPLE_RATE: usize = 48_000;
pub const CHANNELS: usize = 2;
pub const QUIET_WINDOW_FRAMES: usize = 480;
pub const QUIET_THRESHOLD: f32 = 0.001;
pub const MIN_SILENCE_FRAMES: usize = 7_200;
pub const EDGE_GUARD_FRAMES: usize = 960;
pub const MAX_OVERLAP_FRAMES: usize = SAMPLE_RATE * 10;
const MAX_ANALYSIS_FRAMES: usize = SAMPLE_RATE * 12;

#[cfg(test)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct EdgeBounds {
    pub total_frames: usize,
    pub first_frame: usize,
    pub end_frame: usize,
    pub all_silent: bool,
}

/// Constant-memory edge analysis; call `finish` only after successful decoder EOF.
#[cfg(test)]
#[derive(Default)]
pub struct EdgeDetector {
    samples: usize,
    window_samples: usize,
    window_audible: bool,
    first_audible: Option<usize>,
    last_audible_end: usize,
}

#[cfg(test)]
impl EdgeDetector {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn push(&mut self, samples: &[f32]) {
        for &sample in samples {
            self.samples += 1;
            self.window_samples += 1;
            self.window_audible |= !sample.is_finite() || sample.abs() >= QUIET_THRESHOLD;
            if self.window_samples == QUIET_WINDOW_FRAMES * CHANNELS {
                self.finish_window();
            }
        }
    }

    fn finish_window(&mut self) {
        if self.window_audible {
            let start = (self.samples - self.window_samples) / CHANNELS;
            self.first_audible.get_or_insert(start);
            self.last_audible_end = self.samples.div_ceil(CHANNELS);
        }
        self.window_samples = 0;
        self.window_audible = false;
    }

    pub fn finish(mut self) -> EdgeBounds {
        self.finish_window();
        let total = self.samples / CHANNELS;
        let Some(first) = self.first_audible else {
            return EdgeBounds {
                total_frames: total,
                first_frame: total,
                end_frame: total,
                all_silent: true,
            };
        };
        EdgeBounds {
            total_frames: total,
            first_frame: if first >= MIN_SILENCE_FRAMES {
                first.saturating_sub(EDGE_GUARD_FRAMES)
            } else {
                0
            },
            end_frame: if total.saturating_sub(self.last_audible_end) >= MIN_SILENCE_FRAMES {
                (self.last_audible_end + EDGE_GUARD_FRAMES).min(total)
            } else {
                total
            },
            all_silent: false,
        }
    }
}

pub fn plan_overlap(
    requested_frames: usize,
    outgoing_playable_frames: usize,
    incoming_playable_frames: usize,
) -> usize {
    requested_frames
        .min(MAX_OVERLAP_FRAMES)
        .min(outgoing_playable_frames / 2)
        .min(incoming_playable_frames / 2)
}

/// Auto timing uses source PCM before EQ/volume. A reference must be present
/// in every 100 ms window of a sustained 500 ms interval; an isolated transient
/// cannot turn otherwise steady quiet music into an apparent fade.
#[derive(Default)]
pub struct AutoLevelReference {
    energy: [f64; CHANNELS],
    frames: usize,
    recent: std::collections::VecDeque<f64>,
    reference: f64,
}
impl AutoLevelReference {
    pub fn push(&mut self, pcm: &[f32]) {
        for frame in pcm.chunks_exact(CHANNELS) {
            for (channel, sample) in frame.iter().enumerate() {
                self.energy[channel] += f64::from(*sample).powi(2);
            }
            self.frames += 1;
            if self.frames == AUTO_WINDOW_FRAMES {
                let level = self
                    .energy
                    .iter()
                    .map(|e| (e / self.frames as f64).sqrt())
                    .fold(0_f64, f64::max);
                self.recent.push_back(level);
                if self.recent.len() > AUTO_REFERENCE_WINDOWS {
                    self.recent.pop_front();
                }
                if self.recent.len() == AUTO_REFERENCE_WINDOWS {
                    self.reference = self
                        .reference
                        .max(self.recent.iter().copied().fold(f64::INFINITY, f64::min));
                }
                self.energy = [0.; CHANNELS];
                self.frames = 0;
            }
        }
    }
    pub fn rms(&self) -> f64 {
        self.reference
    }
}

const AUTO_WINDOW_FRAMES: usize = SAMPLE_RATE / 10;
const AUTO_REFERENCE_WINDOWS: usize = 5;
const AUTO_TERMINAL_FRAMES: usize = SAMPLE_RATE / 5; // 200 ms
const AUTO_ABSOLUTE_RMS: f64 = 0.03162277660168379; // -30 dBFS
const AUTO_RELATIVE_RATIO: f64 = 0.12589254117941673; // -18 dB
const AUTO_RELEASE_RATIO: f64 = 1.9952623149688795; // +6 dB hysteresis
pub const AUTO_JOIN_FRAMES: usize = SAMPLE_RATE / 50; // 20 ms

/// Call only for a confirmed EOF tail AFTER source-edge silence trimming.
/// Inspect at most ten seconds; quiet passages followed by a loud return are
/// outside the terminal suffix and cannot trigger an early transition. A fade
/// or near-silent ending must stay below the entry level for >=200 ms, then
/// never exceed the higher release level. Otherwise use a short de-click join.
/// Returned frames remain subject to both tracks' existing half-length caps.
pub fn auto_overlap_frames(tail: &[f32], reference_rms: f64) -> usize {
    if !reference_rms.is_finite() || reference_rms <= 0. {
        return AUTO_JOIN_FRAMES;
    }
    let frames = (tail.len() / CHANNELS).min(MAX_OVERLAP_FRAMES);
    let tail = &tail[tail.len() - frames * CHANNELS..];
    let entry = AUTO_ABSOLUTE_RMS.min(reference_rms * AUTO_RELATIVE_RATIO);
    let release = entry * AUTO_RELEASE_RATIO;
    let mut levels = Vec::with_capacity(frames.div_ceil(AUTO_WINDOW_FRAMES));
    for block in tail.chunks(AUTO_WINDOW_FRAMES * CHANNELS) {
        let count = block.len() / CHANNELS;
        let mut energy = [0_f64; CHANNELS];
        for frame in block.chunks_exact(CHANNELS) {
            for (channel, sample) in frame.iter().enumerate() {
                energy[channel] += f64::from(*sample).powi(2);
            }
        }
        let level = energy
            .iter()
            .map(|e| (e / count as f64).sqrt())
            .fold(0_f64, f64::max);
        levels.push((level, count));
    }
    let suffix = levels
        .iter()
        .rposition(|(level, _)| !level.is_finite() || *level > release)
        .map_or(0, |i| i + 1);
    let mut quiet_frames = 0;
    let mut quiet_start = suffix;
    for (index, (level, count)) in levels.iter().enumerate().skip(suffix) {
        if *level <= entry {
            if quiet_frames == 0 {
                quiet_start = index;
            }
            quiet_frames += count;
            if quiet_frames >= AUTO_TERMINAL_FRAMES {
                return frames
                    .saturating_sub(quiet_start * AUTO_WINDOW_FRAMES)
                    .max(AUTO_JOIN_FRAMES);
            }
        } else {
            quiet_frames = 0;
        }
    }
    AUTO_JOIN_FRAMES
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SourceAnchor {
    pub output_frame: usize,
    pub incoming_frame: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub enum BeatStatus {
    Disabled,
    Matched {
        outgoing_bpm: f64,
        incoming_bpm: f64,
        matched_beats: usize,
    },
    Fallback(&'static str),
}

impl BeatStatus {
    pub fn description(&self) -> &'static str {
        match self {
            Self::Disabled => "Radio mix",
            Self::Matched { .. } => "Beat sync",
            Self::Fallback(reason) => reason,
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum RenderError {
    Cancelled,
    InvalidBuffer,
}

pub struct RenderedTransition {
    pub samples: Vec<f32>,
    pub incoming_frames_consumed: usize,
    pub source_map: Vec<SourceAnchor>,
    pub beat_status: BeatStatus,
}

/// Monotone cubic interpolation of the incoming original-source clock. Matched
/// beat anchors remain exact; harmonic-mean tangents connect neighboring local
/// tempos continuously, and endpoint rate is unity. WSOLA's local phase search
/// moves individual grains by <=25 ms; these anchors describe its macro clock.
pub fn incoming_position(anchors: &[SourceAnchor], output_frame: usize) -> f64 {
    if anchors.is_empty() {
        return output_frame as f64;
    }
    let index = anchors.partition_point(|a| a.output_frame <= output_frame);
    if index == 0 {
        return anchors[0].incoming_frame;
    }
    if index == anchors.len() {
        return anchors[index - 1].incoming_frame;
    }
    let left = anchors[index - 1];
    let right = anchors[index];
    let width = (right.output_frame - left.output_frame) as f64;
    let t = (output_frame - left.output_frame) as f64 / width;
    let slope = |i: usize| {
        (anchors[i + 1].incoming_frame - anchors[i].incoming_frame)
            / (anchors[i + 1].output_frame - anchors[i].output_frame) as f64
    };
    let tangent = |i: usize| {
        if i == 0 || i + 1 == anchors.len() {
            1.0
        } else {
            let a = slope(i - 1);
            let b = slope(i);
            if a <= 0.0 || b <= 0.0 {
                0.0
            } else {
                2.0 * a * b / (a + b)
            }
        }
    };
    let t2 = t * t;
    let t3 = t2 * t;
    (2.0 * t3 - 3.0 * t2 + 1.0) * left.incoming_frame
        + (t3 - 2.0 * t2 + t) * width * tangent(index - 1)
        + (-2.0 * t3 + 3.0 * t2) * right.incoming_frame
        + (t3 - t2) * width * tangent(index)
}

struct Beats {
    frames: Vec<usize>,
    period: f64,
}

/// Conservative 5 ms positive energy-flux onsets. Both channels contribute
/// independently, so opposite stereo polarity cannot erase a kick. Confidence
/// requires sustained, locally regular percussive evidence; no rhythm is invented.
fn detect_beats(
    samples: &[f32],
    cancelled: &impl Fn() -> bool,
) -> Result<Option<Beats>, RenderError> {
    const WINDOW: usize = 240;
    let frames = (samples.len() / CHANNELS).min(MAX_ANALYSIS_FRAMES);
    let mut flux = Vec::with_capacity(frames / WINDOW);
    let mut previous = 0.0_f64;
    for (i, block) in samples[..frames * CHANNELS]
        .chunks_exact(WINDOW * CHANNELS)
        .enumerate()
    {
        if i % 32 == 0 && cancelled() {
            return Err(RenderError::Cancelled);
        }
        let energy = block.iter().map(|x| (*x as f64).powi(2)).sum::<f64>() / block.len() as f64;
        flux.push((energy - previous).max(0.0));
        previous = energy;
    }
    if flux.len() < 200 {
        return Ok(None);
    }
    let peak = flux.iter().copied().fold(0.0_f64, f64::max);
    if peak < 0.00001 {
        return Ok(None);
    }
    let mut sorted = flux.clone();
    sorted.sort_by(f64::total_cmp);
    let noise_floor = (sorted[sorted.len() * 3 / 4] * 4.0).max(0.00001);
    // Track the local attack envelope instead of applying one whole-window
    // maximum to an authored fade. A 500 ms half-life follows gradually fading
    // percussion while the independent noise floor still rejects a tonal bed.
    let decay = 0.5_f64.powf(WINDOW as f64 / (SAMPLE_RATE as f64 * 0.5));
    let mut local_peak = flux[0];
    let mut onsets: Vec<usize> = Vec::new();
    for i in 1..flux.len() - 1 {
        local_peak = (local_peak * decay).max(flux[i]);
        let threshold = (local_peak * 0.14).max(noise_floor);
        if flux[i] < threshold || flux[i] < flux[i - 1] || flux[i] <= flux[i + 1] {
            continue;
        }
        if let Some(&last) = onsets.last() {
            if (i - last) * WINDOW < SAMPLE_RATE / 5 {
                if flux[i] > flux[last] {
                    *onsets.last_mut().unwrap() = i;
                }
                continue;
            }
        }
        onsets.push(i);
    }
    if onsets.len() < 4 {
        return Ok(None);
    }
    let periods: Vec<f64> = onsets
        .windows(2)
        .map(|p| ((p[1] - p[0]) * WINDOW) as f64)
        .collect();
    let period = periods.iter().sum::<f64>() / periods.len() as f64;
    if !(SAMPLE_RATE as f64 / 3.5..=SAMPLE_RATE as f64).contains(&period) {
        return Ok(None);
    }
    if periods.iter().any(|p| (p / period - 1.0).abs() > 0.22)
        || periods.windows(2).any(|p| (p[1] / p[0] - 1.0).abs() > 0.18)
    {
        return Ok(None);
    }
    Ok(Some(Beats {
        frames: onsets.into_iter().map(|f| f * WINDOW).collect(),
        period,
    }))
}

fn beat_map(
    out: &Beats,
    incoming: &Beats,
    frames: usize,
    available: usize,
) -> Option<(Vec<SourceAnchor>, usize)> {
    let ratio = incoming.period / out.period;
    if !(0.85..=1.18).contains(&ratio) {
        return None;
    }
    // Choose an initial pair late enough to correct phase gradually. Following
    // anchors match measured local beat intervals, including gradual tempo drift.
    let mut best: Option<(f64, Vec<SourceAnchor>, usize)> = None;
    for (oi, &of) in out.frames.iter().enumerate() {
        if of < SAMPLE_RATE / 2 || of >= frames.saturating_sub(SAMPLE_RATE / 2) {
            continue;
        }
        for (ii, &inf) in incoming.frames.iter().enumerate() {
            let initial_rate = inf as f64 / of as f64;
            if !(0.85..=1.18).contains(&initial_rate) {
                continue;
            }
            let mut anchors = vec![SourceAnchor {
                output_frame: 0,
                incoming_frame: 0.0,
            }];
            for (&o, &i) in out.frames[oi..].iter().zip(&incoming.frames[ii..]) {
                if o >= frames.saturating_sub(SAMPLE_RATE / 10) {
                    break;
                }
                let last = anchors.last().unwrap();
                let rate = (i as f64 - last.incoming_frame) / (o - last.output_frame) as f64;
                if !(0.85..=1.18).contains(&rate) {
                    break;
                }
                anchors.push(SourceAnchor {
                    output_frame: o,
                    incoming_frame: i as f64,
                });
            }
            let matched = anchors.len() - 1;
            if matched < 3 {
                continue;
            }
            let last = *anchors.last().unwrap();
            // End with unity rate, returning smoothly to ordinary source playback.
            let end = last.incoming_frame + (frames - last.output_frame) as f64;
            if end.ceil() as usize > available {
                continue;
            }
            anchors.push(SourceAnchor {
                output_frame: frames,
                incoming_frame: end,
            });
            let score = matched as f64 - (initial_rate - ratio).abs();
            if best.as_ref().is_none_or(|b| score > b.0) {
                best = Some((score, anchors, matched));
            }
        }
    }
    best.map(|(_, a, count)| (a, count))
}

/// Waveform-similarity overlap-add: every grain is copied at the original sample
/// spacing. Only grain placement changes, preserving pitch. Search is bounded to
/// +/-25 ms, hierarchical correlation then sample-resolution refinement; no FFT or
/// third-party DSP/licensing dependency. Scratch including returned PCM is
/// <4 MiB at ten seconds; caller-owned source PCM is additional.
fn stretch(
    input: &[f32],
    frames: usize,
    map: &[SourceAnchor],
    cancelled: &impl Fn() -> bool,
) -> Result<Vec<f32>, RenderError> {
    const GRAIN: usize = 1_920;
    const HOP: usize = 480;
    // Half a 20 Hz period: shorter searches can drop bass cycles instead of
    // preserving pitch. The 32/4/1-frame hierarchy bounds each grain to at
    // most 100 correlation evaluations rather than scanning all 2401 offsets.
    const SEARCH: usize = 1_200;
    let available = input.len() / CHANNELS;
    let mut output = vec![0.0_f32; frames * CHANNELS];
    // Only grains touching the current synthesis position need weights. Keep a
    // ring rather than a ten-second normalization buffer (saves ~1.9 MiB).
    let mut weights = vec![0.0_f32; GRAIN];
    let mut normalized_until = 0;
    let window: Vec<f32> = (0..GRAIN)
        .map(|i| {
            // Positive endpoints also preserve the very first input sample.
            (std::f64::consts::PI * (i as f64 + 0.5) / GRAIN as f64)
                .sin()
                .powi(2) as f32
        })
        .collect();
    for start in (0..frames).step_by(HOP) {
        if cancelled() {
            return Err(RenderError::Cancelled);
        }
        for frame in normalized_until..start {
            for channel in 0..CHANNELS {
                output[frame * CHANNELS + channel] /= weights[frame % GRAIN].max(f32::MIN_POSITIVE);
            }
            weights[frame % GRAIN] = 0.0;
        }
        normalized_until = start;
        let length = GRAIN.min(frames - start);
        let predicted = incoming_position(map, start).round() as usize;
        let max_source = available.saturating_sub(length);
        let predicted = predicted.min(max_source);
        let mut chosen = predicted;
        if start != 0 && start + GRAIN < frames {
            let low = predicted.saturating_sub(SEARCH);
            let high = (predicted + SEARCH).min(max_source);
            let correlation = |source: usize| -> f64 {
                let mut dot = 0.0_f64;
                let mut a2 = 0.0_f64;
                let mut b2 = 0.0_f64;
                // An odd stride avoids sampling only zero crossings of
                // common 3/6/12 kHz tones on the 48 kHz sample grid.
                for j in (0..(GRAIN - HOP).min(length)).step_by(17) {
                    let weight = weights[(start + j) % GRAIN];
                    if weight < 0.0001 {
                        continue;
                    }
                    for channel in 0..CHANNELS {
                        let a = (output[(start + j) * CHANNELS + channel] / weight) as f64;
                        let b = input[(source + j) * CHANNELS + channel] as f64;
                        dot += a * b;
                        a2 += a * a;
                        b2 += b * b;
                    }
                }
                dot / (a2 * b2).sqrt().max(1e-15)
            };
            let mut best = correlation(predicted);
            for source in (low..=high).step_by(32) {
                let score = correlation(source);
                if score > best {
                    best = score;
                    chosen = source;
                }
            }
            let coarse = chosen;
            for source in (coarse.saturating_sub(31).max(low)..=(coarse + 31).min(high)).step_by(4)
            {
                let score = correlation(source);
                if score > best {
                    best = score;
                    chosen = source;
                }
            }
            let refined = chosen;
            for source in refined.saturating_sub(3).max(low)..=(refined + 3).min(high) {
                let score = correlation(source);
                if score > best {
                    best = score;
                    chosen = source;
                }
            }
        }
        for j in 0..length {
            weights[(start + j) % GRAIN] += window[j];
            for channel in 0..CHANNELS {
                output[(start + j) * CHANNELS + channel] +=
                    input[(chosen + j) * CHANNELS + channel] * window[j];
            }
        }
    }
    let consumed = incoming_position(map, frames).round() as usize;
    for frame in 0..frames {
        if frame % 4096 == 0 && cancelled() {
            return Err(RenderError::Cancelled);
        }
        for channel in 0..CHANNELS {
            let index = frame * CHANNELS + channel;
            if frame >= normalized_until {
                output[index] /= weights[frame % GRAIN].max(f32::MIN_POSITIVE);
            }
            // Join the source exactly at the returned source clock. This short
            // ramp also suppresses a phase-search jump when WSOLA stops.
            let remaining = frames - frame;
            if remaining <= EDGE_GUARD_FRAMES && consumed >= remaining {
                let t = 1.0 - (remaining - 1) as f32 / EDGE_GUARD_FRAMES as f32;
                let direct = input[(consumed - remaining) * CHANNELS + channel];
                output[index] = output[index] * (1.0 - t) + direct * t;
            }
        }
    }
    Ok(output)
}

pub fn render_transition(
    outgoing: &[f32],
    incoming: &[f32],
    overlap_frames: usize,
    beat_sync: bool,
    cancelled: impl Fn() -> bool,
) -> Result<RenderedTransition, RenderError> {
    if overlap_frames > MAX_OVERLAP_FRAMES
        || outgoing.len() % CHANNELS != 0
        || incoming.len() % CHANNELS != 0
        || outgoing.len() / CHANNELS < overlap_frames
        || incoming.len() / CHANNELS < overlap_frames
    {
        return Err(RenderError::InvalidBuffer);
    }
    if cancelled() {
        return Err(RenderError::Cancelled);
    }
    let mut source_map = vec![SourceAnchor {
        output_frame: 0,
        incoming_frame: 0.0,
    }];
    if overlap_frames > 0 {
        source_map.push(SourceAnchor {
            output_frame: overlap_frames,
            incoming_frame: overlap_frames as f64,
        });
    }
    let mut beat_status = if beat_sync {
        BeatStatus::Fallback("Beat sync unavailable: uncertain rhythm")
    } else {
        BeatStatus::Disabled
    };
    if beat_sync && overlap_frames >= SAMPLE_RATE * 2 {
        let outgoing_beats = detect_beats(&outgoing[..overlap_frames * CHANNELS], &cancelled)?;
        let incoming_beats = detect_beats(incoming, &cancelled)?;
        if let (Some(out), Some(inc)) = (outgoing_beats, incoming_beats) {
            if let Some((map, matched_beats)) =
                beat_map(&out, &inc, overlap_frames, incoming.len() / CHANNELS)
            {
                source_map = map;
                beat_status = BeatStatus::Matched {
                    outgoing_bpm: 60.0 * SAMPLE_RATE as f64 / out.period,
                    incoming_bpm: 60.0 * SAMPLE_RATE as f64 / inc.period,
                    matched_beats,
                };
            } else {
                beat_status = BeatStatus::Fallback(
                    "Beat sync unavailable: tempo, phase or preparation limit",
                );
            }
        }
    }
    let incoming_frames_consumed = incoming_position(&source_map, overlap_frames).round() as usize;
    let mut samples = if matches!(beat_status, BeatStatus::Matched { .. }) {
        stretch(incoming, overlap_frames, &source_map, &cancelled)?
    } else {
        incoming[..overlap_frames * CHANNELS].to_vec()
    };
    for frame in 0..overlap_frames {
        if frame % 4096 == 0 && cancelled() {
            return Err(RenderError::Cancelled);
        }
        let t = if overlap_frames <= 1 {
            1.0
        } else {
            frame as f32 / (overlap_frames - 1) as f32
        };
        for channel in 0..CHANNELS {
            let index = frame * CHANNELS + channel;
            samples[index] = outgoing[index] * (1.0 - t) + samples[index] * t;
        }
    }
    Ok(RenderedTransition {
        samples,
        incoming_frames_consumed,
        source_map,
        beat_status,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    // Waveform math matches _beatFixture in tool/radio_mix_smoke.dart: 120/126
    // BPM, 1200 Hz exponentially decaying attacks, a 220/330 Hz tonal bed,
    // 300/700 ms silent edges, and a two-second authored fade. Generate the
    // PCM16 mono WAV in memory and decode/resample through rodio, so CI never
    // depends on ignored Release artifacts or a previously run smoke script.
    fn decoded_release_smoke_fixture(voice: usize) -> Vec<f32> {
        let frames = SAMPLE_RATE * 10;
        let data_len = (frames * 2) as u32;
        let mut wav = Vec::with_capacity(data_len as usize + 44);
        wav.extend(b"RIFF");
        wav.extend((data_len + 36).to_le_bytes());
        wav.extend(b"WAVEfmt ");
        wav.extend(16_u32.to_le_bytes());
        wav.extend(1_u16.to_le_bytes());
        wav.extend(1_u16.to_le_bytes());
        wav.extend((SAMPLE_RATE as u32).to_le_bytes());
        wav.extend((SAMPLE_RATE as u32 * 2).to_le_bytes());
        wav.extend(2_u16.to_le_bytes());
        wav.extend(16_u16.to_le_bytes());
        wav.extend(b"data");
        wav.extend(data_len.to_le_bytes());
        let bpm = if voice == 0 { 120.0 } else { 126.0 };
        for frame in 0..frames {
            let time = frame as f64 / SAMPLE_RATE as f64;
            let mut sample = 0.0;
            if (0.3..9.3).contains(&time) {
                let music_time = time - 0.3;
                let beat_time = music_time % (60.0 / bpm);
                let pulse = if beat_time < 0.035 {
                    (-beat_time * 100.0).exp() * (std::f64::consts::TAU * 1200.0 * music_time).sin()
                } else {
                    0.0
                };
                let tone =
                    (std::f64::consts::TAU * (220.0 + voice as f64 * 110.0) * music_time).sin();
                let fade = if time > 7.3 { (9.3 - time) / 2.0 } else { 1.0 };
                sample = (pulse * 0.7 + tone * 0.06) * fade;
            }
            wav.extend(((sample * 30_000.0).round() as i16).to_le_bytes());
        }
        let decoder = rodio::Decoder::new(std::io::Cursor::new(wav)).unwrap();
        rodio::source::UniformSourceIterator::new(
            decoder,
            2.try_into().unwrap(),
            48_000.try_into().unwrap(),
        )
        .collect()
    }

    #[test]
    fn decoded_release_smoke_faded_tail_keeps_beat_confidence_after_edge_trimming() {
        let outgoing = decoded_release_smoke_fixture(0);
        let incoming = decoded_release_smoke_fixture(1);
        let mut out_detector = EdgeDetector::new();
        out_detector.push(&outgoing);
        let mut in_detector = EdgeDetector::new();
        in_detector.push(&incoming);
        let out_bounds = out_detector.finish();
        let in_bounds = in_detector.finish();
        assert_eq!(out_bounds.first_frame, 13_440); // 300 ms intro, 20 ms guard
        assert_eq!(in_bounds.first_frame, 13_440);
        assert!((445_000..448_000).contains(&out_bounds.end_frame));
        // Six seconds of incoming preparation, preserving its guarded source
        // offset. Check both requested three seconds and the original shortened
        // tail that exposed the global-threshold/fade regression.
        let head = &incoming
            [in_bounds.first_frame * 2..(in_bounds.first_frame + SAMPLE_RATE * 6 + 960) * 2];
        for frames in [SAMPLE_RATE * 3, 118_624] {
            let start = out_bounds.end_frame - frames;
            let tail = &outgoing[start * 2..out_bounds.end_frame * 2];
            let beats = detect_beats(tail, &|| false)
                .unwrap()
                .expect("audible fading percussion retains its rhythm");
            assert!(beats.frames.len() >= 4);
            let final_known_beat = (8.8 * SAMPLE_RATE as f64).round() as usize;
            assert!(
                beats
                    .frames
                    .iter()
                    .any(|&f| (start + f).abs_diff(final_known_beat) <= 480),
                "last audible authored-fade beat must remain detected"
            );
            let rendered = render_transition(tail, head, frames, true, || false).unwrap();
            assert!(
                matches!(rendered.beat_status, BeatStatus::Matched { matched_beats, .. } if matched_beats >= 3),
                "tail starts {:.6}s, ends {:.6}s: {:?}",
                start as f64 / 48_000.0,
                out_bounds.end_frame as f64 / 48_000.0,
                rendered.beat_status
            );
            eprintln!(
                "Decoded faded tail {:.6}..{:.6}s, incoming starts {:.3}s: {:?}",
                start as f64 / 48_000.0,
                out_bounds.end_frame as f64 / 48_000.0,
                in_bounds.first_frame as f64 / 48_000.0,
                rendered.beat_status
            );
        }
    }

    fn pulses(seconds: usize, period: f64, drift: f64, channel: usize) -> Vec<f32> {
        let mut data = vec![0.0; seconds * SAMPLE_RATE * CHANNELS];
        let mut time = 0.12;
        let mut beat = 0;
        while time < seconds as f64 - 0.02 {
            let start = (time * SAMPLE_RATE as f64) as usize;
            for j in 0..720 {
                if start + j >= seconds * SAMPLE_RATE {
                    break;
                }
                data[(start + j) * CHANNELS + channel] =
                    (-(j as f32) / 130.0).exp() * (j as f32 * 0.2).cos();
            }
            time += period + beat as f64 * drift;
            beat += 1;
        }
        data
    }

    #[test]
    fn edges_preserve_stereo_quiet_music_and_interior_pause() {
        let mut pcm = vec![0.0; SAMPLE_RATE * 3 * CHANNELS];
        for frame in SAMPLE_RATE..SAMPLE_RATE * 2 {
            pcm[frame * 2 + 1] = 0.0011;
        }
        pcm[SAMPLE_RATE * 3] = 0.0;
        let mut detector = EdgeDetector::new();
        for chunk in pcm.chunks(137) {
            detector.push(chunk);
        }
        assert_eq!(
            detector.finish(),
            EdgeBounds {
                total_frames: SAMPLE_RATE * 3,
                first_frame: SAMPLE_RATE - EDGE_GUARD_FRAMES,
                end_frame: SAMPLE_RATE * 2 + EDGE_GUARD_FRAMES,
                all_silent: false
            }
        );
        let mut silent = EdgeDetector::new();
        silent.push(&[0.0; 200]);
        assert!(silent.finish().all_silent);
    }

    #[test]
    fn short_silence_is_not_trimmed_and_overlap_is_half_bounded() {
        let mut detector = EdgeDetector::new();
        detector.push(&vec![0.0; 1000]);
        detector.push(&[0.2, 0.2]);
        detector.push(&vec![0.0; 1000]);
        let edge = detector.finish();
        assert_eq!((edge.first_frame, edge.end_frame), (0, 1001));
        assert_eq!(plan_overlap(480_000, 501, 799), 250);
        assert_eq!(
            plan_overlap(usize::MAX, usize::MAX, usize::MAX),
            MAX_OVERLAP_FRAMES
        );
    }

    #[test]
    fn radio_ramps_are_complementary_and_silence_falls_back() {
        let n = SAMPLE_RATE * 3;
        let same = vec![1.0; n * 2];
        let radio = render_transition(&same, &same, n, false, || false).unwrap();
        assert!(radio.samples.iter().all(|v| (*v - 1.0).abs() < 1e-6));
        let opposite = vec![-1.0; n * 2];
        let mixed = render_transition(&same, &opposite, n, false, || false).unwrap();
        assert_eq!(mixed.samples[0], 1.0);
        assert_eq!(*mixed.samples.last().unwrap(), -1.0);
        assert!(mixed.samples.iter().all(|v| v.abs() <= 1.0));
        let silence = vec![0.0; n * 2];
        let result = render_transition(&silence, &silence, n, true, || false).unwrap();
        assert!(matches!(result.beat_status, BeatStatus::Fallback(_)));
        assert_eq!(result.incoming_frames_consumed, n);
    }

    #[test]
    fn beat_sync_matches_local_tempo_and_actual_source_clock() {
        let out = pulses(6, 0.5, 0.001, 0);
        let inc = pulses(7, 0.54, 0.0015, 1);
        let result = render_transition(&out, &inc, SAMPLE_RATE * 6, true, || false).unwrap();
        assert!(
            matches!(result.beat_status, BeatStatus::Matched { matched_beats, .. } if matched_beats >= 7),
            "{:?}",
            result.beat_status
        );
        assert!(result.incoming_frames_consumed > SAMPLE_RATE * 6);
        assert_eq!(
            incoming_position(&result.source_map, SAMPLE_RATE * 6).round() as usize,
            result.incoming_frames_consumed
        );
        let local_rates: Vec<f64> = result
            .source_map
            .windows(2)
            .skip(1)
            .map(|a| {
                (a[1].incoming_frame - a[0].incoming_frame)
                    / (a[1].output_frame - a[0].output_frame) as f64
            })
            .collect();
        assert!(
            local_rates.windows(2).any(|r| (r[1] - r[0]).abs() > 0.003),
            "locally changing tempo must not reduce to one global rate"
        );
        let first_matched = result.source_map[1].output_frame;
        let last_matched = result.source_map[result.source_map.len() - 2].output_frame;
        let mut expected = Vec::new();
        let mut time = 0.12;
        let mut beat = 0;
        while time < 5.98 {
            expected.push((time * SAMPLE_RATE as f64) as usize);
            time += 0.5 + beat as f64 * 0.001;
            beat += 1;
        }
        let mut errors = Vec::new();
        for &pulse in &expected {
            if pulse + 240 < first_matched || pulse > last_matched + 240 {
                continue;
            }
            // Independent generated outgoing pulse times, not DSP source-map
            // coordinates. Search a wide 150 ms interval, require <=20 ms error.
            let start = pulse.saturating_sub(7_200);
            let end = (pulse + 7_200).min(SAMPLE_RATE * 6);
            let peak = (start..end)
                .max_by(|a, b| {
                    result.samples[a * 2 + 1]
                        .abs()
                        .total_cmp(&result.samples[b * 2 + 1].abs())
                })
                .unwrap();
            let error = peak.abs_diff(pulse);
            errors.push(error);
            assert!(error <= 960, "independent beat offset {error} frames");
            assert!(
                result.samples[peak * 2 + 1].abs() > 0.04,
                "aligned incoming beat must remain audible"
            );
        }
        errors.sort_unstable();
        assert!(errors.len() >= 7);
        assert!(errors[errors.len() / 2] <= 480);
        eprintln!("Beat alignment: {} / {} outgoing pulses in matched subset; median {:.3} ms, max {:.3} ms",
            errors.len(), expected.len(), errors[errors.len()/2] as f64 / 48.0, errors.last().unwrap().to_owned() as f64 / 48.0);
        assert!(result.samples.iter().all(|x| x.abs() <= 1.00001));
    }

    #[test]
    fn stationary_tones_and_low_frequency_beating_do_not_invent_rhythm() {
        for frequencies in [[440.0, 440.0], [60.0, 60.0], [60.0, 62.0], [440.0, 442.0]] {
            let input: Vec<f32> = (0..SAMPLE_RATE * 5)
                .flat_map(|frame| {
                    let t = std::f64::consts::TAU * frame as f64 / SAMPLE_RATE as f64;
                    let value = (0.25 * (frequencies[0] * t).sin()
                        + 0.25 * (frequencies[1] * t).sin()) as f32;
                    [value, -value]
                })
                .collect();
            assert!(
                detect_beats(&input, &|| false).unwrap().is_none(),
                "stationary {frequencies:?} misclassified as percussion"
            );
        }
    }

    #[test]
    fn anti_phase_stereo_percussion_keeps_beat_evidence() {
        let mut input = pulses(5, 0.5, 0.0, 0);
        for frame in input.chunks_exact_mut(2) {
            frame[1] = -frame[0];
        }
        let beats = detect_beats(&input, &|| false).unwrap().unwrap();
        assert!(beats.frames.len() >= 9);
        assert!((beats.period - 24_000.0).abs() < 241.0);
    }

    #[test]
    fn mapping_rate_is_continuous_at_beats_and_returns_to_unity() {
        let map = [
            SourceAnchor {
                output_frame: 0,
                incoming_frame: 0.0,
            },
            SourceAnchor {
                output_frame: 48_000,
                incoming_frame: 52_000.0,
            },
            SourceAnchor {
                output_frame: 72_000,
                incoming_frame: 78_800.0,
            },
            SourceAnchor {
                output_frame: 96_000,
                incoming_frame: 102_800.0,
            },
        ];
        for anchor in &map[1..3] {
            let center = incoming_position(&map, anchor.output_frame);
            let before = center - incoming_position(&map, anchor.output_frame - 1);
            let after = incoming_position(&map, anchor.output_frame + 1) - center;
            assert!((after - before).abs() < 0.0001);
        }
        assert!(
            (incoming_position(&map, 96_000) - incoming_position(&map, 95_999) - 1.0).abs()
                < 0.0001
        );
    }

    #[test]
    fn waveform_stretch_preserves_pitch_instead_of_resampling() {
        let frames = SAMPLE_RATE * 3;
        let input: Vec<f32> = (0..SAMPLE_RATE * 4)
            .flat_map(|f| {
                let value =
                    (std::f64::consts::TAU * 440.0 * f as f64 / SAMPLE_RATE as f64).sin() as f32;
                [value, value]
            })
            .collect();
        for rate in [0.9, 1.12] {
            let map = [
                SourceAnchor {
                    output_frame: 0,
                    incoming_frame: 0.0,
                },
                SourceAnchor {
                    output_frame: frames,
                    incoming_frame: frames as f64 * rate,
                },
            ];
            let output = stretch(&input, frames, &map, &|| false).unwrap();
            let crossings = (SAMPLE_RATE..SAMPLE_RATE * 2)
                .filter(|&f| output[(f - 1) * 2] <= 0.0 && output[f * 2] > 0.0)
                .count();
            assert!(
                (crossings as i32 - 440).abs() <= 2,
                "pitch shifted to {crossings} Hz at rate {rate}"
            );
            assert!(output.iter().all(|x| x.is_finite() && x.abs() <= 1.00001));
            let consumed = (frames as f64 * rate).round() as usize;
            assert_eq!(output[(frames - 1) * 2], input[(consumed - 1) * 2]);
        }
    }

    #[test]
    fn stretch_preserves_bass_and_treble_pitch_and_stereo_polarity() {
        let frames = SAMPLE_RATE * 2;
        for frequency in [
            20.0, 30.0, 40.0, 60.0, 187.5, 1500.0, 3000.0, 6000.0, 12000.0,
        ] {
            let input: Vec<f32> = (0..SAMPLE_RATE * 3)
                .flat_map(|frame| {
                    let value = (std::f64::consts::TAU * frequency * frame as f64
                        / SAMPLE_RATE as f64)
                        .sin() as f32;
                    [value, -value]
                })
                .collect();
            for rate in [0.9, 1.12] {
                let map = [
                    SourceAnchor {
                        output_frame: 0,
                        incoming_frame: 0.0,
                    },
                    SourceAnchor {
                        output_frame: frames,
                        incoming_frame: frames as f64 * rate,
                    },
                ];
                let output = stretch(&input, frames, &map, &|| false).unwrap();
                let middle = SAMPLE_RATE / 2..SAMPLE_RATE * 3 / 2;
                let crossings = middle
                    .clone()
                    .filter(|&frame| output[(frame - 1) * 2] <= 0.0 && output[frame * 2] > 0.0)
                    .count();
                let rms = (middle
                    .clone()
                    .map(|frame| (output[frame * 2] as f64).powi(2))
                    .sum::<f64>()
                    / SAMPLE_RATE as f64)
                    .sqrt();
                assert!(
                    (crossings as f64 - frequency).abs() < 1.5,
                    "{frequency}Hz at source rate{rate} became{crossings}Hz"
                );
                assert!(
                    rms > 0.60,
                    "{frequency}Hz at source rate{rate} collapsed to RMS{rms}"
                );
                assert!(
                    output.chunks_exact(2).all(|frame| frame[0] == -frame[1]),
                    "WSOLA changed stereo polarity"
                );
            }
        }
    }

    #[test]
    fn full_ten_second_transition_is_bounded() {
        let out = pulses(10, 0.5, 0.0, 0);
        let incoming = pulses(20, 0.54, 0.0, 1);
        let started = std::time::Instant::now();
        let result =
            render_transition(&out, &incoming, MAX_OVERLAP_FRAMES, true, || false).unwrap();
        eprintln!(
            "Ten-second beat transition render CPU wall time: {:?}",
            started.elapsed()
        );
        assert!(matches!(result.beat_status, BeatStatus::Matched { .. }));
        assert_eq!(result.samples.len(), MAX_OVERLAP_FRAMES * 2);
        // Source windows + result + the bounded ring/window/flux allocations.
        let peak_pcm_bytes = (out.len() + incoming.len() + result.samples.len() + 1_920 * 2) * 4;
        assert!(peak_pcm_bytes < 16 * 1024 * 1024);
    }

    #[test]
    fn cancellation_and_invalid_buffers_are_explicit() {
        assert!(matches!(
            render_transition(&[0.0; 100], &[0.0; 100], 50, true, || true),
            Err(RenderError::Cancelled)
        ));
        assert!(matches!(
            render_transition(&[0.0; 10], &[0.0; 10], 50, false, || false),
            Err(RenderError::InvalidBuffer)
        ));
        let result = render_transition(&[], &[], 0, true, || false).unwrap();
        assert!(result.samples.is_empty());
        let polls = std::cell::Cell::new(0);
        let out = pulses(6, 0.5, 0.0, 0);
        let incoming = pulses(7, 0.54, 0.0, 1);
        let result = render_transition(&out, &incoming, SAMPLE_RATE * 6, true, || {
            polls.set(polls.get() + 1);
            polls.get() > 100
        });
        assert!(matches!(result, Err(RenderError::Cancelled)));
        assert_eq!(polls.get(), 101);
    }
}
