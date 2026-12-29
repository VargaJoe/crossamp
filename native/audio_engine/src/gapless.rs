// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! One continuous PCM source. Disk I/O, decode, resampling and lookahead run
//! on a worker; the device callback consumes bounded, already prepared chunks.
use crate::api::player::PracticeSettings;
use crate::media_source::AudioDecoder;
use anyhow::{bail, Context, Result};
use rodio::{source::UniformSourceIterator, Source};
use std::{
    collections::VecDeque,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        mpsc, Arc, Mutex,
    },
    time::{Duration, Instant},
};

#[cfg(test)]
#[path = "karaoke_tests.rs"]
mod karaoke_tests;
#[path = "mix_stream.rs"]
mod mix_stream;
#[path = "practice.rs"]
mod practice;
pub(crate) use mix_stream::TransitionConfig;

const RATE: u32 = 48_000;
const CHANNELS: u16 = 2;
const CHUNK: usize = 1024;
const BUFFER_SAMPLES: usize = 48_000; // 500 ms stereo, about 192 KiB.
const MAX_CHUNKS: usize = 256; // Also bounds metadata for extremely short files.
                               // Occurrence identities must survive decoder/control replacement and distinguish
                               // a one-item repeat from the previous playback of the exact same recording.
static SOURCE_GENERATION: AtomicU64 = AtomicU64::new(1);
pub(crate) fn next_source_generation() -> u64 {
    SOURCE_GENERATION.fetch_add(1, Ordering::Relaxed)
}
const SOURCE_CLOCK_STALE_MS: u64 = 100;
struct Audio {
    guide: Option<crate::karaoke::Guide>,
    samples: UniformSourceIterator<Decoded<AudioDecoder>>,
    format_error: Arc<AtomicBool>,
}
impl Iterator for Audio {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        // Crossfades consume a single signal per deck before their own DSP.
        let sample = self.samples.next()?;
        Some(self.guide.as_mut().map_or(sample, |g| g.mix_sample(sample)))
    }
}

// Symphonia Vorbis can initially report an empty packet span. Rodio's
// UniformSourceIterator treats two empty spans as EOF. Prime the decoder on
// the worker, and expose this file's constant format as one continuous span.
struct Decoded<S> {
    first: Option<f32>,
    decoder: S,
    channels: rodio::ChannelCount,
    rate: rodio::SampleRate,
    format_error: Arc<AtomicBool>,
}
impl<S: Source<Item = f32>> Iterator for Decoded<S> {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        if self.format_error.load(Ordering::Relaxed) {
            return None;
        }
        let sample = self.first.take().or_else(|| self.decoder.next());
        if self.channels != self.decoder.channels() || self.rate != self.decoder.sample_rate() {
            self.format_error.store(true, Ordering::Relaxed);
            return None;
        }
        sample
    }
}
impl<S: Source<Item = f32>> Source for Decoded<S> {
    fn current_span_len(&self) -> Option<usize> {
        None
    }
    fn channels(&self) -> rodio::ChannelCount {
        self.channels
    }
    fn sample_rate(&self) -> rodio::SampleRate {
        self.rate
    }
    fn total_duration(&self) -> Option<Duration> {
        self.decoder.total_duration()
    }
}

#[derive(Clone, Default, PartialEq, Debug)]
pub(crate) struct Queue {
    pub paths: Vec<String>,
    pub shuffle: bool,
    pub repeat: bool,
}
impl Queue {
    pub fn next_is_remote(&self, current: &str, random: u64) -> bool {
        let mut probe = random;
        self.select(current, false, &mut probe).is_some_and(|p| {
            matches!(
                crate::media_source::MediaSource::parse(&p),
                Ok(crate::media_source::MediaSource::HttpMedia(_)
                    | crate::media_source::MediaSource::LiveStream(_))
            )
        })
    }
    pub fn next_is_live(&self, current: &str, random: u64) -> bool {
        let mut probe = random;
        self.select(current, false, &mut probe).is_some_and(|key| {
            matches!(
                crate::media_source::MediaSource::parse(&key),
                Ok(crate::media_source::MediaSource::LiveStream(_))
            )
        })
    }
    pub fn select_manual(&self, current: &str, previous: bool, random: &mut u64) -> Option<String> {
        if !self.paths.iter().any(|path| path == current) {
            return self.paths.first().cloned();
        }
        self.select(current, previous, random)
    }
    pub fn select(&self, current: &str, previous: bool, random: &mut u64) -> Option<String> {
        let index = self.paths.iter().position(|p| p == current)?;
        let len = self.paths.len();
        let selected = if previous {
            index.saturating_sub(1)
        } else if self.shuffle && len > 1 {
            *random ^= *random << 13;
            *random ^= *random >> 7;
            *random ^= *random << 17;
            (index + 1 + (*random as usize % (len - 1))) % len
        } else if index + 1 < len {
            index + 1
        } else if self.repeat {
            0
        } else {
            return None;
        };
        Some(self.paths[selected].clone())
    }
}

pub(crate) struct Track {
    pub path: String,
    pub source_generation: u64,
    pub duration_ms: u64,
    pub remote: Option<Arc<crate::remote::RemoteState>>,
    pub input_format: crate::metadata::InputFormat,
    pub position: AtomicU64,
    reserved_end: AtomicU64,
    playable_start: AtomicU64,
}
struct Chunk {
    guide: Option<crate::karaoke::Block>,
    track: Arc<Track>,
    pcm: Vec<f32>,
    start: u64,
    overlap: Option<Arc<mix_stream::Overlap>>,
    overlap_offset: usize,
}
enum Packet {
    Audio(Chunk),
    End(Option<String>),
}
struct State {
    queue: Queue,
    current: Arc<Track>,
    packets: VecDeque<Packet>,
    samples: usize,
    generation: u64,
    ended: bool,
    error: Option<String>,
    failed_path: Option<String>,
    transition: TransitionConfig,
    active: Option<Arc<mix_stream::Overlap>>,
    notice: Option<String>,
    preparing: bool,
    failure_generation: Option<u64>,
}
struct Shared {
    practice: Option<PracticeSettings>,
    state: Mutex<State>,
    stopped: AtomicBool,
    paused: AtomicBool,
    shutdown: Arc<AtomicBool>,
    underruns: AtomicU64,
    clock_origin: Instant,
    last_pcm_at_us: AtomicU64,
    pcm_advancing: AtomicBool,
    #[cfg(test)]
    before_mix: Mutex<Option<(Arc<std::sync::Barrier>, Arc<std::sync::Barrier>)>>,
}
#[derive(Clone)]
pub(crate) struct Control {
    shared: Arc<Shared>,
    worker: std::thread::Thread,
}
pub(crate) struct View {
    pub path: String,
    pub stream_title: Option<String>,
    pub duration_ms: u64,
    pub position_ms: u64,
    pub source_generation: u64,
    pub source_advancing: bool,
    pub source_uncertainty_ms: u32,
    pub ended: bool,
    pub stopped: bool,
    pub error: Option<String>,
    pub transition_mode: String,
    pub transition_phase: String,
    pub transition_progress: f64,
    pub transition_outgoing_path: String,
    pub transition_incoming_path: String,
    pub transition_notice: Option<String>,
    pub input_format: crate::metadata::InputFormat,
}
impl Control {
    pub fn set_paused(&self, paused: bool) {
        // Serialize the gate with selection of the first chunk of a new track.
        let _state = self.shared.state.lock().unwrap();
        self.shared.paused.store(paused, Ordering::Release);
        if paused {
            self.shared.pcm_advancing.store(false, Ordering::Release);
        }
    }
    pub fn view(&self) -> View {
        let state = self.shared.state.lock().unwrap();
        let active = state
            .active
            .as_ref()
            .filter(|a| a.progress.load(Ordering::Acquire) < a.samples as u64);
        let current = state
            .active
            .as_ref()
            .filter(|a| a.progress.load(Ordering::Acquire) >= a.samples as u64 / 2)
            .map(|a| &a.incoming)
            .unwrap_or(&state.current);
        let failed = if state.ended && state.error.is_some() {
            state.failed_path.as_ref()
        } else {
            None
        };
        let last_pcm = self.shared.last_pcm_at_us.load(Ordering::Acquire);
        let elapsed_us = self.shared.clock_origin.elapsed().as_micros() as u64 + 1;
        let age_ms = elapsed_us.saturating_sub(last_pcm).div_ceil(1000);
        let advancing = !state.ended
            && !self.shared.stopped.load(Ordering::Acquire)
            && !self.shared.paused.load(Ordering::Acquire)
            && self.shared.pcm_advancing.load(Ordering::Acquire)
            && last_pcm != 0
            && age_ms <= SOURCE_CLOCK_STALE_MS;
        View {
            source_generation: state
                .failure_generation
                .unwrap_or(current.source_generation),
            source_advancing: advancing,
            // The callback timestamps at least once per millisecond of PCM;
            // integer source-position conversion contributes another <1 ms.
            source_uncertainty_ms: if advancing { age_ms as u32 + 2 } else { 1 },
            stream_title: if failed.is_some() {
                None
            } else {
                current
                    .remote
                    .as_ref()
                    .and_then(|remote| remote.stream_title())
            },
            input_format: if failed.is_some() {
                Default::default()
            } else {
                current.input_format()
            },
            path: failed.cloned().unwrap_or_else(|| current.path.clone()),
            duration_ms: if failed.is_some() {
                0
            } else {
                current.duration()
            },
            position_ms: if failed.is_some() {
                0
            } else {
                current.position.load(Ordering::Relaxed) * 1000
                    / u64::from(RATE * u32::from(CHANNELS))
            },
            ended: state.ended,
            stopped: self.shared.stopped.load(Ordering::Acquire),
            error: state.error.clone(),
            transition_mode: state.transition.mode.clone(),
            transition_phase: if current.is_live() {
                "fallback"
            } else if active.is_some() {
                "overlapping"
            } else if state.preparing
                || state
                    .packets
                    .iter()
                    .any(|p| matches!(p,Packet::Audio(c) if c.overlap.is_some()))
            {
                "preparing"
            } else if state.notice.is_some() {
                "fallback"
            } else {
                "idle"
            }
            .into(),
            transition_progress: active
                .map(|a| a.progress.load(Ordering::Relaxed) as f64 / a.samples as f64)
                .unwrap_or(0.),
            transition_outgoing_path: active.map(|a| a.outgoing.path.clone()).unwrap_or_default(),
            transition_incoming_path: active.map(|a| a.incoming.path.clone()).unwrap_or_default(),
            transition_notice: current
                .is_live()
                .then(|| crate::remote::LIVE_NOTICE.into())
                .or_else(|| {
                    active
                        .and_then(|a| a.notice.clone())
                        .or_else(|| state.notice.clone())
                }),
        }
    }
    pub fn set_transition(&self, config: TransitionConfig) {
        if self.shared.practice.is_some() {
            return;
        }
        let mut state = self.shared.state.lock().unwrap();
        if state.transition == config {
            return;
        }
        state.transition = config;
        mix_stream::invalidate(&mut state);
        drop(state);
        self.worker.unpark();
    }
    /// Serialized with the callback's track-boundary commit. Current PCM and
    /// its exact sample counter survive edits; future generations are discarded.
    pub fn set_queue(&self, queue: Queue) {
        let mut state = self.shared.state.lock().unwrap();
        if state.queue == queue {
            return;
        }
        if let Some(a) = &state.active {
            if a.progress.load(Ordering::Acquire) >= a.samples as u64 {
                state.current = a.incoming.clone();
                state.active = None;
            }
        }
        let participant_removed = state.active.as_ref().is_some_and(|a| {
            a.progress.load(Ordering::Acquire) < a.samples as u64
                && (!queue.paths.contains(&a.outgoing.path)
                    || !queue.paths.contains(&a.incoming.path))
        });
        let removed = participant_removed
            || queue.paths.is_empty()
            || (state.queue.paths.contains(&state.current.path)
                && !queue.paths.contains(&state.current.path));
        if removed {
            self.shared.stopped.store(true, Ordering::Release);
        }
        state.queue = queue;
        // A practice pass contains only the current recording. Retain the
        // pre-rendered wrap even when the ordinary queue is reordered.
        if self.shared.practice.is_none() {
            mix_stream::invalidate(&mut state);
        }
        drop(state);
        self.worker.unpark();
    }
}

