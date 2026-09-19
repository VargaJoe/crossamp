//! One continuous PCM source. Disk I/O, decode, resampling and lookahead run
//! on a worker; the device callback consumes bounded, already prepared chunks.
use anyhow::{bail, Context, Result};
use rodio::{source::UniformSourceIterator, Decoder, Source};
use std::{
    collections::VecDeque,
    fs::File,
    io::BufReader,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        mpsc, Arc, Mutex,
    },
    time::Duration,
};

const RATE: u32 = 48_000;
const CHANNELS: u16 = 2;
const CHUNK: usize = 1024;
const BUFFER_SAMPLES: usize = 48_000; // 500 ms stereo, about 192 KiB.
const MAX_CHUNKS: usize = 256; // Also bounds metadata for extremely short files.
type Audio = UniformSourceIterator<Decoded>;

// Symphonia Vorbis can initially report an empty packet span. Rodio's
// UniformSourceIterator treats two empty spans as EOF. Prime the decoder on
// the worker, and expose this file's constant format as one continuous span.
struct Decoded {
    first: Option<f32>,
    decoder: Decoder<BufReader<File>>,
}
impl Iterator for Decoded {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        self.first.take().or_else(|| self.decoder.next())
    }
}
impl Source for Decoded {
    fn current_span_len(&self) -> Option<usize> {
        None
    }
    fn channels(&self) -> rodio::ChannelCount {
        self.decoder.channels()
    }
    fn sample_rate(&self) -> rodio::SampleRate {
        self.decoder.sample_rate()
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
    pub duration_ms: u64,
    pub position: AtomicU64,
}
struct Chunk {
    track: Arc<Track>,
    pcm: Vec<f32>,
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
}
struct Shared {
    state: Mutex<State>,
    stopped: AtomicBool,
    shutdown: AtomicBool,
    underruns: AtomicU64,
}
#[derive(Clone)]
pub(crate) struct Control {
    shared: Arc<Shared>,
    worker: std::thread::Thread,
}
pub(crate) struct View {
    pub path: String,
    pub duration_ms: u64,
    pub position_ms: u64,
    pub ended: bool,
    pub stopped: bool,
    pub error: Option<String>,
}
impl Control {
    pub fn view(&self) -> View {
        let state = self.shared.state.lock().unwrap();
        View {
            path: state.current.path.clone(),
            duration_ms: state.current.duration_ms,
            position_ms: state.current.position.load(Ordering::Relaxed) * 1000
                / u64::from(RATE * u32::from(CHANNELS)),
            ended: state.ended,
            stopped: self.shared.stopped.load(Ordering::Acquire),
            error: state.error.clone(),
        }
    }
    /// Serialized with the callback's track-boundary commit. Current PCM and
    /// its exact sample counter survive edits; future generations are discarded.
    pub fn set_queue(&self, queue: Queue) {
        let mut state = self.shared.state.lock().unwrap();
        if state.queue == queue {
            return;
        }
        let removed = queue.paths.is_empty()
            || (state.queue.paths.contains(&state.current.path)
                && !queue.paths.contains(&state.current.path));
        if removed {
            self.shared.stopped.store(true, Ordering::Release);
        }
        let current = state.current.clone();
        state.packets.retain(
            |packet| matches!(packet, Packet::Audio(chunk) if Arc::ptr_eq(&chunk.track, &current)),
        );
        state.samples = state
            .packets
            .iter()
            .map(|packet| match packet {
                Packet::Audio(chunk) => chunk.pcm.len(),
                _ => 0,
            })
            .sum();
        state.queue = queue;
        state.generation = state.generation.wrapping_add(1);
        drop(state);
        self.worker.unpark();
    }
}

pub(crate) struct Stream {
    shared: Arc<Shared>,
    chunk: Option<Chunk>,
    offset: usize,
    silence_remaining: usize,
    worker: std::thread::Thread,
}
impl Drop for Stream {
    fn drop(&mut self) {
        self.shared.shutdown.store(true, Ordering::Release);
        self.worker.unpark();
    }
}
impl Stream {
    pub fn prepare(
        path: &str,
        mut decoder: Decoder<BufReader<File>>,
        queue: Queue,
        position_ms: u64,
    ) -> Result<(Self, Control)> {
        let duration_ms = decoder
            .total_duration()
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0);
        if position_ms > 0 {
            decoder
                .try_seek(Duration::from_millis(position_ms))
                .context("This audio file could not seek to the requested position")?;
        }
        let track = Arc::new(Track {
            path: path.into(),
            duration_ms,
            position: AtomicU64::new(position_ms * u64::from(RATE * u32::from(CHANNELS)) / 1000),
        });
        let shared = Arc::new(Shared {
            state: Mutex::new(State {
                queue,
                current: track.clone(),
                packets: VecDeque::new(),
                samples: 0,
                generation: 0,
                ended: false,
                error: None,
            }),
            stopped: AtomicBool::new(false),
            shutdown: AtomicBool::new(false),
            underruns: AtomicU64::new(0),
        });
        let (ready_tx, ready_rx) = mpsc::channel();
        let worker_shared = shared.clone();
        let worker = std::thread::Builder::new()
            .name("crossamp-decode".into())
            .spawn(move || produce(worker_shared, track, uniform(decoder), ready_tx))
            .context("Cannot start audio decoder")?;
        let worker = worker.thread().clone();
        ready_rx
            .recv()
            .context("Audio decoder stopped during preparation")?;
        Ok((
            Self {
                shared: shared.clone(),
                chunk: None,
                offset: 0,
                silence_remaining: 0,
                worker: worker.clone(),
            },
            Control { shared, worker },
        ))
    }
}
fn uniform(mut decoder: Decoder<BufReader<File>>) -> Audio {
    let first = decoder.next();
    UniformSourceIterator::new(
        Decoded { first, decoder },
        CHANNELS.try_into().unwrap(),
        RATE.try_into().unwrap(),
    )
}

