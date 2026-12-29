// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! A practice pass never decodes a successor. Each pass gets a fresh source
//! generation and a fresh resampler and stretcher, on the ordinary decode worker.
use super::*;

const SAMPLES_PER_MS: u64 = RATE as u64 * CHANNELS as u64 / 1000;

impl PracticeSettings {
    pub(crate) fn validate(self, duration: u64) -> Result<()> {
        if !(75..=125).contains(&self.tempo_percent) || !(-6..=6).contains(&self.semitones) {
            bail!("Choose tempo 75–125% and pitch between -6 and +6 semitones");
        }
        if duration == 0
            || (self.end_ms == 0 && self.start_ms != 0)
            || (self.end_ms != 0
                && (self.end_ms.saturating_sub(self.start_ms) < 100
                    || u64::from(self.end_ms) > duration))
        {
            bail!("Choose a section of at least 100 ms inside the recording");
        }
        Ok(())
    }

    pub(crate) fn neutral(self) -> bool {
        self.end_ms == 0 && self.tempo_percent == 100 && self.semitones == 0
    }

    pub(crate) fn constrain(self, position: u64) -> u64 {
        if self.end_ms > 0
            && !(u64::from(self.start_ms)..u64::from(self.end_ms)).contains(&position)
        {
            u64::from(self.start_ms)
        } else {
            position
        }
    }
}

impl Stream {
    #[inline]
    pub(super) fn source_position(&self, chunk: &Chunk, offset: usize) -> u64 {
        match self.shared.practice {
            None => chunk.start + offset as u64,
            // Practice starts are in hundredths of an original sample so
            // rounding never accumulates across successive output chunks.
            Some(p) => (chunk.start + offset as u64 * u64::from(p.tempo_percent)) / 100,
        }
    }
}

pub(super) fn produce(
    shared: Arc<Shared>,
    track: Arc<Track>,
    mut decoder: AudioDecoder,
    ready: mpsc::Sender<()>,
    settings: PracticeSettings,
) {
    let mut ready = Some(ready);
    let result = render(&shared, track, &mut decoder, &mut ready, settings);
    let mut state = shared.state.lock().unwrap();
    state.packets.push_back(Packet::End(
        result.err().map(|e| format!("Practice: {e:#}")),
    ));
    drop(state);
    if let Some(tx) = ready {
        let _ = tx.send(());
    }
}

fn render(
    shared: &Shared,
    mut track: Arc<Track>,
    decoder: &mut AudioDecoder,
    ready: &mut Option<mpsc::Sender<()>>,
    settings: PracticeSettings,
) -> Result<()> {
    let cancelled =
        || shared.shutdown.load(Ordering::Acquire) || shared.stopped.load(Ordering::Acquire);
    let mut start = track.position.load(Ordering::Relaxed);
    let end = u64::from(settings.end_ms) * SAMPLES_PER_MS;
    let rate = u64::from(settings.tempo_percent);
    let mut guide = decoder.take_guide();
    while !cancelled() {
        let available = if end == 0 {
            u64::MAX
        } else {
            end.saturating_sub(start)
        };
        let mut output = 0u64;
        let (samples, format_error) = resample(&mut *decoder);
        let source = samples
            .take(usize::try_from(available).unwrap_or(usize::MAX))
            .take_while(|_| !cancelled());
        let level = guide.as_ref().map(|g| g.level.clone());
        let mut audio: Box<dyn Iterator<Item = [f32; 2]> + '_> = if let Some(g) = &mut guide {
            Box::new(crate::practice_dsp::transform_guided(
                source,
                &mut g.wave,
                settings.tempo_percent,
                settings.semitones,
            ))
        } else {
            Box::new(
                crate::practice_dsp::transform(source, settings.tempo_percent, settings.semitones)
                    .map(|s| [s, 0.0]),
            )
        };
        loop {
            if cancelled() {
                return Ok(());
            }
            {
                let state = shared.state.lock().unwrap();
                if state.samples >= BUFFER_SAMPLES || state.packets.len() >= MAX_CHUNKS {
                    drop(state);
                    if let Some(tx) = ready.take() {
                        let _ = tx.send(());
                    }
                    std::thread::park();
                    continue;
                }
            }
            let mut pcm = Vec::with_capacity(CHUNK);
            let mut guide_pcm = level.as_ref().map(|_| Vec::with_capacity(CHUNK));
            for [sample, guide_sample] in audio.by_ref().take(CHUNK) {
                pcm.push(sample);
                if let Some(samples) = &mut guide_pcm {
                    samples.push(guide_sample);
                }
            }
            if pcm.is_empty() {
                break;
            }
            if end != 0 {
                // Short complementary ramps prevent clicks without overlapping
                // the two passes or moving either endpoint.
                let frames = (available / 2 * 100 + rate / 2) / rate;
                for (i, pair) in pcm.chunks_exact_mut(2).enumerate() {
                    let frame = output / 2 + i as u64;
                    let edge = frame.min(frames.saturating_sub(frame + 1));
                    if edge < 96 {
                        let gain = edge as f32 / 96.0;
                        pair[0] *= gain;
                        pair[1] *= gain;
                        if let Some(samples) = &mut guide_pcm {
                            samples[2 * i] *= gain;
                            samples[2 * i + 1] *= gain;
                        }
                    }
                }
            }
            let mut state = shared.state.lock().unwrap();
            let origin = start * 100 + output * rate;
            output += pcm.len() as u64;
            state.samples += pcm.len();
            state.packets.push_back(Packet::Audio(Chunk {
                guide: level
                    .as_ref()
                    .zip(guide_pcm)
                    .map(|(level, pcm)| crate::karaoke::Block::new(level, pcm)),
                track: track.clone(),
                pcm,
                start: origin,
                overlap: None,
                overlap_offset: 0,
            }));
            if state.samples >= 9600 {
                if let Some(tx) = ready.take() {
                    let _ = tx.send(());
                }
            }
        }
        drop(audio);
        if cancelled() {
            return Ok(());
        }
        if format_error.load(Ordering::Relaxed) {
            bail!("The recording changed sample rate or channel count");
        }
        if output == 0 {
            bail!("No playable audio in this section");
        }
        if end == 0 {
            return Ok(());
        }
        // Re-seek the same open decoder. Rebuilding the resampler discards
        // any lookahead on the far side of B, even for mono and 44.1 kHz.
        decoder
            .try_seek(Duration::from_millis(u64::from(settings.start_ms)))
            .context("Could not return to the start of the loop")?;
        if let Some(guide) = &mut guide {
            guide
                .wave
                .seek(Duration::from_millis(u64::from(settings.start_ms)))?;
        }
        start = u64::from(settings.start_ms) * SAMPLES_PER_MS;
        track = Arc::new(Track {
            path: track.path.clone(),
            source_generation: next_source_generation(),
            duration_ms: track.duration_ms,
            remote: None,
            input_format: track.input_format,
            position: AtomicU64::new(start),
            reserved_end: AtomicU64::new(start),
            playable_start: AtomicU64::new(start),
        });
    }
    Ok(())
}
