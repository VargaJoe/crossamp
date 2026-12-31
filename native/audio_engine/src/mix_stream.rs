// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! Bounded rolling lookahead on the playback decoder. No second full-file decode,
//! PCM cache, callback I/O, or decoder work is needed for an automatic boundary.
use super::*;
use crate::transition_dsp::{render_transition, SourceAnchor};
use std::collections::HashSet;
use std::time::Instant;

const WINDOW: usize = crate::transition_dsp::QUIET_WINDOW_FRAMES * 2; // 10 ms stereo
const MIN_QUIET: usize = crate::transition_dsp::MIN_SILENCE_FRAMES * 2; // 150 ms
const GUARD: usize = crate::transition_dsp::EDGE_GUARD_FRAMES * 2; // 20 ms
const MAX_LOOKAHEAD: usize = 1_920_000; // 20 s stereo = 7.32 MiB

#[derive(Clone, Debug, PartialEq)]
pub(crate) struct TransitionConfig {
    pub mode: String,
    pub duration_ms: u32,
}
impl Default for TransitionConfig {
    fn default() -> Self {
        Self {
            mode: "original".into(),
            duration_ms: 5000,
        }
    }
}
impl TransitionConfig {
    pub fn validated(mode: String, duration_ms: u32) -> Result<Self> {
        if !matches!(mode.as_str(), "original" | "crossfade" | "beatSync") {
            bail!("Unknown playback transition mode");
        }
        if ![0, 1000, 2000, 3000, 5000, 8000, 10000].contains(&duration_ms) {
            bail!("Transition length must be Auto (0), 1, 2, 3, 5, 8, or 10 seconds");
        }
        Ok(Self { mode, duration_ms })
    }
    pub fn original(&self) -> bool {
        self.mode == "original"
    }
    fn samples(&self) -> usize {
        if self.original() {
            0
        } else if self.duration_ms == 0 {
            crate::transition_dsp::MAX_OVERLAP_FRAMES * 2
        } else {
            self.duration_ms as usize * 96
        }
    }
}

pub(super) struct Overlap {
    pub outgoing: Arc<Track>,
    pub incoming: Arc<Track>,
    pub outgoing_start: u64,
    pub incoming_start: u64,
    pub samples: usize,
    pub progress: AtomicU64,
    pub notice: Option<String>,
    pub anchors: Vec<SourceAnchor>,
}
impl Overlap {
    pub fn incoming_position(&self, samples: usize) -> u64 {
        self.incoming_start
            + (crate::transition_dsp::incoming_position(&self.anchors, samples / 2) * 2.).round()
                as u64
    }
}

/// Preserve consumed/reserved audio and a committed pair, never stale successor
/// packets. A distinct Track Arc identifies each playback occurrence, including
/// a one-item repeat. The public queue rejects duplicate path entries.
pub(super) fn invalidate(state: &mut State) {
    if let Some(a) = &state.active {
        if a.progress.load(Ordering::Acquire) >= a.samples as u64 {
            state.current = a.incoming.clone();
            state.active = None;
        }
    }
    let current = state.current.clone();
    let active = state
        .active
        .clone()
        .filter(|a| a.progress.load(Ordering::Acquire) < a.samples as u64);

    state.packets.retain(|p| match p {
        Packet::Audio(c) => match (&c.overlap, &active) {
            (Some(a), Some(b)) => Arc::ptr_eq(a, b),
            (None, Some(a)) => Arc::ptr_eq(&c.track, &a.incoming),
            (None, None) => Arc::ptr_eq(&c.track, &current),
            _ => false,
        },
        _ => false,
    });
    state.samples = state
        .packets
        .iter()
        .map(|p| match p {
            Packet::Audio(c) => c.pcm.len(),
            _ => 0,
        })
        .sum();
    state.preparing = false;
    state.generation = state.generation.wrapping_add(1);
}