fn produce(shared: Arc<Shared>, mut track: Arc<Track>, source: Audio, ready: mpsc::Sender<()>) {
    let mut source = Some(source);
    let mut generation = 0;
    let mut terminal = false;
    let mut produced = 0;
    let mut ready = Some(ready);
    let mut random = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(1)
        | 1;
    while !shared.shutdown.load(Ordering::Acquire) {
        let mut state = shared.state.lock().unwrap();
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
        if source.is_none() {
            let next = state.queue.select(&track.path, false, &mut random);
            drop(state);
            let prepared = next.as_ref().map(|path| {
                crate::player::open_decoder(path).map(|decoder| {
                    let duration_ms = decoder
                        .total_duration()
                        .map(|d| d.as_millis() as u64)
                        .unwrap_or(0);
                    (
                        Arc::new(Track {
                            path: path.clone(),
                            duration_ms,
                            position: AtomicU64::new(0),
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
                    state.packets.push_back(Packet::End(error));
                    terminal = true;
                }
            }
            continue;
        }
        drop(state);
        // No shared lock while touching the filesystem, decoding or resampling.
        let pcm: Vec<f32> = source.as_mut().unwrap().by_ref().take(CHUNK).collect();
        let mut state = shared.state.lock().unwrap();
        // An edit may race a decode. A current-track block is still valid;
        // future-track work must never enter the new generation.
        if generation != state.generation && !Arc::ptr_eq(&track, &state.current) {
            continue;
        }
        if pcm.is_empty() {
            source = None;
            if produced == 0 {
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
                track: track.clone(),
                pcm,
            }));
        }
    }
}

impl Iterator for Stream {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        if self.shared.stopped.load(Ordering::Acquire) {
            return None;
        }
        if self.silence_remaining > 0 {
            self.silence_remaining -= 1;
            self.shared.underruns.fetch_add(1, Ordering::Relaxed);
            return Some(0.);
        }
        if self
            .chunk
            .as_ref()
            .is_none_or(|chunk| self.offset == chunk.pcm.len())
        {
            let Ok(mut state) = self.shared.state.try_lock() else {
                self.shared.underruns.fetch_add(1, Ordering::Relaxed);
                self.silence_remaining = CHANNELS as usize - 1;
                return Some(0.);
            };
            match state.packets.pop_front() {
                Some(Packet::Audio(chunk)) => {
                    state.samples -= chunk.pcm.len();
                    state.current = chunk.track.clone();
                    self.chunk = Some(chunk);
                    self.offset = 0;
                    if state.samples < BUFFER_SAMPLES / 2 {
                        self.worker.unpark();
                    }
                }
                Some(Packet::End(error)) => {
                    state.ended = true;
                    state.error = error;
                    return None;
                }
                None if state.ended => return None,
                None => {
                    self.shared.underruns.fetch_add(1, Ordering::Relaxed);
                    self.silence_remaining = CHANNELS as usize - 1;
                    return Some(0.);
                }
            }
        }
        let chunk = self.chunk.as_ref().unwrap();
        let sample = chunk.pcm[self.offset];
        self.offset += 1;
        chunk.track.position.fetch_add(1, Ordering::Relaxed);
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
        .any(|path| !std::path::Path::new(path).is_absolute())
    {
        bail!("Queue entries must be absolute local audio paths");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;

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
    fn reference(path: &str) -> Vec<f32> {
        uniform(crate::player::open_decoder(path).unwrap()).collect()
    }

    // Pace the device-less callback as 1 ms device buffers. Decoding ahead is
    // bounded; draining as fast as the CPU can run would test disk throughput,
    // not gapless playback. Only inserted samples are removed for comparison.
    fn drain(stream: &mut Stream) -> (Vec<f32>, u64) {
        let start = Instant::now();
        let mut pcm = Vec::new();
        let initial_underruns = stream.shared.underruns.load(Ordering::Relaxed);
        for buffer in 0..5000 {
            for _ in 0..96 {
                let before = stream.shared.underruns.load(Ordering::Relaxed);
                match stream.next() {
                    Some(value) if stream.shared.underruns.load(Ordering::Relaxed) == before => {
                        pcm.push(value)
                    }
                    Some(value) => assert_eq!(value, 0.),
                    None => {
                        return (
                            pcm,
                            stream.shared.underruns.load(Ordering::Relaxed) - initial_underruns,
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
            // Repeat the fixture through two independently opened decoders.
            // Turning repeat off after preparation would deliberately invalidate
            // lookahead, so use two paths to the same content with a lexical alias.
            let alias = format!(
                "{}/tests/fixtures/./tone.{extension}",
                env!("CARGO_MANIFEST_DIR")
            );
            let expected_one = reference(&path);
            assert!(expected_one.iter().any(|v| v.abs() > 0.01));
            let expected: Vec<_> = expected_one
                .iter()
                .chain(expected_one.iter())
                .copied()
                .collect();
            let (mut stream, control) = start(vec![path, alias]);
            let (actual, inserted) = drain(&mut stream);
            assert_eq!(
                actual, expected,
                "{extension}: PCM changed or samples lost at boundary"
            );
            let silence_ms = inserted as f64 * 1000. / (RATE as f64 * CHANNELS as f64);
            println!("gapless {extension}: reference_samples_per_track={}, emitted_content_samples={}, inserted_silence_samples={inserted}, inserted_silence_ms={silence_ms:.6}; codec padding retained in standalone gapless-enabled decoder reference", expected_one.len(), actual.len());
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
        let (actual, _) = drain(&mut stream);
        assert_eq!(actual, reference(&first));
        let view = control.view();
        assert!(view.ended);
        assert!(view.error.unwrap().contains("Cannot prepare next track"));
        assert!(stream.next().is_none());
    }

    #[test]
    fn selection_preserves_manual_previous_and_repeat_shuffle_rules() {
        let mut queue = queue(vec!["a".into(), "b".into(), "c".into()]);
        let mut random = 123;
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
}
