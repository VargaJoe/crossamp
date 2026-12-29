// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! Input lives on the player owner. The stereo tap sits between music EQ
//! and the visualizer, before Rodio's speaker volume. No extra output device.
use crate::{
    api::{
        player::PlayerSnapshot,
        vocal::{VocalSettings, VocalStatus},
    },
    player,
    takes::{self, Frame, Writer, BLOCK},
};
use anyhow::{anyhow, ensure, Result};
use rodio::Source;
use std::{
    path::Path,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering::*},
        mpsc, Arc, Mutex,
    },
    time::{Duration, Instant},
};

#[path = "vocal_input.rs"]
mod input;
#[cfg(test)]
#[path = "vocal_tests.rs"]
pub(crate) mod tests;
pub(crate) use input::devices;

pub(crate) enum Action {
    Enable(String, u32),
    Disable,
    Settings(VocalSettings),
    Status,
    Finish,
    Record {
        root: String,
        dry: bool,
        mix: bool,
        compensation_ms: u32,
    },
}

pub(crate) fn request(action: Action) -> Result<VocalStatus> {
    let (tx, rx) = mpsc::channel();
    player::request(player::Command::Vocal(action, tx))?;
    rx.recv().map_err(|_| anyhow!("Audio owner stopped"))?
}

impl Default for VocalSettings {
    fn default() -> Self {
        Self {
            music: 1.,
            gain: 1.,
            monitor: false,
            muted: false,
            echo: 0.,
            reverb: 0.,
        }
    }
}

impl VocalSettings {
    fn validate(&self) -> Result<()> {
        ensure!(
            (0.0..=1.0).contains(&self.music)
                && (0.0..=3.0).contains(&self.gain)
                && (0.0..=0.6).contains(&self.echo)
                && (0.0..=0.6).contains(&self.reverb),
            "Invalid microphone settings"
        );
        Ok(())
    }
}

struct Delay {
    ring: Box<[f32]>,
    at: usize,
}
impl Delay {
    fn new(samples: usize) -> Self {
        Self {
            ring: vec![0.; samples].into_boxed_slice(),
            at: 0,
        }
    }
    fn push(&mut self, value: f32, feedback: f32) -> f32 {
        let delayed = self.ring[self.at];
        self.ring[self.at] = value + delayed * feedback;
        self.at = (self.at + 1) % self.ring.len();
        delayed
    }
    fn clear(&mut self) {
        self.ring.fill(0.);
        self.at = 0;
    }
}

struct Mix {
    mic: Arc<input::Input>,
    reader: input::Reader,
    controls: VocalSettings,
    echo: Delay,
    room: [Delay; 4],
    writer: Option<Writer>,
    block: [Frame; BLOCK],
    used: usize,
}

impl Mix {
    fn new(mic: Arc<input::Input>) -> Self {
        Self {
            mic,
            reader: Default::default(),
            controls: Default::default(),
            echo: Delay::new(11520),
            room: [1493, 1601, 1867, 1999].map(Delay::new),
            writer: None,
            block: [Frame::default(); BLOCK],
            used: 0,
        }
    }
    fn clear(&mut self) {
        self.echo.clear();
        for delay in &mut self.room {
            delay.clear();
        }
    }
    fn settings(&mut self, value: VocalSettings) {
        if self.controls.muted != value.muted {
            self.reader.restart(&self.mic);
        }
        if self.controls.muted != value.muted
            || self.controls.monitor != value.monitor
            || (self.controls.echo != 0. && value.echo == 0.)
            || (self.controls.reverb != 0. && value.reverb == 0.)
        {
            self.clear();
        }
        self.controls = value;
    }
    fn flush(&mut self, shared: &Shared) {
        if self.used == 0 {
            return;
        }
        if let Some(writer) = &self.writer {
            if !writer.push(&self.block, self.used) {
                shared.lost.fetch_add(1, Relaxed);
            } else {
                shared.frames.fetch_add(self.used as u64, Relaxed);
            }
        }
        self.used = 0;
    }
    fn frame(&mut self, music: [f32; 2], shared: &Shared) -> [f32; 2] {
        let p = self.controls;
        let before = self.reader.lost;
        let sample = self.reader.next(&self.mic);
        let dry = if p.muted { 0. } else { sample * p.gain };
        let mut wet = dry;
        if p.echo > 0. {
            wet += p.echo * self.echo.push(dry, 0.34);
        }
        if p.reverb > 0. {
            for delay in &mut self.room {
                wet += p.reverb * 0.25 * delay.push(dry, 0.68);
            }
        }
        let music = music.map(|s| s * p.music);
        if self.writer.is_some() {
            if self.reader.lost != before {
                shared.lost.fetch_add(1, Relaxed);
            }
            self.block[self.used] = Frame { dry, wet, music };
            self.used += 1;
            if self.used == BLOCK {
                self.flush(shared);
            }
        }
        let monitor = if p.monitor { wet } else { 0. };
        music.map(|s| (s + monitor).clamp(-1., 1.))
    }
}