struct Deck {
    track: Arc<Track>,
    audio: Audio,
    pcm: VecDeque<f32>,
    start: u64,
    decoded: u64,
    first: u64,
    quiet: usize,
    leading: bool,
    trim: bool,
    eof: bool,
    silent: bool,
    degraded: bool,
    notice: Option<String>,
    auto_reference: crate::transition_dsp::AutoLevelReference,
}
impl Deck {
    fn new(track: Arc<Track>, audio: Audio, position: u64, trim: bool, leading: bool) -> Self {
        let first = track.playable_start.load(Ordering::Relaxed);
        Self {
            track,
            audio,
            pcm: VecDeque::new(),
            start: position,
            decoded: position,
            first,
            quiet: 0,
            leading: leading && trim,
            trim,
            eof: false,
            silent: false,
            degraded: false,
            notice: None,
            auto_reference: Default::default(),
        }
    }
    fn fill(&mut self, target: usize, shared: &Shared, generation: u64, hold_tail: bool) -> bool {
        let deadline = Instant::now() + Duration::from_millis(200);
        while !self.eof {
            let target = target
                .saturating_add(if hold_tail {
                    self.quiet.saturating_sub(MIN_QUIET)
                } else {
                    0
                })
                .min(MAX_LOOKAHEAD);
            if self.pcm.len() >= target {
                break;
            }
            let required = (target + WINDOW).min(MAX_LOOKAHEAD + WINDOW);
            if self.pcm.capacity() < required {
                let capacity = required
                    .max(self.pcm.capacity().saturating_mul(2))
                    .min(MAX_LOOKAHEAD + WINDOW);
                self.pcm.reserve_exact(capacity - self.pcm.len());
            }
            if shared.shutdown.load(Ordering::Acquire) || shared.stopped.load(Ordering::Acquire) {
                return false;
            }
            if shared.state.lock().unwrap().generation != generation {
                return false;
            }
            let block: Vec<f32> = self.audio.by_ref().take(WINDOW).collect();
            if block.is_empty() {
                self.eof = true;
                if self.audio.format_error.load(Ordering::Relaxed) {
                    self.notice =
                        Some("Audio changes channel count or sample rate inside the file".into());
                    return true;
                }
                if self.leading {
                    self.silent = true;
                    self.pcm.clear();
                } else if self.trim && self.quiet >= MIN_QUIET {
                    let remove = self.quiet.saturating_sub(GUARD);
                    if remove <= self.pcm.len() {
                        self.pcm.truncate(self.pcm.len() - remove);
                    } else {
                        self.notice = Some(
                            "Crossfade edge trim unavailable: quiet tail exceeds bounded lookahead"
                                .into(),
                        );
                    }
                }
                self.pcm.shrink_to_fit();
                break;
            }
            self.auto_reference.push(&block);
            let quiet = block
                .iter()
                .all(|v| v.abs() < crate::transition_dsp::QUIET_THRESHOLD);
            if quiet {
                self.quiet += block.len();
            } else {
                self.quiet = 0;
            }
            self.decoded += block.len() as u64;
            self.pcm.extend(block);
            if self.leading {
                if !quiet {
                    self.leading = false;
                    self.first = self.start;
                    self.track
                        .playable_start
                        .store(self.first, Ordering::Relaxed);
                    self.track.position.store(self.start, Ordering::Relaxed);
                } else if self.quiet >= MIN_QUIET {
                    let remove = self.pcm.len().saturating_sub(GUARD);
                    self.pcm.drain(..remove);
                    self.start += remove as u64;
                    self.first = self.start;
                    self.track
                        .playable_start
                        .store(self.first, Ordering::Relaxed);
                }
            }
            if Instant::now() >= deadline {
                self.leading = false;
                self.degraded = true;
                self.notice = Some(
                    "Crossfade preparation budget exceeded; continuing available audio".into(),
                );
                break;
            }
        }
        true
    }
    fn take(&mut self, count: usize) -> (u64, Vec<f32>) {
        let start = self.start;
        let count = count.min(self.pcm.len());
        let pcm = self.pcm.drain(..count).collect();
        self.start += count as u64;
        (start, pcm)
    }
    fn playable(&self) -> usize {
        (self.start - self.first) as usize + self.pcm.len()
    }
}

fn open(path: String, trim: bool, shared: &Shared) -> Result<Deck> {
    let mut decoder = crate::player::open_decoder(&path)?;
    let remote = decoder.remote_state();
    let input_format = decoder.input_format();
    decoder.cancel_on(shared.shutdown.clone());
    let duration_ms = decoder
        .total_duration()
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let track = Arc::new(Track {
        path,
        source_generation: next_source_generation(),
        duration_ms,
        remote,
        input_format,
        position: AtomicU64::new(0),
        reserved_end: AtomicU64::new(0),
        playable_start: AtomicU64::new(0),
    });
    Ok(Deck::new(track, uniform(decoder), 0, trim, true))
}