pub(crate) struct Stream {
    // The vocal tap must end a take before a prepared successor is audible.
    // Practice wraps stay on the same recording and keep the take open.
    pub(crate) recording_epoch: Arc<AtomicU64>,
    shared: Arc<Shared>,
    chunk: Option<Chunk>,
    offset: usize,
    silence_remaining: usize,
    silence_is_underrun: bool,
    // Counts inserted silence, never decoded zero-valued musical samples.
    // The post-EQ tap reads this once per capture buffer to reject underruns.
    synthetic_samples: Arc<AtomicU64>,
    worker: std::thread::Thread,
}
impl Track {
    pub fn input_format(&self) -> crate::metadata::InputFormat {
        self.remote
            .as_ref()
            .map(|remote| remote.input_format())
            .unwrap_or(self.input_format)
    }
    pub fn duration(&self) -> u64 {
        self.remote
            .as_ref()
            .map(|r| {
                if r.live {
                    0
                } else {
                    r.duration_ms.load(Ordering::Acquire)
                }
            })
            .unwrap_or(self.duration_ms)
    }
    pub fn is_live(&self) -> bool {
        self.remote.as_ref().is_some_and(|r| r.is_live())
    }
}
impl Drop for Stream {
    fn drop(&mut self) {
        self.shared.shutdown.store(true, Ordering::Release);
        self.worker.unpark();
    }
}
impl Stream {
    pub(crate) fn synthetic_samples(&self) -> Arc<AtomicU64> {
        self.synthetic_samples.clone()
    }

    #[cfg(test)]
    pub fn prepare(
        path: &str,
        decoder: AudioDecoder,
        queue: Queue,
        position_ms: u64,
    ) -> Result<(Self, Control)> {
        Self::prepare_with_transition(
            path,
            decoder,
            queue,
            position_ms,
            TransitionConfig::default(),
            false,
        )
    }
    pub fn prepare_with_transition(
        path: &str,
        decoder: AudioDecoder,
        queue: Queue,
        position_ms: u64,
        transition: TransitionConfig,
        explicit_seek: bool,
    ) -> Result<(Self, Control)> {
        Self::prepare_configured(
            path,
            decoder,
            queue,
            position_ms,
            transition,
            explicit_seek,
            None,
        )
    }

    pub fn prepare_configured(
        path: &str,
        mut decoder: AudioDecoder,
        queue: Queue,
        position_ms: u64,
        transition: TransitionConfig,
        explicit_seek: bool,
        practice: Option<PracticeSettings>,
    ) -> Result<(Self, Control)> {
        let duration_ms = decoder
            .total_duration()
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0);
        let position_ms = if let Some(settings) = practice {
            settings.validate(duration_ms)?;
            if decoder.remote_state().is_some() {
                bail!("Practice requires a local recording");
            }
            // An output switch can freeze on the final sample of a pass.
            // Never reopen an empty interval at its exclusive end.
            settings.constrain(position_ms)
        } else {
            position_ms
        };
        if position_ms > 0 {
            decoder
                .try_seek(Duration::from_millis(position_ms))
                .context("This audio file could not seek to the requested position")?;
        }
        let remote = decoder.remote_state();
        let input_format = decoder.input_format();
        let track = Arc::new(Track {
            path: path.into(),
            source_generation: next_source_generation(),
            duration_ms,
            remote: remote.clone(),
            input_format,
            position: AtomicU64::new(position_ms * u64::from(RATE * u32::from(CHANNELS)) / 1000),
            reserved_end: AtomicU64::new(position_ms * 96),
            playable_start: AtomicU64::new(position_ms * 96),
        });
        let shared = Arc::new(Shared {
            practice,
            state: Mutex::new(State {
                queue,
                current: track.clone(),
                packets: VecDeque::new(),
                samples: 0,
                generation: 0,
                ended: false,
                error: None,
                failed_path: None,
                transition: if practice.is_some() {
                    TransitionConfig::default()
                } else {
                    transition
                },
                active: None,
                notice: None,
                preparing: false,
                failure_generation: None,
            }),
            stopped: AtomicBool::new(false),
            paused: AtomicBool::new(false),
            shutdown: Arc::new(AtomicBool::new(false)),
            underruns: AtomicU64::new(0),
            clock_origin: Instant::now(),
            last_pcm_at_us: AtomicU64::new(0),
            pcm_advancing: AtomicBool::new(false),
            #[cfg(test)]
            before_mix: Mutex::new(None),
        });
        let remote_preparation = practice.is_none()
            && (remote.is_some()
                || shared.state.lock().unwrap().queue.paths.iter().any(|p| {
                    matches!(
                        crate::media_source::MediaSource::parse(p),
                        Ok(crate::media_source::MediaSource::HttpMedia(_)
                            | crate::media_source::MediaSource::LiveStream(_))
                    )
                }));
        decoder.cancel_on(shared.shutdown.clone());
        let recording_epoch = Arc::new(AtomicU64::new(track.source_generation));
        let (ready_tx, ready_rx) = mpsc::channel();
        let worker_shared = shared.clone();
        let worker = std::thread::Builder::new()
            .name("crossamp-decode".into())
            .spawn(move || {
                let original = worker_shared.state.lock().unwrap().transition.original();
                if let Some(settings) = practice {
                    practice::produce(worker_shared, track, decoder, ready_tx, settings);
                } else if original {
                    produce(worker_shared, track, uniform(decoder), ready_tx)
                } else {
                    mix_stream::produce(
                        worker_shared,
                        track,
                        uniform(decoder),
                        Some(ready_tx),
                        (position_ms * 96) as usize,
                        explicit_seek,
                    )
                }
            })
            .context("Cannot start audio decoder")?;
        let worker = worker.thread().clone();
        if !remote_preparation {
            ready_rx
                .recv()
                .context("Audio decoder stopped during preparation")?;
        }
        Ok((
            Self {
                recording_epoch,
                shared: shared.clone(),
                chunk: None,
                offset: 0,
                silence_remaining: 0,
                silence_is_underrun: false,
                synthetic_samples: Arc::new(AtomicU64::new(0)),
                worker: worker.clone(),
            },
            Control { shared, worker },
        ))
    }
}
fn uniform(mut decoder: AudioDecoder) -> Audio {
    let guide = decoder.take_guide();
    let (samples, format_error) = resample(decoder);
    Audio {
        guide,
        samples,
        format_error,
    }
}