#[derive(Default)]
struct Shared {
    active: AtomicBool,
    paused: AtomicBool,
    output: AtomicU64,
    boundary: AtomicBool,
    lost: AtomicU64,
    frames: AtomicU64,
    mix: Mutex<Option<Box<Mix>>>,
}

#[derive(Default)]
pub(crate) struct Vocal {
    shared: Arc<Shared>,
    device: Option<input::Device>,
    recording: bool,
    writer_failed: Option<Arc<AtomicBool>>,
    last_count: u64,
    changed: Option<Instant>,
    error: Option<String>,
    notice: Option<String>,
}

impl Vocal {
    pub fn active(&self) -> bool {
        self.device.is_some()
    }

    pub fn execute(&mut self, action: Action, s: &PlayerSnapshot) -> Result<VocalStatus> {
        match action {
            Action::Enable(id, token) => {
                ensure!(
                    !self.active() && !id.is_empty() && token != 0,
                    "Select one microphone"
                );
                ensure!(
                    input::foreground(),
                    "Bring CrossAmp to the foreground before enabling the microphone"
                );
                let device = input::open(&id, token)?;
                *self.shared.mix.lock().unwrap() = Some(Box::new(Mix::new(device.input.clone())));
                self.device = Some(device);
                self.last_count = 0;
                self.changed = Some(Instant::now());
                self.shared.lost.store(0, Release);
                self.shared.frames.store(0, Release);
                self.shared.boundary.store(false, Release);
                self.shared.paused.store(false, Release);
                self.shared.active.store(true, Release);
                self.notice = None;
                self.error = None;
            }
            Action::Settings(settings) => {
                settings.validate()?;
                ensure!(self.active(), "Enable a microphone first");
                self.shared
                    .mix
                    .lock()
                    .unwrap()
                    .as_mut()
                    .unwrap()
                    .settings(settings);
            }
            Action::Record {
                root,
                dry,
                mix,
                compensation_ms,
            } => {
                ensure!(
                    self.active() && !self.recording,
                    "Enable a microphone and finish the previous take"
                );
                ensure!(
                    s.status == "playing"
                        && s.duration_ms > 0
                        && s.transition_phase != "overlapping"
                        && matches!(
                            crate::media_source::MediaSource::parse(&s.path)?,
                            crate::media_source::MediaSource::LocalFile(_)
                        ),
                    "Play a local recording before starting a take"
                );
                let spec = takes::Spec {
                    source: s.path.clone(),
                    start_ms: s.position_ms,
                    tempo: s.practice.map_or(100, |p| p.tempo_percent),
                    semitones: s.practice.map_or(0, |p| p.semitones),
                    compensation_ms,
                    dry,
                    mix,
                };
                let writer = Writer::start(Path::new(&root), spec)?;
                self.writer_failed = Some(writer.failed.clone());
                let mut slot = self.shared.mix.lock().unwrap();
                let m = slot.as_mut().unwrap();
                m.clear();
                m.reader.restart(&m.mic);
                m.used = 0;
                self.shared.frames.store(0, Release);
                self.shared.lost.store(0, Release);
                m.writer = Some(writer);
                self.recording = true;
                self.notice = None;
                self.error = None;
            }
            Action::Finish => self.finish(false),
            Action::Disable => self.disable(None),
            Action::Status => {}
        }
        Ok(VocalStatus {
            active: self.active(),
            recording: self.recording,
            level: self.device.as_ref().map_or(0., |d| d.input.level()),
            frames: self.shared.frames.load(Acquire),
            dropouts: self.shared.lost.load(Acquire),
            error: self.error.take(),
            notice: self.notice.take(),
        })
    }