fn resumed(state: &State) -> (Arc<Track>, u64) {
    let track = state
        .active
        .as_ref()
        .filter(|a| a.progress.load(Ordering::Acquire) < a.samples as u64)
        .map(|a| a.incoming.clone())
        .unwrap_or_else(|| state.current.clone());
    let mut position = track
        .position
        .load(Ordering::Acquire)
        .max(track.reserved_end.load(Ordering::Acquire));
    for p in &state.packets {
        if let Packet::Audio(c) = p {
            if let Some(a) = &c.overlap {
                if Arc::ptr_eq(&a.incoming, &track) {
                    position = position.max(a.incoming_position(c.overlap_offset + c.pcm.len()));
                }
            } else if Arc::ptr_eq(&c.track, &track) {
                position = position.max(c.start + c.pcm.len() as u64);
            }
        }
    }
    (track, position)
}

fn reopen(track: Arc<Track>, position: u64, trim: bool, shared: &Shared) -> Result<Deck> {
    let mut decoder = crate::player::open_decoder_with_remote(&track.path, track.remote.clone())?;
    decoder.cancel_on(shared.shutdown.clone());
    // Recreate the normalizer at a shared input/output sample boundary. For
    // example, 44.1 kHz has integral source frames every 10 ms, not every 1 ms;
    // reopening at an arbitrary millisecond changes interpolation phase and
    // therefore already-authored PCM after an unrelated queue edit.
    let mut divisor = decoder.sample_rate().get();
    let mut remainder = 1000;
    while remainder != 0 {
        (divisor, remainder) = (remainder, divisor % remainder);
    }
    let quantum_ms = 1000 / u64::from(divisor);
    let millis = position / 96 / quantum_ms * quantum_ms;
    if millis > 0 {
        decoder
            .try_seek(Duration::from_millis(millis))
            .context("Cannot replan transition at current source position")?;
    }
    let mut audio = uniform(decoder);
    if shared.shutdown.load(Ordering::Acquire) || shared.stopped.load(Ordering::Acquire) {
        bail!("cancelled");
    }
    // The discard is bounded below one second even for unusual integer rates;
    // ordinary 44.1/48/22.05 kHz files need less than 10/1/20 ms respectively.
    let aligned_remainder = position - millis * 96;
    audio
        .by_ref()
        .take(aligned_remainder as usize)
        .for_each(drop);
    let skipped = position;
    Ok(Deck::new(track, audio, skipped, trim, false))
}

fn select_after_silence(
    queue: &Queue,
    current: &str,
    visited: &HashSet<String>,
    random: &mut u64,
) -> Option<String> {
    let selected = queue.select(current, false, random);
    if queue.shuffle && selected.as_ref().is_some_and(|path| visited.contains(path)) {
        // Ordinary shuffle can revisit an entry before visiting the whole queue.
        // During a confirmed-silent run, inspect each remaining entry at most
        // once before concluding that the entire queue has no audible content.
        let remaining = queue.paths.iter().filter(|path| !visited.contains(*path));
        let count = remaining.clone().count();
        if count == 0 {
            None
        } else {
            remaining.skip(*random as usize % count).next().cloned()
        }
    } else {
        selected
    }
}