fn resample<S: Source<Item = f32>>(
    mut decoder: S,
) -> (UniformSourceIterator<Decoded<S>>, Arc<AtomicBool>) {
    let first = decoder.next();
    let format_error = Arc::new(AtomicBool::new(false));
    let channels = decoder.channels();
    let rate = decoder.sample_rate();
    let samples = UniformSourceIterator::new(
        Decoded {
            first,
            decoder,
            channels,
            rate,
            format_error: format_error.clone(),
        },
        CHANNELS.try_into().unwrap(),
        RATE.try_into().unwrap(),
    );
    (samples, format_error)
}

fn produce(shared: Arc<Shared>, mut track: Arc<Track>, source: Audio, ready: mpsc::Sender<()>) {
    let mut source = Some(source);
    let mut generation = 0;
    let mut terminal = false;
    let mut produced = track.position.load(Ordering::Relaxed) as usize;
    let mut ready = Some(ready);
    let mut random = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(1)
        | 1;
    while !shared.shutdown.load(Ordering::Acquire) {
        let state = shared.state.lock().unwrap();
        if generation != state.generation {
            generation = state.generation;
            terminal = false;
            if !Arc::ptr_eq(&track, &state.current) {
                track = state.current.clone();
                source = None; // The retained current PCM already includes its EOF.
                produced = 1;
            }
        }
        if terminal
            || shared.stopped.load(Ordering::Acquire)
            || state.samples >= BUFFER_SAMPLES
            || state.packets.len() >= MAX_CHUNKS
        {
            drop(state);
            if let Some(ready) = ready.take() {
                let _ = ready.send(());
            }
            std::thread::park();
            continue;
        }
        if !state.transition.original() && !track.is_live() {
            drop(state);
            if let Some(audio) = source.take() {
                mix_stream::produce(shared, track, audio, ready, produced, produced > 0);
                return;
            }
        } else {
            drop(state);
        }
        let mut state = shared.state.lock().unwrap();
        if source.is_none() {
            let next = state.queue.select(&track.path, false, &mut random);
            drop(state);
            let prepared = next.as_ref().map(|path| {
                crate::player::open_decoder(path).map(|mut decoder| {
                    let remote = decoder.remote_state();
                    let input_format = decoder.input_format();
                    decoder.cancel_on(shared.shutdown.clone());
                    let duration_ms = decoder
                        .total_duration()
                        .map(|d| d.as_millis() as u64)
                        .unwrap_or(0);
                    (
                        Arc::new(Track {
                            path: path.clone(),
                            source_generation: next_source_generation(),
                            duration_ms,
                            remote,
                            input_format,
                            position: AtomicU64::new(0),
                            reserved_end: AtomicU64::new(0),
                            playable_start: AtomicU64::new(0),
                        }),
                        uniform(decoder),
                    )
                })
            });
            state = shared.state.lock().unwrap();
            if generation != state.generation {
                continue;
            }
            match prepared {
                Some(Ok((next_track, next_source))) => {
                    track = next_track;
                    source = Some(next_source);
                    produced = 0;
                }
                other => {
                    let error = match other {
                        Some(Err(error)) => Some(format!("Cannot prepare next track: {error:#}")),
                        _ => None,
                    };
                    if error.is_some() {
                        state.failed_path = next.clone();
                    }
                    state.packets.push_back(Packet::End(error));
                    terminal = true;
                }
            }
            continue;
        }
        drop(state);
        // No shared lock while touching the filesystem, decoding or resampling.
        let audio = source.as_mut().unwrap();
        let pcm: Vec<f32> = audio.samples.by_ref().take(CHUNK).collect();
        let guide = audio.guide.as_mut().map(|g| {
            let samples = g.wave.by_ref().take(pcm.len()).collect();
            crate::karaoke::Block::new(&g.level, samples)
        });
        let mut state = shared.state.lock().unwrap();
        // An edit may race a decode. A current-track block is still valid;
        // future-track work must never enter the new generation.
        if generation != state.generation && !Arc::ptr_eq(&track, &state.current) {
            continue;
        }
        if pcm.is_empty() {
            let format_error = source
                .as_ref()
                .unwrap()
                .format_error
                .load(Ordering::Relaxed);
            source = None;
            if let Some(error) = track.remote.as_ref().and_then(|r| r.error()) {
                state.failed_path = Some(track.path.clone());
                state.packets.push_back(Packet::End(Some(error)));
                terminal = true;
            } else if format_error {
                state.failed_path = Some(track.path.clone());
                state.packets.push_back(Packet::End(Some(format!("Audio changes channel count or sample rate inside the file; use a constant-format mono/stereo file: {}", track.path))));
                terminal = true;
            } else if produced == 0 {
                state.failed_path = Some(track.path.clone());
                state.packets.push_back(Packet::End(Some(format!(
                    "Audio file contains no playable samples: {}",
                    track.path
                ))));
                terminal = true;
            }
        } else {
            produced += pcm.len();
            state.samples += pcm.len();
            state.packets.push_back(Packet::Audio(Chunk {
                guide,
                track: track.clone(),
                start: (produced - pcm.len()) as u64,
                pcm,
                overlap: None,
                overlap_offset: 0,
            }));
        }
    }
}

impl Iterator for Stream {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        if self.shared.stopped.load(Ordering::Acquire) {
            self.shared.pcm_advancing.store(false, Ordering::Release);
            return None;
        }
        if self.silence_remaining > 0 {
            self.shared.pcm_advancing.store(false, Ordering::Release);
            self.silence_remaining -= 1;
            self.synthetic_samples.fetch_add(1, Ordering::Relaxed);
            if self.silence_is_underrun {
                self.shared.underruns.fetch_add(1, Ordering::Relaxed);
            }
            return Some(0.);
        }
        if self.shared.paused.load(Ordering::Acquire) && self.offset % CHANNELS as usize == 0 {
            self.shared.pcm_advancing.store(false, Ordering::Release);
            self.synthetic_samples.fetch_add(1, Ordering::Relaxed);
            self.silence_remaining = CHANNELS as usize - 1;
            self.silence_is_underrun = false;
            return Some(0.);
        }
        if self
            .chunk
            .as_ref()
            .is_none_or(|chunk| self.offset == chunk.pcm.len())
        {
            let Ok(mut state) = self.shared.state.try_lock() else {
                self.shared.pcm_advancing.store(false, Ordering::Release);
                self.synthetic_samples.fetch_add(1, Ordering::Relaxed);
                self.shared.underruns.fetch_add(1, Ordering::Relaxed);
                self.silence_remaining = CHANNELS as usize - 1;
                self.silence_is_underrun = true;
                return Some(0.);
            };
            if self.shared.paused.load(Ordering::Acquire) {
                self.shared.pcm_advancing.store(false, Ordering::Release);
                self.synthetic_samples.fetch_add(1, Ordering::Relaxed);
                self.silence_remaining = CHANNELS as usize - 1;
                self.silence_is_underrun = false;
                return Some(0.);
            }
            match state.packets.pop_front() {
                Some(Packet::Audio(chunk)) => {
                    if self.shared.practice.is_none() {
                        let epoch = if chunk.overlap.is_some() {
                            0
                        } else {
                            chunk.track.source_generation
                        };
                        self.recording_epoch.store(epoch, Ordering::Relaxed);
                    }
                    state.samples -= chunk.pcm.len();
                    if let Some(overlap) = &chunk.overlap {
                        state.active = Some(overlap.clone());
                        state.current = overlap.outgoing.clone();
                        overlap.outgoing.reserved_end.store(
                            overlap.outgoing_start
                                + chunk.overlap_offset as u64
                                + chunk.pcm.len() as u64,
                            Ordering::Release,
                        );
                        overlap.incoming.reserved_end.store(
                            overlap.incoming_position(chunk.overlap_offset + chunk.pcm.len()),
                            Ordering::Release,
                        );
                    } else {
                        state.current = chunk.track.clone();
                        state.active = None;
                        chunk.track.reserved_end.store(
                            self.source_position(&chunk, chunk.pcm.len()),
                            Ordering::Release,
                        );
                    }
                    self.chunk = Some(chunk);
                    self.offset = 0;
                    if state.samples < BUFFER_SAMPLES / 2 {
                        self.worker.unpark();
                    }
                }
                Some(Packet::End(error)) => {
                    self.shared.pcm_advancing.store(false, Ordering::Release);
                    if error.is_some() {
                        state.failure_generation = Some(next_source_generation());
                    }
                    state.ended = true;
                    state.error = error;
                    return None;
                }
                None if state.ended => return None,
                None => {
                    self.shared.pcm_advancing.store(false, Ordering::Release);
                    self.synthetic_samples.fetch_add(1, Ordering::Relaxed);
                    self.shared.underruns.fetch_add(1, Ordering::Relaxed);
                    self.silence_remaining = CHANNELS as usize - 1;
                    self.silence_is_underrun = true;
                    return Some(0.);
                }
            }
        }
        let chunk = self.chunk.as_mut().unwrap();
        let mut sample = chunk.pcm[self.offset];
        if let Some(guide) = &mut chunk.guide {
            sample = guide.mix(sample, self.offset);
        }
        let chunk = self.chunk.as_ref().unwrap();
        self.offset += 1;
        if self.offset % 96 == 1 {
            self.shared.last_pcm_at_us.store(
                self.shared.clock_origin.elapsed().as_micros() as u64 + 1,
                Ordering::Release,
            );
        }
        self.shared.pcm_advancing.store(true, Ordering::Release);
        if let Some(overlap) = &chunk.overlap {
            let progress = chunk.overlap_offset + self.offset;
            overlap
                .outgoing
                .position
                .store(overlap.outgoing_start + progress as u64, Ordering::Relaxed);
            overlap
                .incoming
                .position
                .store(overlap.incoming_position(progress), Ordering::Relaxed);
            overlap.progress.store(progress as u64, Ordering::Release);
        } else {
            chunk
                .track
                .position
                .store(self.source_position(chunk, self.offset), Ordering::Relaxed);
        }
        Some(sample)
    }
}
impl Source for Stream {
    fn current_span_len(&self) -> Option<usize> {
        None
    }
    fn channels(&self) -> rodio::ChannelCount {
        CHANNELS.try_into().unwrap()
    }
    fn sample_rate(&self) -> rodio::SampleRate {
        RATE.try_into().unwrap()
    }
    fn total_duration(&self) -> Option<Duration> {
        None
    }
}