    pub fn finish(&mut self, incomplete: bool) {
        if !self.recording {
            return;
        }
        self.recording = false;
        self.writer_failed = None;
        let writer = {
            let mut slot = self.shared.mix.lock().unwrap();
            let m = slot.as_mut().unwrap();
            m.flush(&self.shared);
            m.clear();
            m.writer.take().unwrap()
        };
        let lost = self.shared.lost.load(Acquire);
        match writer.finish(lost, incomplete || lost > 0) {
            Ok(id) => {
                self.notice = Some(if incomplete || lost > 0 {
                    format!("Take {id} saved with interruptions. Check it before exporting.")
                } else {
                    format!("Take {id} saved.")
                })
            }
            Err(err) => {
                self.error = Some(format!(
                    "Could not finish the take. Check recordings for recovery. {err:#}"
                ))
            }
        }
    }

    pub fn disable(&mut self, reason: Option<&str>) {
        if !self.active() {
            return;
        }
        self.shared.active.store(false, Release);
        if let Some(d) = self.device.take() {
            d.input.enabled.store(false, Release);
        }
        if let Some(msg) = reason {
            self.error = Some(msg.to_owned());
        }
        self.finish(reason.is_some());
        self.shared.mix.lock().unwrap().take();
    }

    pub fn set_paused(&self, paused: bool) {
        if self.shared.paused.swap(paused, AcqRel) == paused {
            return;
        }
        if let Some(m) = self.shared.mix.lock().unwrap().as_mut() {
            m.reader.restart(&m.mic);
            m.clear();
        }
    }

    pub fn check(&mut self) {
        let Some(device) = &self.device else {
            return;
        };
        let count = device.input.count();
        if self.last_count != count {
            self.last_count = count;
            self.changed = Some(Instant::now());
        }
        let timeout = if cfg!(target_os = "android") && count == 0 {
            90
        } else {
            3
        };
        if !input::foreground() {
            self.disable(Some(
                "Microphone stopped when CrossAmp left the foreground.",
            ));
        } else if device.input.failed.load(Acquire)
            || self
                .changed
                .is_some_and(|t| t.elapsed() > Duration::from_secs(timeout))
        {
            self.disable(Some(
                "Microphone input stopped. Select an available input and enable it again.",
            ));
        } else if self.shared.boundary.load(Acquire) {
            // Keep the gate closed until the next Enable. The device callback
            // may consume a successor while the owner is shutting down input.
            self.disable(None);
        } else if self.recording {
            if self
                .writer_failed
                .as_ref()
                .is_some_and(|failed| failed.load(Acquire))
            {
                self.finish(true);
            }
        }
    }

    pub fn wrap<S: Source<Item = f32>>(
        &self,
        source: S,
        synthetic: Arc<AtomicU64>,
        boundary: Arc<AtomicU64>,
    ) -> VocalSource<S> {
        let epoch = self.shared.output.fetch_add(1, AcqRel) + 1;
        VocalSource {
            source,
            shared: self.shared.clone(),
            synthetic,
            boundary,
            epoch,
            right: None,
            bypass_right: false,
        }
    }
}

pub(crate) struct VocalSource<S> {
    source: S,
    shared: Arc<Shared>,
    synthetic: Arc<AtomicU64>,
    boundary: Arc<AtomicU64>,
    epoch: u64,
    right: Option<f32>,
    bypass_right: bool,
}
impl<S: Source<Item = f32>> Iterator for VocalSource<S> {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        if let Some(sample) = self.right.take() {
            return Some(sample);
        }
        if self.bypass_right
            || !self.shared.active.load(Acquire)
            || self.shared.output.load(Acquire) != self.epoch
        {
            self.bypass_right = !self.bypass_right;
            return self.source.next();
        }
        let before = self.synthetic.load(Relaxed);
        let old = self.boundary.load(Relaxed);
        let left = self.source.next()?;
        let right = self.source.next().unwrap_or(0.);
        self.right = Some(right);
        if self.boundary.load(Relaxed) != old {
            self.shared.boundary.store(true, Release);
        }
        if self.shared.boundary.load(Acquire) || self.shared.paused.load(Acquire) {
            return Some(left);
        }
        if self.synthetic.load(Relaxed) != before {
            return Some(left);
        }
        let Ok(mut slot) = self.shared.mix.try_lock() else {
            self.shared.lost.fetch_add(1, Relaxed);
            return Some(left);
        };
        let Some(m) = slot.as_mut() else {
            return Some(left);
        };
        if !m.mic.enabled.load(Acquire) || m.mic.failed.load(Acquire) {
            return Some(left);
        }
        let frame = m.frame([left, right], &self.shared);
        self.right = Some(frame[1]);
        Some(frame[0])
    }
}
impl<S: Source<Item = f32>> Source for VocalSource<S> {
    fn current_span_len(&self) -> Option<usize> {
        None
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
}