pub(super) fn produce(
    shared: Arc<Shared>,
    track: Arc<Track>,
    source: Audio,
    mut ready: Option<mpsc::Sender<()>>,
    position: usize,
    explicit_seek: bool,
) {
    let mut random = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(1)
        | 1;
    let mut config = shared.state.lock().unwrap().transition.clone();
    if track.is_live()
        || shared
            .state
            .lock()
            .unwrap()
            .queue
            .next_is_live(&track.path, random)
    {
        config.mode = "original".into();
    }
    let can_trim = !shared
        .state
        .lock()
        .unwrap()
        .queue
        .next_is_remote(&track.path, random);
    let mut deck = Deck::new(
        track,
        source,
        position as u64,
        !config.original() && can_trim,
        !explicit_seek,
    );
    let mut generation = shared.state.lock().unwrap().generation;
    let mut pending: VecDeque<Chunk> = VecDeque::new();
    let mut terminal = false;
    let mut end_after_pending: Option<Option<String>> = None;
    let mut silent_visited = HashSet::new();
    let mut force_reopen = false;
    loop {
        if shared.shutdown.load(Ordering::Acquire) {
            return;
        }
        let mut state = shared.state.lock().unwrap();
        if generation != state.generation {
            generation = state.generation;
            silent_visited.clear();
            let (track, position) = resumed(&state);
            let trim = !state.transition.original()
                && !track.is_live()
                && !state.queue.next_is_remote(&track.path, random);
            terminal = false;
            end_after_pending = None;
            let can_preserve = !force_reopen
                && Arc::ptr_eq(&track, &deck.track)
                && pending.iter().all(|c| match &c.overlap {
                    None => Arc::ptr_eq(&c.track, &track),
                    Some(a) => state.active.as_ref().is_some_and(|b| Arc::ptr_eq(a, b)),
                });
            if can_preserve {
                deck.trim = trim;
                drop(state);
                continue;
            }
            pending.clear();
            terminal = false;
            end_after_pending = None;
            drop(state);
            match reopen(track, position, trim, &shared) {
                Ok(next) => {
                    deck = next;
                    force_reopen = false;
                }
                Err(error) => {
                    let mut s = shared.state.lock().unwrap();
                    s.packets.push_back(Packet::End(Some(error.to_string())));
                    terminal = true;
                }
            }
            continue;
        }
        if terminal
            || shared.stopped.load(Ordering::Acquire)
            || state.samples >= BUFFER_SAMPLES
            || state.packets.len() >= MAX_CHUNKS
        {
            drop(state);
            if let Some(tx) = ready.take() {
                let _ = tx.send(());
            }
            std::thread::park();
            continue;
        }
        if let Some(chunk) = pending.pop_front() {
            state.samples += chunk.pcm.len();
            state.packets.push_back(Packet::Audio(chunk));
            continue;
        }
        if let Some(error) = end_after_pending.take() {
            state.packets.push_back(Packet::End(error));
            terminal = true;
            continue;
        }
        let mut config = state.transition.clone();
        if deck.track.is_live() || state.queue.next_is_live(&deck.track.path, random) {
            config.mode = "original".into();
            deck.trim = false;
            deck.leading = false;
            state.notice = Some(crate::remote::LIVE_NOTICE.into());
        }
        if state.queue.next_is_remote(&deck.track.path, random) {
            // Preserve authored PCM until the remote successor proves finite.
            // An HTTP media URL may actually be an unknown-length radio mount.
            deck.trim = false;
            deck.leading = false;
        }
        drop(state);
        let target = if config.original() || deck.degraded {
            CHUNK
        } else {
            config.samples() + MIN_QUIET + GUARD + CHUNK
        };
        if !deck.fill(
            target,
            &shared,
            generation,
            !config.original() && !deck.degraded,
        ) {
            continue;
        }
        if let Some(notice) = &deck.notice {
            shared.state.lock().unwrap().notice = Some(notice.clone());
        }
        if deck.audio.format_error.load(Ordering::Relaxed)
            || deck.eof
                && (deck.decoded == 0
                    || deck.track.remote.as_ref().and_then(|r| r.error()).is_some())
        {
            shared.state.lock().unwrap().failed_path = Some(deck.track.path.clone());
            let error = if let Some(error) = deck.track.remote.as_ref().and_then(|r| r.error()) {
                Some(error)
            } else if deck.decoded == 0 {
                Some(format!(
                    "Audio file contains no playable samples: {}",
                    deck.track.path
                ))
            } else {
                deck.notice.clone()
            };
            shared
                .state
                .lock()
                .unwrap()
                .packets
                .push_back(Packet::End(error));
            terminal = true;
            continue;
        }
        if !deck.eof || config.original() && !deck.pcm.is_empty() {
            let keep =
                (config.samples() + deck.quiet.max(MIN_QUIET) + GUARD).min(MAX_LOOKAHEAD - CHUNK);
            let count = if config.original() || deck.degraded {
                CHUNK.min(deck.pcm.len())
            } else {
                deck.pcm
                    .len()
                    .saturating_sub(keep)
                    .max(CHUNK.min(deck.pcm.len()))
            };
            let count = count.min(CHUNK);
            let (start, pcm) = deck.take(count);
            if !pcm.is_empty() {
                pending.push_back(Chunk {
                    guide: None,
                    track: deck.track.clone(),
                    pcm,
                    start,
                    overlap: None,
                    overlap_offset: 0,
                });
            }
            continue;
        }
        // A source can end with a large retained quiet run. Emit the prefix
        // which cannot participate in the selected overlap before allocating
        // the successor head; shrink the rolling allocation before two decks
        // and DSP scratch coexist.
        if !config.original() && deck.pcm.len() > config.samples() {
            let count = (deck.pcm.len() - config.samples()).min(CHUNK);
            let (start, pcm) = deck.take(count);
            pending.push_back(Chunk {
                guide: None,
                track: deck.track.clone(),
                pcm,
                start,
                overlap: None,
                overlap_offset: 0,
            });
            continue;
        }
        deck.pcm.shrink_to_fit();
        if deck.silent {
            silent_visited.insert(deck.track.path.clone());
            let mut state = shared.state.lock().unwrap();
            if state
                .queue
                .paths
                .iter()
                .all(|path| silent_visited.contains(path))
            {
                state.notice = Some("Queue contains only silent tracks".into());
                state.packets.push_back(Packet::End(None));
                terminal = true;
                continue;
            }
        } else {
            silent_visited.clear();
        }
        let next_path = {
            let state = shared.state.lock().unwrap();
            select_after_silence(&state.queue, &deck.track.path, &silent_visited, &mut random)
        };
        let mut incoming = match next_path {
            Some(path) => match open(path.clone(), !config.original(), &shared) {
                Ok(deck) => Some(deck),
                Err(error) => {
                    shared.state.lock().unwrap().failed_path = Some(path);
                    let (start, pcm) = deck.take(deck.pcm.len());
                    push_chunks(&mut pending, deck.track.clone(), start, pcm, None);
                    end_after_pending = Some(Some(format!("Cannot prepare next track: {error:#}")));
                    continue;
                }
            },
            None => None,
        };
        if let Some(next) = incoming.as_mut() {
            if deck.track.is_live() || next.track.is_live() {
                config.mode = "original".into();
                next.trim = false;
                next.leading = false;
                shared.state.lock().unwrap().notice = Some(crate::remote::LIVE_NOTICE.into());
            }
            if !next.fill(
                (config.samples() * 2 + GUARD).max(CHUNK),
                &shared,
                generation,
                false,
            ) {
                continue;
            }
            if next.audio.format_error.load(Ordering::Relaxed) || next.eof && next.decoded == 0 {
                shared.state.lock().unwrap().failed_path = Some(next.track.path.clone());
                let error = if let Some(error) = next.track.remote.as_ref().and_then(|r| r.error())
                {
                    error
                } else if next.decoded == 0 {
                    format!(
                        "Audio file contains no playable samples: {}",
                        next.track.path
                    )
                } else {
                    next.notice.clone().unwrap_or_default()
                };
                let (start, pcm) = deck.take(deck.pcm.len());
                push_chunks(&mut pending, deck.track.clone(), start, pcm, None);
                end_after_pending = Some(Some(error));
                continue;
            }
            let requested_frames = if config.duration_ms == 0 && !config.original() {
                let reference = deck.auto_reference.rms();
                crate::transition_dsp::auto_overlap_frames(deck.pcm.make_contiguous(), reference)
            } else {
                config.samples() / 2
            };
            let overlap = crate::transition_dsp::plan_overlap(
                requested_frames,
                deck.playable() / 2,
                next.playable() / 2,
            )
            .min(deck.pcm.len() / 2);
            if overlap > 0 && !deck.silent && !next.silent && !deck.degraded && !next.degraded {
                let prefix = deck.pcm.len() - overlap * 2;
                let (start, pcm) = deck.take(prefix);
                push_chunks(&mut pending, deck.track.clone(), start, pcm, None);
                let (out_start, out_pcm) = deck.take(overlap * 2);
                deck.pcm = VecDeque::new(); // Release the drained rolling allocation before DSP scratch.
                let input = next.pcm.make_contiguous();
                shared.state.lock().unwrap().preparing = true;
                #[cfg(test)]
                {
                    let barriers = shared.before_mix.lock().unwrap().take();
                    if let Some((entered, release)) = barriers {
                        entered.wait();
                        release.wait();
                    }
                }
                let available_ms = shared.state.lock().unwrap().samples as u64 / 96;
                let budget = if ready.is_some() {
                    150
                } else {
                    available_ms.saturating_sub(30).clamp(10, 150)
                };
                let deadline = Instant::now() + Duration::from_millis(budget);
                let cancelled = || {
                    shared.shutdown.load(Ordering::Acquire)
                        || shared.state.lock().unwrap().generation != generation
                };
                let mut result =
                    render_transition(&out_pcm, input, overlap, config.mode == "beatSync", || {
                        cancelled() || config.mode == "beatSync" && Instant::now() >= deadline
                    });
                if matches!(result, Err(crate::transition_dsp::RenderError::Cancelled))
                    && !cancelled()
                {
                    result = render_transition(&out_pcm, input, overlap, false, cancelled).map(
                        |mut rendered| {
                            rendered.beat_status = crate::transition_dsp::BeatStatus::Fallback(
                                "Beat sync unavailable: preparation deadline; using Crossfade",
                            );
                            rendered
                        },
                    );
                }
                shared.state.lock().unwrap().preparing = false;
                drop(out_pcm);
                if let Ok(rendered) = result {
                    let incoming_start = next.start;
                    let consumed = rendered.incoming_frames_consumed * 2;
                    next.pcm.drain(..consumed);
                    next.start += consumed as u64;
                    let notice = if config.mode == "beatSync" {
                        let status = rendered.beat_status.description();
                        if matches!(
                            rendered.beat_status,
                            crate::transition_dsp::BeatStatus::Fallback(_)
                        ) {
                            Some(status.into())
                        } else {
                            None
                        }
                    } else {
                        None
                    };
                    let overlap = Arc::new(Overlap {
                        outgoing: deck.track.clone(),
                        incoming: next.track.clone(),
                        outgoing_start: out_start,
                        incoming_start,
                        samples: rendered.samples.len(),
                        progress: AtomicU64::new(0),
                        notice,
                        anchors: rendered.source_map,
                    });
                    push_chunks(
                        &mut pending,
                        deck.track.clone(),
                        out_start,
                        rendered.samples,
                        Some(overlap),
                    );
                } else {
                    force_reopen = true;
                    continue;
                }
            } else {
                let (start, pcm) = deck.take(deck.pcm.len());
                push_chunks(&mut pending, deck.track.clone(), start, pcm, None);
            }
            deck = incoming.take().unwrap();
        } else {
            let (start, pcm) = deck.take(deck.pcm.len());
            push_chunks(&mut pending, deck.track.clone(), start, pcm, None);
            end_after_pending = Some(None);
        }
    }
}

