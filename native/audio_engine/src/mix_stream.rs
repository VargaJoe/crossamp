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
        if ![1000, 2000, 3000, 5000, 8000, 10000].contains(&duration_ms) {
            bail!("Transition length must be 1, 2, 3, 5, 8, or 10 seconds");
        }
        Ok(Self { mode, duration_ms })
    }
    pub fn original(&self) -> bool {
        self.mode == "original"
    }
    fn samples(&self) -> usize {
        if self.original() {
            0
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

fn open(path: String, trim: bool) -> Result<Deck> {
    let decoder = crate::player::open_decoder(&path)?;
    let duration_ms = decoder
        .total_duration()
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let track = Arc::new(Track {
        path,
        duration_ms,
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
    let mut decoder = crate::player::open_decoder(&track.path)?;
    let millis = position / 96;
    if millis > 0 {
        decoder
            .try_seek(Duration::from_millis(millis))
            .context("Cannot replan transition at current source position")?;
    }
    let mut audio = uniform(decoder);
    if shared.shutdown.load(Ordering::Acquire) || shared.stopped.load(Ordering::Acquire) {
        bail!("cancelled");
    }
    let submillis = position % 96;
    audio.by_ref().take(submillis as usize).for_each(drop);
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
    let config = shared.state.lock().unwrap().transition.clone();
    let mut deck = Deck::new(
        track,
        source,
        position as u64,
        !config.original(),
        !explicit_seek,
    );
    let mut generation = shared.state.lock().unwrap().generation;
    let mut pending: VecDeque<Chunk> = VecDeque::new();
    let mut random = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(1)
        | 1;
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
            let trim = !state.transition.original();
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
        let config = state.transition.clone();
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
        if deck.audio.format_error.load(Ordering::Relaxed) || deck.eof && deck.decoded == 0 {
            let error = if deck.decoded == 0 {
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
            Some(path) => match open(path, !config.original()) {
                Ok(deck) => Some(deck),
                Err(error) => {
                    let (start, pcm) = deck.take(deck.pcm.len());
                    push_chunks(&mut pending, deck.track.clone(), start, pcm, None);
                    end_after_pending = Some(Some(format!("Cannot prepare next track: {error:#}")));
                    continue;
                }
            },
            None => None,
        };
        if let Some(next) = incoming.as_mut() {
            if !next.fill(
                (config.samples() * 2 + GUARD).max(CHUNK),
                &shared,
                generation,
                false,
            ) {
                continue;
            }
            if next.audio.format_error.load(Ordering::Relaxed) || next.eof && next.decoded == 0 {
                let error = if next.decoded == 0 {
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
            let overlap = crate::transition_dsp::plan_overlap(
                config.samples() / 2,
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