pub(crate) fn validate_queue(queue: &Queue) -> Result<()> {
    if queue
        .paths
        .iter()
        .any(|path| crate::media_source::MediaSource::parse(path).is_err())
    {
        bail!("Queue entries must be valid typed media sources");
    }
    let mut paths = std::collections::HashSet::new();
    if queue.paths.iter().any(|p| !paths.insert(p)) {
        bail!("Queue entries must have distinct paths");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;

    struct WavFixture {
        directory: std::path::PathBuf,
        path: String,
    }
    impl WavFixture {
        fn new(rate: u32, channels: u16, frames: u32) -> Self {
            static UNIQUE: AtomicU64 = AtomicU64::new(0);
            let directory = std::env::temp_dir().join(format!(
                "crossamp-gapless-{}-{}",
                std::process::id(),
                UNIQUE.fetch_add(1, Ordering::Relaxed)
            ));
            std::fs::create_dir_all(&directory).unwrap();
            let path = directory.join("tone.wav").to_string_lossy().into_owned();
            let data_len = frames * u32::from(channels) * 2;
            let mut bytes = Vec::new();
            bytes.extend(b"RIFF");
            bytes.extend((36 + data_len).to_le_bytes());
            bytes.extend(b"WAVEfmt ");
            bytes.extend(16_u32.to_le_bytes());
            bytes.extend(1_u16.to_le_bytes());
            bytes.extend(channels.to_le_bytes());
            bytes.extend(rate.to_le_bytes());
            bytes.extend((rate * u32::from(channels) * 2).to_le_bytes());
            bytes.extend((channels * 2).to_le_bytes());
            bytes.extend(16_u16.to_le_bytes());
            bytes.extend(b"data");
            bytes.extend(data_len.to_le_bytes());
            for _ in 0..frames {
                for channel in 0..channels {
                    bytes.extend((if channel == 0 { 8192_i16 } else { -16384_i16 }).to_le_bytes());
                }
            }
            std::fs::write(&path, bytes).unwrap();
            Self { directory, path }
        }
    }
    impl Drop for WavFixture {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.directory);
        }
    }

    fn fixture(extension: &str) -> String {
        format!(
            "{}/tests/fixtures/tone.{extension}",
            env!("CARGO_MANIFEST_DIR")
        )
    }
    fn queue(paths: Vec<String>) -> Queue {
        Queue {
            paths,
            ..Default::default()
        }
    }
    fn start(paths: Vec<String>) -> (Stream, Control) {
        Stream::prepare(
            &paths[0],
            crate::player::open_decoder(&paths[0]).unwrap(),
            queue(paths.clone()),
            0,
        )
        .unwrap()
    }

    #[test]
    fn source_clock_counts_decoded_silence_and_freezes_for_pause_stall_and_stale_callbacks() {
        let fixture = WavFixture::new(RATE, CHANNELS, RATE);
        let mut wav = std::fs::read(&fixture.path).unwrap();
        wav[44..].fill(0);
        std::fs::write(&fixture.path, wav).unwrap();
        let (mut stream, control) = start(vec![fixture.path.clone()]);
        let initial = control.view();
        assert!(
            !initial.source_advancing,
            "prepared PCM is not consumed PCM"
        );
        assert!(initial.source_generation > 0);
        for _ in 0..CHUNK {
            assert_eq!(stream.next(), Some(0.));
        }
        let consumed = control.view();
        assert!(
            consumed.source_advancing,
            "decoded musical silence advances"
        );
        assert_eq!(consumed.position_ms, CHUNK as u64 / 96);
        assert_eq!(consumed.source_generation, initial.source_generation);

        // Force the actual callback's underrun branch at a chunk boundary.
        {
            let shared = stream.shared.clone();
            let _blocked_queue = shared.state.lock().unwrap();
            assert_eq!(stream.next(), Some(0.));
            assert_eq!(stream.next(), Some(0.));
        }
        let stalled = control.view();
        assert!(!stalled.source_advancing);
        assert_eq!(stalled.position_ms, consumed.position_ms);
        assert_eq!(stalled.source_generation, consumed.source_generation);
        assert_eq!(stream.next(), Some(0.));
        assert!(control.view().source_advancing);
        // Complete the frame before pause, matching the device's stereo gate.
        stream.next();
        control.set_paused(true);
        let paused = control.view();
        assert!(!paused.source_advancing);
        for _ in 0..4096 {
            assert_eq!(stream.next(), Some(0.));
        }
        assert_eq!(control.view().position_ms, paused.position_ms);
        assert_eq!(control.view().source_uncertainty_ms, 1);
        control.set_paused(false);
        assert!(
            !control.view().source_advancing,
            "Play alone cannot advance the clock"
        );
        stream.next();
        assert!(control.view().source_advancing);
        let last_position = control.view().position_ms;
        std::thread::sleep(Duration::from_millis(SOURCE_CLOCK_STALE_MS + 5));
        let stale = control.view();
        assert!(
            !stale.source_advancing,
            "missing callbacks expire the advancing signal"
        );
        assert_eq!(stale.position_ms, last_position);
        assert_eq!(stale.source_generation, initial.source_generation);
    }

    #[test]
    fn source_generation_distinguishes_same_recording_occurrences_repeats_and_seek() {
        let fixture = WavFixture::new(RATE, CHANNELS, 480);
        let first = format!("crossamp-entry:clock-a:{}", fixture.path);
        let second = format!("crossamp-entry:clock-b:{}", fixture.path);
        let (mut stream, control) = Stream::prepare(
            &first,
            crate::player::open_decoder(&first).unwrap(),
            Queue {
                paths: vec![first.clone(), second.clone()],
                repeat: true,
                shuffle: false,
            },
            0,
        )
        .unwrap();
        let first_generation = control.view().source_generation;
        let mut occurrences = vec![(first.clone(), first_generation)];
        let deadline = Instant::now() + Duration::from_secs(2);
        while occurrences.len() < 3 && Instant::now() < deadline {
            assert!(stream.next().is_some());
            let view = control.view();
            if view.source_generation != occurrences.last().unwrap().1 {
                occurrences.push((view.path, view.source_generation));
            }
        }
        assert_eq!(occurrences.len(), 3);
        assert_eq!(occurrences[1].0, second);
        assert_eq!(occurrences[2].0, first);
        assert_ne!(occurrences[2].1, first_generation);
        let (_sought, sought) = Stream::prepare(
            &first,
            crate::player::open_decoder(&first).unwrap(),
            Queue::default(),
            5,
        )
        .unwrap();
        assert_eq!(sought.view().position_ms, 5);
        assert_ne!(sought.view().source_generation, occurrences[2].1);

        let (mut repeated, repeat_control) = Stream::prepare(
            &first,
            crate::player::open_decoder(&first).unwrap(),
            Queue {
                paths: vec![first.clone()],
                repeat: true,
                shuffle: false,
            },
            0,
        )
        .unwrap();
        let initial_repeat = repeat_control.view().source_generation;
        let deadline = Instant::now() + Duration::from_secs(2);
        while repeat_control.view().source_generation == initial_repeat && Instant::now() < deadline
        {
            assert!(repeated.next().is_some());
        }
        assert_eq!(repeat_control.view().path, first);
        assert_ne!(repeat_control.view().source_generation, initial_repeat);
    }

    #[test]
    fn community_capture_gate_tracks_real_stream_samples_and_mixed_buffers() {
        let fixture = WavFixture::new(RATE, CHANNELS, RATE);
        let mut wav = std::fs::read(&fixture.path).unwrap();
        wav[44..].fill(0);
        std::fs::write(&fixture.path, wav).unwrap();
        let (stream, control) = start(vec![fixture.path.clone()]);
        let shared = stream.shared.clone();
        let counter = stream.synthetic_samples();
        let mut tap = crate::visualizer::Analyzed::new(stream, Arc::default())
            .with_synthetic_samples(counter.clone());
        for _ in 0..2048 {
            assert_eq!(tap.next(), Some(0.));
        }
        assert_eq!(
            tap.community_publications(),
            1,
            "decoded silence is fresh audio"
        );
        // Half a capture is decoded silence, then the queue lock forces the
        // actual Stream underrun path for the other half and a whole buffer.
        for _ in 0..1024 {
            assert_eq!(tap.next(), Some(0.));
        }
        {
            let _blocked_decoder_queue = shared.state.lock().unwrap();
            for _ in 0..3072 {
                assert_eq!(tap.next(), Some(0.));
            }
        }
        assert_eq!(counter.load(Ordering::Relaxed), 3072);
        assert_eq!(
            tap.community_publications(),
            1,
            "mixed and underrun buffers are not fresh PCM"
        );
        for _ in 0..2048 {
            assert_eq!(tap.next(), Some(0.));
        }
        assert_eq!(
            tap.community_publications(),
            2,
            "decoded audio resumes immediately at a valid buffer"
        );
        control.set_paused(true);
        for _ in 0..2048 {
            assert_eq!(tap.next(), Some(0.));
        }
        assert_eq!(
            tap.community_publications(),
            2,
            "inserted pause silence is not decoded audio"
        );
        control.set_paused(false);
        for _ in 0..2048 {
            assert_eq!(tap.next(), Some(0.));
        }
        assert_eq!(tap.community_publications(), 3);
    }

    #[test]
    #[ignore = "FFI lane is process-global; run this filter alone with --ignored --test-threads=1"]
    fn community_lane_rejects_real_stream_underruns_but_keeps_decoded_silence() {
        use crate::community_pcm::{
            crossamp_visualization_enable, crossamp_visualization_pcm, transport, CommunityPcm,
        };
        use crate::visualizer::Analyzed;

        let fixture = WavFixture::new(RATE, CHANNELS, RATE);
        let mut wav = std::fs::read(&fixture.path).unwrap();
        wav[44..].fill(0); // A real WAV decoder produces legitimate silent PCM.
        std::fs::write(&fixture.path, wav).unwrap();
        let (stream, _control) = start(vec![fixture.path.clone()]);
        let shared = stream.shared.clone();
        let counter = stream.synthetic_samples();
        let mut tap = Analyzed::new(stream, Arc::default()).with_synthetic_samples(counter.clone());
        let mut frame = CommunityPcm {
            abi: 0,
            count: 0,
            rate: 0,
            playing: 0,
            serial: 0,
            pcm: [0.; 2048],
        };
        crossamp_visualization_enable(1);
        transport(true);
        for _ in 0..2048 {
            assert_eq!(tap.next(), Some(0.));
        }
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!((frame.playing, frame.count, frame.rate), (1, 1024, RATE));
        assert!(frame.pcm.iter().all(|sample| *sample == 0.));
        let serial = frame.serial;

        // At this exact chunk boundary, holding the queue mutex forces the real
        // callback's try_lock underrun path without a network or scheduler race.
        {
            let _blocked_decoder_queue = shared.state.lock().unwrap();
            for _ in 0..2048 {
                assert_eq!(tap.next(), Some(0.));
            }
            assert_eq!(shared.underruns.load(Ordering::Relaxed), 2048);
            assert_eq!(counter.load(Ordering::Relaxed), 2048);
            unsafe {
                crossamp_visualization_pcm(&mut frame);
            }
            assert_eq!(frame.serial, serial, "underrun must not renew the PCM lane");
            std::thread::sleep(Duration::from_millis(120));
            for _ in 0..2048 {
                assert_eq!(tap.next(), Some(0.));
            }
            unsafe {
                crossamp_visualization_pcm(&mut frame);
            }
            assert_eq!(
                frame.count, 0,
                "expired PCM must stay inactive while buffering"
            );
        }
        for _ in 0..2048 {
            assert_eq!(tap.next(), Some(0.));
        }
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!(
            frame.count, 1024,
            "valid decoded silence resumes publication"
        );
        assert!(frame.serial > serial);

        // A new source owns a new lane epoch. An old callback cannot refresh it.
        let replacement = WavFixture::new(RATE, CHANNELS, RATE);
        let (new_stream, _new_control) = start(vec![replacement.path.clone()]);
        let new_counter = new_stream.synthetic_samples();
        let mut new_tap =
            Analyzed::new(new_stream, Arc::default()).with_synthetic_samples(new_counter);
        for _ in 0..2048 {
            assert_eq!(tap.next(), Some(0.));
        }
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!(
            frame.count, 0,
            "old source cannot republish after replacement"
        );
        for _ in 0..2048 {
            assert!(new_tap.next().is_some());
        }
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!(frame.count, 1024);
        assert_eq!(&frame.pcm[..2], &[0.25, -0.5]);
        transport(false);
        for _ in 0..2048 {
            assert!(new_tap.next().is_some());
        }
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!((frame.playing, frame.count), (0, 0));
        crossamp_visualization_enable(0);
    }
    fn reference(path: &str) -> Vec<f32> {
        uniform(crate::player::open_decoder(path).unwrap()).collect()
    }

    // Pace the device-less callback as 1 ms device buffers. Decoding ahead is
    // bounded; draining as fast as the CPU can run would test disk throughput,
    // not gapless playback. Only inserted samples are removed for comparison.
    fn drain(stream: &mut Stream) -> (Vec<f32>, u64) {
        let (pcm, inserted, _) = drain_with_metrics(stream);
        (pcm, inserted)
    }
    fn drain_with_metrics(stream: &mut Stream) -> (Vec<f32>, u64, u64) {
        let start = Instant::now();
        let mut pcm = Vec::new();
        let initial_underruns = stream.shared.underruns.load(Ordering::Relaxed);
        let mut run = 0;
        let mut longest_run = 0;
        for buffer in 0..5000 {
            for _ in 0..96 {
                let before = stream.shared.underruns.load(Ordering::Relaxed);
                match stream.next() {
                    Some(value) if stream.shared.underruns.load(Ordering::Relaxed) == before => {
                        pcm.push(value);
                        run = 0;
                    }
                    Some(value) => {
                        assert_eq!(value, 0.);
                        run += 1;
                        longest_run = longest_run.max(run);
                    }
                    None => {
                        return (
                            pcm,
                            stream.shared.underruns.load(Ordering::Relaxed) - initial_underruns,
                            longest_run,
                        )
                    }
                }
            }
            let deadline = start + Duration::from_millis(buffer + 1);
            if let Some(wait) = deadline.checked_duration_since(Instant::now()) {
                std::thread::sleep(wait);
            }
        }
        panic!("stream did not finish in five seconds of playback");
    }

    #[test]
    fn gapless_boundary_measurement() {
        for extension in ["wav", "flac", "mp3", "ogg"] {
            let path = fixture(extension);
            // Four independently opened decoders exceed the 500 ms prefetch
            // window and exercise worker refill during active consumption.
            // Turning repeat off after preparation would deliberately invalidate
            // lookahead, so use two paths to the same content with a lexical alias.
            let paths: Vec<_> = (0..4)
                .map(|index| {
                    format!(
                        "{}/tests/fixtures/{}tone.{extension}",
                        env!("CARGO_MANIFEST_DIR"),
                        "./".repeat(index)
                    )
                })
                .collect();
            let expected_one = reference(&path);
            assert!(expected_one.iter().any(|v| v.abs() > 0.01));
            let expected = expected_one.repeat(4);
            let (mut stream, control) = start(paths);
            let (actual, inserted, longest_run) = drain_with_metrics(&mut stream);
            assert_eq!(
                actual, expected,
                "{extension}: PCM changed or samples lost at boundary"
            );
            let silence_ms = inserted as f64 * 1000. / (RATE as f64 * CHANNELS as f64);
            println!("gapless {extension}: tracks=4, reference_samples_per_track={}, emitted_content_samples={}, inserted_silence_samples={inserted}, longest_inserted_run_samples={longest_run}, inserted_silence_ms={silence_ms:.6}; codec padding retained in standalone gapless-enabled decoder reference", expected_one.len(), actual.len());
            assert!(
                silence_ms < 5.,
                "{extension}: added silence {silence_ms} ms"
            );
            assert!(control.view().ended);
            assert!(control.view().error.is_none());
        }
    }

    #[test]
    fn edits_preserve_exact_current_pcm_and_replace_prepared_successors() {
        let first = fixture("wav");
        let stale = fixture("flac");
        let next = fixture("ogg");
        let (mut stream, control) = start(vec![first.clone(), stale]);
        let expected_first = reference(&first);
        let mut consumed = Vec::new();
        while consumed.len() < 1234 {
            let before = stream.shared.underruns.load(Ordering::Relaxed);
            let sample = stream.next().unwrap();
            if stream.shared.underruns.load(Ordering::Relaxed) == before {
                consumed.push(sample);
            }
        }
        let before = control
            .shared
            .state
            .lock()
            .unwrap()
            .current
            .position
            .load(Ordering::Relaxed);
        control.set_queue(queue(vec![first.clone(), next.clone()]));
        assert_eq!(
            control
                .shared
                .state
                .lock()
                .unwrap()
                .current
                .position
                .load(Ordering::Relaxed),
            before
        );
        let generation = control.shared.state.lock().unwrap().generation;
        control.set_queue(queue(vec![first, next.clone()]));
        assert_eq!(
            control.shared.state.lock().unwrap().generation,
            generation,
            "identical queue must not invalidate lookahead"
        );
        let (remaining, _) = drain(&mut stream);
        consumed.extend(remaining);
        let mut expected = expected_first;
        expected.extend(reference(&next));
        assert_eq!(consumed, expected);
        assert_eq!(control.view().path, next);
    }

    #[test]
    fn removing_audible_current_stops_even_after_an_unpolled_transition() {
        let first = fixture("wav");
        let second = fixture("flac");
        let (mut stream, control) = start(vec![first.clone(), second.clone()]);
        let frames = reference(&first).len();
        // Entire first track is already buffered. No snapshots drive selection.
        while control.shared.state.lock().unwrap().current.path == first {
            assert!(stream.next().is_some());
        }
        assert!(frames > 0);
        control.set_queue(queue(vec![first]));
        assert!(control.view().stopped);
        assert_eq!(control.view().path, second);
        assert!(stream.next().is_none());
    }

    #[test]
    fn missing_successor_ends_once_and_surfaces_the_error() {
        let first = fixture("wav");
        let bad = fixture("missing");
        let (mut stream, control) = start(vec![first.clone(), bad]);
        let generation = control.view().source_generation;
        let (actual, _) = drain(&mut stream);
        assert_eq!(actual, reference(&first));
        let view = control.view();
        assert!(view.ended);
        assert!(!view.source_advancing);
        assert_ne!(view.source_generation, generation);
        assert!(view.error.unwrap().contains("Cannot prepare next track"));
        assert!(stream.next().is_none());
        assert_eq!(control.view().source_generation, view.source_generation);
    }

    #[test]
    fn selection_preserves_manual_previous_and_repeat_shuffle_rules() {
        let mut queue = queue(vec!["a".into(), "b".into(), "c".into()]);
        let mut random = 123;
        assert_eq!(
            queue
                .select_manual("missing", false, &mut random)
                .as_deref(),
            Some("a")
        );
        assert_eq!(
            queue.select_manual("missing", true, &mut random).as_deref(),
            Some("a")
        );
        assert_eq!(queue.select("missing", false, &mut random), None);
        assert_eq!(queue.select("a", true, &mut random).as_deref(), Some("a"));
        assert_eq!(queue.select("c", false, &mut random), None);
        queue.repeat = true;
        assert_eq!(queue.select("c", false, &mut random).as_deref(), Some("a"));
        queue.shuffle = true;
        assert_eq!(queue.select("b", true, &mut random).as_deref(), Some("a"));
        for _ in 0..50 {
            assert_ne!(queue.select("b", false, &mut random).as_deref(), Some("b"));
        }
        queue.paths = vec!["a".into()];
        assert_eq!(queue.select("a", false, &mut random).as_deref(), Some("a"));
        queue.repeat = false;
        assert_eq!(queue.select("a", false, &mut random), None);
    }

    #[test]
    fn callback_contention_inserts_whole_frames_without_channel_swapping() {
        let (mut stream, control) = start(vec![fixture("wav")]);
        // Replace the first buffered chunk with a known asymmetric stereo pair.
        let mut state = control.shared.state.lock().unwrap();
        if let Some(Packet::Audio(chunk)) = state.packets.front_mut() {
            chunk.pcm[0] = 0.25;
            chunk.pcm[1] = -0.5;
        }
        assert_eq!(stream.next(), Some(0.)); // try_lock fails; never blocks
        drop(state);
        assert_eq!(stream.next(), Some(0.)); // complete the silent stereo frame
        assert_eq!(stream.next(), Some(0.25));
        assert_eq!(stream.next(), Some(-0.5));
        assert_eq!(control.shared.underruns.load(Ordering::Relaxed), 2);
        assert_eq!(
            control
                .shared
                .state
                .lock()
                .unwrap()
                .current
                .position
                .load(Ordering::Relaxed),
            2
        );
    }

    #[test]
    fn repeat_prefetch_is_bounded_and_progresses_without_polling() {
        let path = fixture("wav");
        let mut config = queue(vec![path.clone()]);
        config.repeat = true;
        let (mut stream, control) = Stream::prepare(
            &path,
            crate::player::open_decoder(&path).unwrap(),
            config,
            0,
        )
        .unwrap();
        let original = control.shared.state.lock().unwrap().current.clone();
        let start = Instant::now();
        for _ in 0..600 {
            for _ in 0..96 {
                assert!(stream.next().is_some());
            }
            std::thread::sleep(Duration::from_millis(1));
        }
        assert!(start.elapsed() >= Duration::from_millis(500));
        let state = control.shared.state.lock().unwrap();
        assert!(!Arc::ptr_eq(&original, &state.current));
        assert!(state.samples <= BUFFER_SAMPLES + CHUNK);
        assert!(state.packets.len() <= MAX_CHUNKS);
        assert!(!state.ended);
    }

    #[test]
    fn hundred_one_ms_tracks_advance_without_bridge_polling() {
        let fixture = WavFixture::new(RATE, CHANNELS, 48);
        let mut path = fixture.directory.to_string_lossy().into_owned();
        let paths: Vec<_> = (0..100)
            .map(|_| {
                path.push_str("/.");
                format!("{path}/tone.wav")
            })
            .collect();
        let (mut stream, control) = start(paths.clone());
        let (pcm, inserted) = drain(&mut stream);
        assert_eq!(pcm.len(), 9600);
        assert!(pcm.chunks_exact(2).all(|pair| pair == [0.25, -0.5]));
        assert!(
            inserted < 480,
            "short-track added silence: {inserted} samples"
        );
        let view = control.view();
        assert_eq!(view.path, *paths.last().unwrap());
        assert!(view.ended);
        assert!(view.error.is_none());
    }

    #[test]
    fn single_one_ms_repeat_is_bounded_by_chunk_count() {
        let fixture = WavFixture::new(RATE, CHANNELS, 48);
        let mut config = queue(vec![fixture.path.clone()]);
        config.repeat = true;
        let (mut stream, control) = Stream::prepare(
            &fixture.path,
            crate::player::open_decoder(&fixture.path).unwrap(),
            config,
            0,
        )
        .unwrap();
        {
            let state = control.shared.state.lock().unwrap();
            assert_eq!(state.packets.len(), MAX_CHUNKS);
            assert_eq!(state.samples, 96 * MAX_CHUNKS);
        }
        let original = control.shared.state.lock().unwrap().current.clone();
        for _ in 0..960 {
            assert!(stream.next().is_some());
        }
        assert!(!Arc::ptr_eq(
            &original,
            &control.shared.state.lock().unwrap().current
        ));
        control.set_queue(Queue::default());
        assert!(stream.next().is_none());
    }

    #[test]
    fn mixed_rates_channels_and_current_decoder_edit_preserve_pcm() {
        // Current is longer than the entire prefetch window, exercising edits
        // while that same decoder still owns unread samples (not only its EOF).
        let mono = WavFixture::new(8000, 1, 6000);
        let stereo = WavFixture::new(48000, 2, 2400);
        let (mut stream, control) = start(vec![mono.path.clone(), fixture("mp3")]);
        let first = stream.next().unwrap();
        control.set_queue(queue(vec![mono.path.clone(), stereo.path.clone()]));
        let (remaining, inserted) = drain(&mut stream);
        assert!(
            inserted < 480,
            "mixed-format added silence: {inserted} samples"
        );
        let actual: Vec<_> = std::iter::once(first).chain(remaining).collect();
        let expected: Vec<_> = reference(&mono.path)
            .into_iter()
            .chain(reference(&stereo.path))
            .collect();
        assert_eq!(actual, expected);
        assert_eq!(control.view().path, stereo.path);
    }

    #[test]
    fn seeking_prepares_relative_progress_and_discards_old_lookahead() {
        let first = fixture("wav");
        let next = fixture("flac");
        let config = queue(vec![first.clone(), next.clone()]);
        let (mut stream, control) = Stream::prepare(
            &first,
            crate::player::open_decoder(&first).unwrap(),
            config,
            100,
        )
        .unwrap();
        assert_eq!(control.view().position_ms, 100);
        let mut decoder = crate::player::open_decoder(&first).unwrap();
        decoder.try_seek(Duration::from_millis(100)).unwrap();
        let expected: Vec<_> = uniform(decoder).chain(reference(&next)).collect();
        let (actual, _) = drain(&mut stream);
        assert_eq!(actual, expected);
        assert_eq!(control.view().path, next);
    }

    #[test]
    fn corrupt_and_empty_successors_report_terminal_failure_without_spinning() {
        for corrupt in [false, true] {
            let bad = WavFixture::new(RATE, CHANNELS, 0);
            if corrupt {
                std::fs::write(&bad.path, b"not an audio file").unwrap();
            }
            let first = fixture("wav");
            let (mut stream, control) = start(vec![first.clone(), bad.path.clone()]);
            let (pcm, _) = drain(&mut stream);
            assert_eq!(pcm, reference(&first));
            assert!(control.view().ended);
            assert!(control.view().error.is_some());
            assert!(stream.next().is_none());
        }
    }

    #[test]
    fn disabling_repeat_discards_prepared_copies_without_restarting_current() {
        let path = fixture("wav");
        let mut config = queue(vec![path.clone()]);
        config.repeat = true;
        let (mut stream, control) = Stream::prepare(
            &path,
            crate::player::open_decoder(&path).unwrap(),
            config,
            0,
        )
        .unwrap();
        let first = stream.next().unwrap();
        control.set_queue(queue(vec![path.clone()]));
        let (remaining, _) = drain(&mut stream);
        assert_eq!(
            std::iter::once(first).chain(remaining).collect::<Vec<_>>(),
            reference(&path)
        );
        assert!(control.view().ended);
    }

    #[test]
    fn multichannel_is_rejected_instead_of_discarding_channels() {
        let fixture = WavFixture::new(RATE, 3, 48);
        let error = crate::player::open_decoder(&fixture.path)
            .err()
            .unwrap()
            .to_string();
        assert!(error.contains("more than two channels"), "{error}");
    }

    #[test]
    fn mid_file_rate_or_channel_changes_terminate_with_a_format_error() {
        struct Changing {
            position: usize,
            channel_change: bool,
        }
        impl Iterator for Changing {
            type Item = f32;
            fn next(&mut self) -> Option<f32> {
                self.position += 1;
                Some(0.25)
            }
        }
        impl Source for Changing {
            fn current_span_len(&self) -> Option<usize> {
                None
            }
            fn channels(&self) -> rodio::ChannelCount {
                (if self.channel_change && self.position >= 2 {
                    2
                } else {
                    1
                })
                .try_into()
                .unwrap()
            }
            fn sample_rate(&self) -> rodio::SampleRate {
                (if !self.channel_change && self.position >= 2 {
                    8000
                } else {
                    RATE
                })
                .try_into()
                .unwrap()
            }
            fn total_duration(&self) -> Option<Duration> {
                None
            }
        }
        for channel_change in [false, true] {
            let error = Arc::new(AtomicBool::new(false));
            let mut decoded = Decoded {
                first: None,
                decoder: Changing {
                    position: 0,
                    channel_change,
                },
                channels: 1.try_into().unwrap(),
                rate: RATE.try_into().unwrap(),
                format_error: error.clone(),
            };
            assert_eq!(decoded.next(), Some(0.25));
            assert_eq!(decoded.next(), None);
            assert!(error.load(Ordering::Relaxed));
            assert_eq!(decoded.next(), None);
        }
    }

    #[test]
    fn pause_finishes_stereo_frame_then_prevents_a_track_boundary() {
        let first = WavFixture::new(RATE, CHANNELS, 48);
        let next = WavFixture::new(RATE, CHANNELS, 48);
        let (mut stream, control) = start(vec![first.path.clone(), next.path.clone()]);
        for _ in 0..95 {
            stream.next().unwrap();
        }
        control.set_paused(true);
        assert_eq!(stream.next(), Some(-0.5));
        for _ in 0..1000 {
            assert_eq!(stream.next(), Some(0.));
        }
        assert_eq!(control.view().path, first.path);
        assert_eq!(control.view().position_ms, 1);
        control.set_paused(false);
        assert_eq!(stream.next(), Some(0.25));
        assert_eq!(control.view().path, next.path);
    }

    fn edged_fixture(channel: usize) -> WavFixture {
        let fixture = WavFixture::new(RATE, CHANNELS, 57_600);
        let mut bytes = std::fs::read(&fixture.path).unwrap();
        for frame in 0..57_600_usize {
            for side in 0..2 {
                let value: i16 = if (9_600..38_400).contains(&frame) && side == channel {
                    8192
                } else {
                    0
                };
                bytes[44 + frame * 4 + side * 2..46 + frame * 4 + side * 2]
                    .copy_from_slice(&value.to_le_bytes());
            }
        }
        std::fs::write(&fixture.path, bytes).unwrap();
        fixture
    }
    fn mixing(paths: Vec<String>, mode: &str) -> (Stream, Control) {
        Stream::prepare_with_transition(
            &paths[0],
            crate::player::open_decoder(&paths[0]).unwrap(),
            queue(paths.clone()),
            0,
            TransitionConfig::validated(mode.into(), 1000).unwrap(),
            false,
        )
        .unwrap()
    }
    fn trimmed(path: &str) -> Vec<f32> {
        let pcm = reference(path);
        let mut detector = crate::transition_dsp::EdgeDetector::new();
        detector.push(&pcm);
        let edge = detector.finish();
        pcm[edge.first_frame * 2..edge.end_frame * 2].to_vec()
    }
    fn mixed_reference(first: &str, second: &str) -> Vec<f32> {
        let a = trimmed(first);
        let b = trimmed(second);
        let frames = (a.len() / 4).min(b.len() / 4).min(48_000);
        let mut expected = a[..a.len() - frames * 2].to_vec();
        expected.extend(
            crate::transition_dsp::render_transition(
                &a[a.len() - frames * 2..],
                &b,
                frames,
                false,
                || false,
            )
            .unwrap()
            .samples,
        );
        expected.extend(&b[frames * 2..]);
        expected
    }

    #[test]
    fn radio_mix_pcm_overlap_trim_and_original_source_clocks() {
        let a = edged_fixture(0);
        let b = edged_fixture(1);
        for mode in ["crossfade", "beatSync"] {
            let (mut stream, control) = mixing(vec![a.path.clone(), b.path.clone()], mode);
            assert_eq!(control.view().position_ms, 180);
            let expected = mixed_reference(&a.path, &b.path);
            let (actual, inserted) = drain(&mut stream);
            assert_eq!(
                actual, expected,
                "{mode} actual PCM must contain the exact trimmed two-source mix"
            );
            assert!(actual.chunks_exact(2).any(|p| p[0] > 0.05 && p[1] > 0.05));
            assert!(inserted < 480, "{mode} underrun samples {inserted}");
            assert_eq!(control.view().path, b.path);
            assert_eq!(control.view().position_ms, 820);
            assert!(control.view().ended);
        }
    }

    #[test]
    fn radio_mix_pause_midpoint_committed_edit_and_removal() {
        let a = edged_fixture(0);
        let b = edged_fixture(1);
        let c = edged_fixture(0);
        let (mut stream, control) = mixing(vec![a.path.clone(), b.path.clone()], "crossfade");
        for _ in 0..100_000 {
            stream.next().unwrap();
            if control.view().transition_progress > 0.1 {
                break;
            }
        }
        let before = control.view();
        assert_eq!(before.transition_phase, "overlapping");
        assert_eq!(before.path, a.path);
        // Complete the stereo frame before taking a frozen snapshot.
        if stream.offset % 2 != 0 {
            stream.next();
        }
        control.set_paused(true);
        let frozen = control.view();
        for _ in 0..2000 {
            assert_eq!(stream.next(), Some(0.));
        }
        assert_eq!(control.view().position_ms, frozen.position_ms);
        assert_eq!(
            control.view().transition_progress,
            frozen.transition_progress
        );
        control.set_queue(queue(vec![a.path.clone(), c.path.clone(), b.path.clone()]));
        control.set_transition(TransitionConfig::validated("original".into(), 1000).unwrap());
        assert_eq!(
            control.view().path,
            a.path,
            "a committed edit must not hand over before midpoint"
        );
        control.set_paused(false);
        while control.view().transition_progress < 0.5 {
            stream.next().unwrap();
        }
        assert_eq!(control.view().path, b.path);
        assert!(control.view().position_ms >= 340);
        control.set_queue(queue(vec![a.path.clone(), c.path.clone()]));
        assert!(control.view().stopped);
        assert_eq!(stream.next(), None);
    }

    #[test]
    fn radio_mix_uncommitted_queue_edit_discards_old_successor() {
        let a = edged_fixture(0);
        let b = edged_fixture(1);
        let c = edged_fixture(0);
        let (mut stream, control) = mixing(vec![a.path.clone(), b.path.clone()], "crossfade");
        control.set_queue(queue(vec![a.path.clone(), c.path.clone()]));
        let (actual, _) = drain(&mut stream);
        let expected = mixed_reference(&a.path, &c.path);
        assert_eq!(actual.len(), expected.len());
        assert!(
            actual == expected,
            "first mismatched sample {:?}",
            actual.iter().zip(&expected).position(|(a, b)| a != b)
        );
        assert_eq!(control.view().path, c.path);
    }

    #[test]
    fn radio_mix_cancel_during_render_preserves_outgoing_tail() {
        let a = WavFixture::new(RATE, CHANNELS, RATE * 3);
        let b = WavFixture::new(RATE, CHANNELS, RATE);
        let c = WavFixture::new(RATE, CHANNELS, RATE);
        let (mut stream, control) = mixing(vec![a.path.clone(), b.path.clone()], "beatSync");
        let entered = Arc::new(std::sync::Barrier::new(2));
        let release = Arc::new(std::sync::Barrier::new(2));
        *control.shared.before_mix.lock().unwrap() = Some((entered.clone(), release.clone()));
        let edit = control.clone();
        let edited_queue = queue(vec![a.path.clone(), c.path.clone()]);
        let transport = std::thread::spawn(move || {
            entered.wait();
            edit.set_queue(edited_queue);
            release.wait();
        });
        let (actual, _) = drain(&mut stream);
        transport.join().unwrap();
        let expected = mixed_reference(&a.path, &c.path);
        assert_eq!(
            actual.len(),
            expected.len(),
            "cancellation cannot drop outgoing tail samples"
        );
        assert!(
            actual == expected,
            "cancellation cannot replay or skip source PCM"
        );
        assert_eq!(control.view().path, c.path);
    }

    #[test]
    fn radio_mix_explicit_seek_keeps_original_position_in_silence() {
        let a = edged_fixture(0);
        let (mut stream, control) = Stream::prepare_with_transition(
            &a.path,
            crate::player::open_decoder(&a.path).unwrap(),
            queue(vec![a.path.clone()]),
            100,
            TransitionConfig::validated("crossfade".into(), 1000).unwrap(),
            true,
        )
        .unwrap();
        assert_eq!(control.view().position_ms, 100);
        assert_eq!(stream.next(), Some(0.));
        assert_eq!(stream.next(), Some(0.));
        assert_eq!(control.view().position_ms, 100);
        let (remaining, _) = drain(&mut stream);
        assert_eq!(remaining.len() + 2, (820 - 100) * 96);
    }

    #[test]
    fn radio_mix_silent_repeat_terminates_and_duplicate_queue_rejected() {
        let a = WavFixture::new(RATE, CHANNELS, 24_000);
        let mut bytes = std::fs::read(&a.path).unwrap();
        bytes[44..].fill(0);
        std::fs::write(&a.path, bytes).unwrap();
        let mut q = queue(vec![a.path.clone()]);
        q.repeat = true;
        let (mut stream, control) = Stream::prepare_with_transition(
            &a.path,
            crate::player::open_decoder(&a.path).unwrap(),
            q,
            0,
            TransitionConfig::validated("crossfade".into(), 1000).unwrap(),
            false,
        )
        .unwrap();
        assert_eq!(stream.next(), None);
        assert!(control.view().transition_notice.unwrap().contains("silent"));
        assert!(validate_queue(&queue(vec![a.path.clone(), a.path.clone()])).is_err());
    }

    #[test]
    fn radio_mix_shuffled_silence_finds_audible_entry_and_bounds_all_silent_queue() {
        let silent_a = WavFixture::new(RATE, CHANNELS, RATE / 5);
        let silent_b = WavFixture::new(RATE, CHANNELS, RATE / 5);
        let audible = WavFixture::new(RATE, CHANNELS, RATE);
        for fixture in [&silent_a, &silent_b] {
            let mut bytes = std::fs::read(&fixture.path).unwrap();
            bytes[44..].fill(0);
            std::fs::write(&fixture.path, bytes).unwrap();
        }
        for repeat in [false, true] {
            let config = TransitionConfig::validated("crossfade".into(), 1000).unwrap();
            let shuffled = Queue {
                paths: vec![
                    silent_a.path.clone(),
                    silent_b.path.clone(),
                    audible.path.clone(),
                ],
                shuffle: true,
                repeat,
            };
            let (mut stream, control) = Stream::prepare_with_transition(
                &silent_a.path,
                crate::player::open_decoder(&silent_a.path).unwrap(),
                shuffled,
                0,
                config.clone(),
                false,
            )
            .unwrap();
            assert_eq!(stream.next(), Some(0.25));
            assert_eq!(control.view().path, audible.path);
            assert!(!control.view().ended);
            assert!(control.view().transition_notice.is_none());
            drop(stream);

            let all_silent = Queue {
                paths: vec![silent_a.path.clone(), silent_b.path.clone()],
                shuffle: true,
                repeat,
            };
            let (mut stream, control) = Stream::prepare_with_transition(
                &silent_a.path,
                crate::player::open_decoder(&silent_a.path).unwrap(),
                all_silent,
                0,
                config,
                false,
            )
            .unwrap();
            assert_eq!(stream.next(), None);
            assert!(control.view().ended);
            assert_eq!(
                control.view().transition_notice.as_deref(),
                Some("Queue contains only silent tracks")
            );
        }
    }

    pub(super) fn write_pcm_wave(path: &std::path::Path, pcm: &[f32]) {
        let mut bytes = Vec::with_capacity(44 + pcm.len() * 2);
        let length = (pcm.len() * 2) as u32;
        bytes.extend(b"RIFF");
        bytes.extend((36 + length).to_le_bytes());
        bytes.extend(b"WAVEfmt ");
        bytes.extend(16_u32.to_le_bytes());
        bytes.extend(1_u16.to_le_bytes());
        bytes.extend(2_u16.to_le_bytes());
        bytes.extend(RATE.to_le_bytes());
        bytes.extend((RATE * 4).to_le_bytes());
        bytes.extend(4_u16.to_le_bytes());
        bytes.extend(16_u16.to_le_bytes());
        bytes.extend(b"data");
        bytes.extend(length.to_le_bytes());
        // Listening exports use signed 16-bit PCM; assertions use f32 above.
        for sample in pcm {
            let value = (sample.clamp(-1., 1.) * 32767.).round() as i16;
            bytes.extend(value.to_le_bytes());
        }
        std::fs::write(path, bytes).unwrap();
    }

    #[test]
    #[ignore = "paced rendered evidence; set CROSSAMP_MIX_EVIDENCE_DIR to keep WAV and JSON outputs"]
    fn radio_mix_render_measurement() {
        let folder = std::env::var_os("CROSSAMP_MIX_EVIDENCE_DIR")
            .map(std::path::PathBuf::from)
            .unwrap_or_else(|| std::env::temp_dir().join("crossamp-radio-mix-evidence"));
        std::fs::create_dir_all(&folder).unwrap();
        let mut paths = Vec::new();
        for (name, bpm, hz) in [("source-a", 120., 440.), ("source-b", 126., 554.37)] {
            let pcm: Vec<f32> = (0..RATE * 8)
                .flat_map(|frame| {
                    let t = frame as f32 / RATE as f32;
                    let sample = if !(0.3..7.6).contains(&t) {
                        0.
                    } else {
                        let local = t - 0.3;
                        let pulse = (-((local % (60. / bpm)) / 0.028)).exp();
                        let fade = if name == "source-a" {
                            (7.6 - t).min(3.) / 3.
                        } else {
                            1.
                        };
                        ((std::f32::consts::TAU * hz * local).sin() * 0.11
                            + (std::f32::consts::TAU * 80. * local).sin() * 0.55 * pulse)
                            * fade
                    };
                    [sample, sample * 0.8]
                })
                .collect();
            let path = folder.join(format!("{name}.wav"));
            write_pcm_wave(&path, &pcm);
            paths.push(path.to_string_lossy().into_owned());
        }
        let mut rows = Vec::new();
        for mode in ["original", "crossfade", "beatSync"] {
            let prepare = Instant::now();
            let (mut stream, control) = Stream::prepare_with_transition(
                &paths[0],
                crate::player::open_decoder(&paths[0]).unwrap(),
                queue(paths.clone()),
                0,
                TransitionConfig::validated(mode.into(), 5000).unwrap(),
                false,
            )
            .unwrap();
            let prepare_ms = prepare.elapsed().as_secs_f64() * 1000.;
            let began = Instant::now();
            let mut pcm = Vec::new();
            let mut overlaps = 0;
            let mut notices = 0;
            let mut finished = false;
            for buffer in 0..20_000 {
                for _ in 0..96 {
                    let before = stream.shared.underruns.load(Ordering::Relaxed);
                    match stream.next() {
                        Some(v) => {
                            if stream.shared.underruns.load(Ordering::Relaxed) == before {
                                pcm.push(v)
                            }
                        }
                        None => {
                            finished = true;
                            break;
                        }
                    }
                }
                let view = control.view();
                if view.transition_phase == "overlapping" {
                    overlaps += 1;
                }
                if view.transition_notice.is_some() {
                    notices += 1;
                }
                if finished {
                    break;
                }
                if let Some(wait) = (began + Duration::from_millis(buffer + 1))
                    .checked_duration_since(Instant::now())
                {
                    std::thread::sleep(wait);
                }
            }
            assert!(finished, "{mode} failed to terminate");
            assert!(control.view().error.is_none());
            assert!(pcm.iter().all(|v| v.is_finite() && v.abs() <= 1.));
            if mode != "original" {
                assert!(overlaps > 0);
                assert!(pcm.len() < RATE as usize * 2 * 15);
            }
            let underruns = stream.shared.underruns.load(Ordering::Relaxed);
            assert!(
                underruns < 480,
                "{mode} inserted silence samples {underruns}"
            );
            write_pcm_wave(&folder.join(format!("{mode}.wav")), &pcm);
            rows.push(format!("{{\"mode\":\"{mode}\",\"prepareWallMs\":{prepare_ms:.3},\"renderWallMs\":{:.3},\"frames\":{},\"insertedSilenceSamples\":{underruns},\"overlapSnapshots\":{overlaps},\"noticeSnapshots\":{notices}}}",began.elapsed().as_secs_f64()*1000.,pcm.len()/2));
        }
        let json = format!(
            "{{\"sampleRate\":48000,\"channels\":2,\"runs\":[{}]}}",
            rows.join(",")
        );
        std::fs::write(folder.join("measurements.json"), &json).unwrap();
        println!("rendered evidence {}: {json}", folder.display());
    }
}

#[cfg(test)]
#[path = "mix_review_tests.rs"]
mod mix_review_tests;

#[cfg(test)]
#[path = "seek_pcm_tests.rs"]
mod seek_pcm_tests;