fn push_chunks(
    pending: &mut VecDeque<Chunk>,
    track: Arc<Track>,
    start: u64,
    pcm: Vec<f32>,
    overlap: Option<Arc<Overlap>>,
) {
    for (index, samples) in pcm.chunks(CHUNK).enumerate() {
        pending.push_back(Chunk {
            guide: None,
            track: track.clone(),
            start: start + (index * CHUNK) as u64,
            pcm: samples.to_vec(),
            overlap: overlap.clone(),
            overlap_offset: index * CHUNK,
        });
    }
}

#[cfg(test)]
mod selection_tests {
    use super::*;

    #[test]
    fn silent_shuffle_visits_remaining_entries_before_declaring_queue_silent() {
        let queue = Queue {
            paths: vec!["silent-a".into(), "silent-b".into(), "audible".into()],
            shuffle: true,
            repeat: true,
        };
        for seed in 1..100 {
            let mut random = seed;
            let mut current = "silent-a".to_owned();
            let mut visited = HashSet::new();
            for _ in 0..queue.paths.len() {
                if current == "audible" {
                    break;
                }
                assert!(
                    visited.insert(current.clone()),
                    "a silent entry was revisited"
                );
                current = select_after_silence(&queue, &current, &visited, &mut random).unwrap();
            }
            assert_eq!(
                current, "audible",
                "shuffle seed {seed} skipped the audible entry"
            );
            visited.insert("audible".into());
            if visited.len() == queue.paths.len() {
                assert!(select_after_silence(&queue, &current, &visited, &mut random).is_none());
            }
        }
    }
}

#[cfg(test)]
mod auto_tests {
    use super::*;
    use std::path::PathBuf;

    // These integration cases retain the real 200 ms preparation deadline.
    // Avoid running their long debug-build fixture decoders against one another;
    // transport/concurrency regressions elsewhere keep their normal parallelism.
    static AUTO_RENDER_TEST: Mutex<()> = Mutex::new(());

    struct Fixture {
        directory: PathBuf,
        path: String,
        pcm: Vec<f32>,
    }
    impl Fixture {
        fn new(seconds: usize, value: impl Fn(f64) -> [f32; 2]) -> Self {
            static NEXT: AtomicU64 = AtomicU64::new(0);
            let directory = std::env::temp_dir().join(format!(
                "crossamp-auto-{}-{}",
                std::process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            std::fs::create_dir_all(&directory).unwrap();
            let path = directory.join("fixture.wav").to_string_lossy().into_owned();
            let frames = seconds * RATE as usize;
            let mut bytes = Vec::with_capacity(44 + frames * 4);
            bytes.extend(b"RIFF");
            bytes.extend((36 + frames as u32 * 4).to_le_bytes());
            bytes.extend(b"WAVEfmt ");
            bytes.extend(16_u32.to_le_bytes());
            bytes.extend(1_u16.to_le_bytes());
            bytes.extend(2_u16.to_le_bytes());
            bytes.extend(RATE.to_le_bytes());
            bytes.extend((RATE * 4).to_le_bytes());
            bytes.extend(4_u16.to_le_bytes());
            bytes.extend(16_u16.to_le_bytes());
            bytes.extend(b"data");
            bytes.extend((frames as u32 * 4).to_le_bytes());
            for i in 0..frames {
                for sample in value(i as f64 / RATE as f64) {
                    bytes.extend(((sample * 32767.).round() as i16).to_le_bytes());
                }
            }
            std::fs::write(&path, bytes).unwrap();
            let pcm = uniform(crate::player::open_decoder(&path).unwrap()).collect();
            Self {
                directory,
                path,
                pcm,
            }
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.directory);
        }
    }

    struct Render {
        pcm: Vec<f32>,
        overlap_frames: usize,
        overlap_source_ms: u64,
        handover_ms: u64,
        notice: Option<String>,
    }
    fn render(outgoing: &Fixture, incoming: &Fixture) -> Render {
        let queue = Queue {
            paths: vec![outgoing.path.clone(), incoming.path.clone()],
            ..Default::default()
        };
        let config = TransitionConfig::validated("crossfade".into(), 0).unwrap();
        let (mut stream, control) = Stream::prepare_with_transition(
            &outgoing.path,
            crate::player::open_decoder(&outgoing.path).unwrap(),
            queue,
            0,
            config,
            false,
        )
        .unwrap();
        let mut pcm = Vec::new();
        let mut overlap_frames = 0;
        let mut overlap_source_ms = 0;
        let mut handover_ms = 0;
        let deadline = Instant::now() + Duration::from_secs(10);
        loop {
            assert!(Instant::now() < deadline, "Auto stream stalled");
            let before = stream.shared.underruns.load(Ordering::Relaxed);
            let Some(sample) = stream.next() else {
                break;
            };
            if stream.shared.underruns.load(Ordering::Relaxed) != before {
                std::thread::sleep(Duration::from_millis(1));
                continue;
            }
            pcm.push(sample);
            if pcm.len() % 96 == 0 {
                let view = control.view();
                if view.transition_phase == "overlapping" && overlap_frames == 0 {
                    let state = control.shared.state.lock().unwrap();
                    let active = state.active.as_ref().unwrap();
                    overlap_frames = active.samples / 2;
                    overlap_source_ms = active.outgoing_start / 96;
                    assert_eq!(view.path, outgoing.path);
                }
                if view.path == incoming.path && handover_ms == 0 {
                    handover_ms = view.position_ms;
                }
            }
        }
        assert!(control.view().ended);
        assert!(control.view().error.is_none());
        assert_eq!(control.view().path, incoming.path);
        assert_eq!(control.view().position_ms, (incoming.pcm.len() / 96) as u64);
        Render {
            pcm,
            overlap_frames,
            overlap_source_ms,
            handover_ms,
            notice: control.view().transition_notice,
        }
    }
    fn assert_pcm(outgoing: &Fixture, incoming: &Fixture, rendered: &Render, frames: usize) {
        assert_eq!(
            rendered.overlap_frames, frames,
            "Auto transition notice: {:?}",
            rendered.notice
        );
        assert_eq!(
            rendered.pcm.len(),
            outgoing.pcm.len() + incoming.pcm.len() - frames * 2
        );
        let prefix = outgoing.pcm.len() - frames * 2;
        assert!(
            rendered.pcm[..prefix] == outgoing.pcm[..prefix],
            "Auto changed PCM before its terminal transition"
        );
        let expected = render_transition(
            &outgoing.pcm[prefix..],
            &incoming.pcm,
            frames,
            false,
            || false,
        )
        .unwrap()
        .samples;
        assert!(
            rendered.pcm[prefix..prefix + frames * 2] == expected,
            "Auto overlap did not contain the exact two-source gains"
        );
        assert!(
            rendered.pcm[prefix + frames * 2..] == incoming.pcm[frames * 2..],
            "Auto lost or repeated incoming source samples"
        );
        assert_eq!(rendered.overlap_source_ms, (prefix / 96) as u64);
        assert!(
            (rendered.handover_ms as i64 - frames as i64 / 96).abs() <= 1,
            "handover must use incoming original-source midpoint"
        );
    }

    #[test]
    fn auto_distinct_terminal_fades_drive_real_pcm_and_source_clock_handover() {
        let _test = AUTO_RENDER_TEST
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        let incoming = Fixture::new(2, |_| [0., 0.2]);
        for fade_seconds in [1, 2] {
            let outgoing = Fixture::new(1 + fade_seconds, |t| {
                let gain = if t < 1. {
                    0.3
                } else {
                    0.3 * 10_f64.powf(-2. * (t - 1.) / fade_seconds as f64)
                };
                [gain as f32, 0.]
            });
            let rendered = render(&outgoing, &incoming);
            // Both linear-in-dB fades cross -30 dBFS half way through; the
            // 100 ms confirmation windows choose 500 ms and 1 s tails respectively.
            assert_pcm(
                &outgoing,
                &incoming,
                &rendered,
                fade_seconds * RATE as usize / 2,
            );
        }
    }

    #[test]
    fn auto_keeps_interior_quiet_steady_quiet_loud_channel_and_hard_ending() {
        let _test = AUTO_RENDER_TEST
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        let incoming = Fixture::new(1, |_| [0., 0.2]);
        for variant in 0..5 {
            let outgoing = Fixture::new(2, |t| match variant {
                0 => {
                    if (0.7..1.1).contains(&t) {
                        [0., 0.]
                    } else {
                        [0.3, 0.]
                    }
                }
                1 => [0.005, 0.005],
                2 => [if t < 1. { 0.3 } else { 0.005 }, 0.25],
                4 => [if (0.8..0.9).contains(&t) { 0.3 } else { 0.005 }, 0.],
                _ => [0.3, 0.],
            });
            let rendered = render(&outgoing, &incoming);
            assert_pcm(
                &outgoing,
                &incoming,
                &rendered,
                crate::transition_dsp::AUTO_JOIN_FRAMES,
            );
        }
    }

    #[test]
    fn auto_short_linear_amplitude_fade_uses_its_confirmed_quiet_tail() {
        let _test = AUTO_RENDER_TEST
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        let incoming = Fixture::new(1, |_| [0., 0.2]);
        let outgoing = Fixture::new(3, |t| {
            [
                if t < 1. {
                    0.3
                } else {
                    (0.3 * (3. - t) / 2.) as f32
                },
                0.,
            ]
        });
        let rendered = render(&outgoing, &incoming);
        // A conventional two-second linear fade spends only its final 200 ms
        // below -30 dBFS; Auto must not require a half-second quiet ending.
        assert_pcm(&outgoing, &incoming, &rendered, RATE as usize / 5);
    }

    #[test]
    fn auto_hysteresis_allows_small_terminal_rise_but_rejects_loud_return() {
        let _test = AUTO_RENDER_TEST
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        let incoming = Fixture::new(2, |_| [0., 0.2]);
        for rebound in [0.045, 0.08] {
            let outgoing = Fixture::new(3, |t| {
                [
                    if t < 2. {
                        0.3
                    } else if (2.6..2.9).contains(&t) {
                        rebound
                    } else {
                        0.01
                    },
                    0.,
                ]
            });
            let rendered = render(&outgoing, &incoming);
            let expected = if rebound < 0.05 {
                RATE as usize
            } else {
                crate::transition_dsp::AUTO_JOIN_FRAMES
            };
            assert_pcm(&outgoing, &incoming, &rendered, expected);
        }
    }

    #[test]
    fn auto_wire_value_reserves_bounded_tail_without_changing_default_or_manual_modes() {
        assert_eq!(TransitionConfig::default().duration_ms, 5000);
        assert_eq!(
            TransitionConfig::validated("crossfade".into(), 0)
                .unwrap()
                .samples(),
            960_000
        );
        assert_eq!(
            TransitionConfig::validated("original".into(), 0)
                .unwrap()
                .samples(),
            0
        );
        assert_eq!(
            TransitionConfig::validated("beatSync".into(), 3000)
                .unwrap()
                .samples(),
            288_000
        );
        assert!(TransitionConfig::validated("crossfade".into(), 500).is_err());
    }
}
