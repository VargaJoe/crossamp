// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! Local streaming audio. CPAL's device handle and rodio's player are created,
//! used, and dropped on the owner thread, never in a Flutter bridge worker.
use crate::api::player::{AudioOutputDevice, PlayerSnapshot, PracticeSettings};
use crate::media_source::{AudioDecoder, MediaSource};
use anyhow::{anyhow, bail, Context, Result};
use rodio::{Decoder, MixerDeviceSink, Player, Source};
use std::{
    fs::File,
    io::BufReader,
    path::Path,
    sync::{mpsc, Arc, Mutex, OnceLock},
    time::Duration,
};

#[path = "output_devices.rs"]
mod output_devices;

pub(crate) enum Command {
    Vocal(
        crate::vocal::Action,
        mpsc::Sender<Result<crate::api::vocal::VocalStatus>>,
    ),
    Load(String),
    Play,
    Pause,
    Stop,
    Seek(u64),
    Volume(f64),
    Balance(f64),
    OutputDevices(mpsc::Sender<Result<Vec<AudioOutputDevice>>>),
    OutputDevice(Option<String>),
    Queue(crate::gapless::Queue),
    Transition(crate::gapless::TransitionConfig),
    Karaoke(bool),
    KaraokeGuide(String, f64),
    Practice(String, PracticeSettings),
    Next,
    Previous,
    Snapshot,
    Visualizer(mpsc::Sender<Vec<f32>>),
    Equalizer {
        enabled: bool,
        preamp_db: f64,
        bands_db: Vec<f64>,
    },
}

type Reply = mpsc::Sender<Result<PlayerSnapshot>>;
type Request = (Command, Reply);
static OWNER: OnceLock<Result<mpsc::SyncSender<Request>, String>> = OnceLock::new();

pub(crate) fn request(command: Command) -> Result<PlayerSnapshot> {
    let owner = OWNER.get_or_init(|| {
        let (tx, rx) = mpsc::sync_channel::<Request>(32);
        std::thread::Builder::new()
            .name("crossamp-audio".into())
            .spawn(move || {
                let mut engine = Engine::default();
                loop {
                    let (command, reply) = if engine.vocal.active() {
                        match rx.recv_timeout(Duration::from_millis(100)) {
                            Ok(pair) => pair,
                            Err(mpsc::RecvTimeoutError::Disconnected) => break,
                            Err(mpsc::RecvTimeoutError::Timeout) => {
                                engine.refresh();
                                continue;
                            }
                        }
                    } else {
                        let Ok(pair) = rx.recv() else {
                            break;
                        };
                        pair
                    };
                    let result = engine.execute(command);
                    let _ = reply.send(result);
                }
            })
            .map_err(|e| format!("Cannot start audio thread: {e}"))?;
        Ok(tx)
    });
    let owner = owner.as_ref().map_err(|e| anyhow!(e.clone()))?;
    let (reply, result) = mpsc::channel();
    owner
        .try_send((command, reply))
        .map_err(|error| match error {
            mpsc::TrySendError::Full(_) => anyhow!("Audio command queue is busy; retry the action"),
            mpsc::TrySendError::Disconnected(_) => {
                anyhow!("Audio thread stopped; restart CrossAmp")
            }
        })?;
    result
        .recv()
        .context("Audio thread stopped before completing the action")?
}

pub(crate) fn output_devices() -> Result<Vec<AudioOutputDevice>> {
    let (reply, result) = mpsc::channel();
    request(Command::OutputDevices(reply))?;
    result
        .recv()
        .context("Audio thread stopped before listing outputs")?
}

impl Default for PlayerSnapshot {
    fn default() -> Self {
        Self {
            path: String::new(),
            practice: None,
            title: String::new(),
            stream_title: None,
            duration_ms: 0,
            position_ms: 0,
            source_generation: 0,
            source_advancing: false,
            source_uncertainty_ms: 1,
            volume: 0.75,
            balance: 0.,
            sample_rate: None,
            channels: None,
            bitrate_kbps: None,
            status: "stopped".into(),
            error: None,
            transition_mode: "original".into(),
            transition_phase: "idle".into(),
            transition_progress: 0.,
            transition_outgoing_path: String::new(),
            transition_incoming_path: String::new(),
            transition_notice: None,
        }
    }
}

#[derive(Default)]
struct Engine {
    vocal: crate::vocal::Vocal,
    // Drop the player before its output device.
    player: Option<Player>,
    output: Option<MixerDeviceSink>,
    // None means resolve the current system default whenever reopening. An
    // explicit endpoint remains selected after disconnection; never substitute.
    output_device_id: Option<String>,
    stream_error: Arc<Mutex<Option<String>>>,
    snapshot: PlayerSnapshot,
    equalizer: Arc<Mutex<EqSettings>>,
    visualizer: crate::visualizer::Analyzer,
    queue: crate::gapless::Queue,
    transition: crate::gapless::TransitionConfig,
    // Some means karaoke is active; transition is the effective Original
    // policy, while this slot always contains the latest normal preference.
    karaoke_transition: Option<crate::gapless::TransitionConfig>,
    gapless: Option<crate::gapless::Control>,
}

impl Engine {
    fn ensure_output(&mut self) -> Result<()> {
        if self.output.is_none() {
            self.output = Some(output_devices::open_playback(
                self.output_device_id.as_deref(),
                self.stream_error.clone(),
            )?);
        }
        Ok(())
    }

    fn set_output_device(&mut self, id: Option<String>) -> Result<()> {
        // Candidate errors have their own mailbox: a failed candidate must not
        // tear down the still-working old route during the next refresh.
        let errors = Arc::new(Mutex::new(None));
        let output = output_devices::open_selected(id.as_deref(), errors.clone())?;
        // The new output contains no source yet. Pause only after opening it
        // succeeds, then take the final finite position before decoder reopen.
        let status = self.freeze_for_output_switch();
        let prepared = match self.prepare_output_source() {
            Ok(prepared) => prepared,
            Err(error) => {
                self.restore_output_transport(&status);
                return Err(error.context(
                    "Cannot restore playback on the new output; the previous output was retained",
                ));
            }
        };
        if let Some(error) = errors.lock().ok().and_then(|mut slot| slot.take()) {
            self.restore_output_transport(&status);
            bail!("{error}; the previous output was retained");
        }

        // Drop the old audible owner before starting the new player. Source
        // preparation and every fallible operation happened before this point.
        self.player.take();
        self.gapless.take();
        self.output.take();
        self.output = Some(output);
        self.output_device_id = id;
        self.stream_error = errors;
        if let Some((source, control)) = prepared {
            let player = Player::connect_new(self.output.as_ref().unwrap().mixer());
            self.install_source(player, source, control);
        } else {
            self.invalidate_source_clock();
            self.clear_transition();
            self.visualizer.capture.reset();
        }
        self.restore_output_transport(&status);
        Ok(())
    }

    fn freeze_for_output_switch(&mut self) -> String {
        if self.snapshot.status == "playing" {
            if let Some(player) = &self.player {
                player.pause();
            }
            if let Some(control) = &self.gapless {
                control.set_paused(true);
            }
            self.refresh_source(false);
            // A source which reached EOF in the last callback stays ended.
            if self.snapshot.status == "playing" {
                self.snapshot.status = "paused".into();
                return "playing".into();
            }
        }
        self.snapshot.status.clone()
    }

    fn restore_output_transport(&mut self, status: &str) {
        let playing = status == "playing";
        // Manual navigation can start the next source directly from Pause.
        // Open the vocal tap before the first real frame in every play path.
        self.vocal.set_paused(!playing);
        if let Some(control) = &self.gapless {
            control.set_paused(!playing);
        }
        if let Some(player) = &self.player {
            if playing {
                player.play();
            } else {
                player.pause();
            }
        }
        self.snapshot.status = status.into();
    }

    fn prepare_output_source(
        &self,
    ) -> Result<Option<(crate::gapless::Stream, crate::gapless::Control)>> {
        // Stop deliberately discards the decoder, and ended playback should
        // still replay from zero. Neither state needs to reopen a deleted file
        // merely to select an output for its next Play.
        if self.player.is_none() || self.snapshot.status == "ended" {
            return Ok(None);
        }
        let position_ms = if self.snapshot.duration_ms > 0 {
            bounded_position(self.snapshot.position_ms, self.snapshot.duration_ms)
        } else {
            // Live and unknown-length sources have no supported seek target.
            0
        };
        let (source, control) = crate::gapless::Stream::prepare_configured(
            &self.snapshot.path,
            open_decoder(&self.snapshot.path)?,
            self.queue.clone(),
            position_ms,
            self.transition.clone(),
            true,
            self.snapshot.practice,
        )?;
        control.set_paused(true);
        Ok(Some((source, control)))
    }

    fn execute(&mut self, command: Command) -> Result<PlayerSnapshot> {
        self.refresh();
        if self.vocal.active() {
            match &command {
                Command::Stop | Command::OutputDevice(_) => self.vocal.disable(None),
                Command::Load(_)
                | Command::Next
                | Command::Previous
                | Command::Seek(_)
                | Command::Practice(..)
                | Command::Karaoke(true) => self.vocal.finish(false),
                Command::Pause => self.vocal.set_paused(true),
                _ => {}
            }
        }
        match command {
            Command::Vocal(action, reply) => {
                let _ = reply.send(self.vocal.execute(action, &self.snapshot));
                return Ok(self.snapshot.clone());
            }
            Command::Snapshot => return Ok(self.snapshot.clone()),
            Command::OutputDevices(reply) => {
                let _ = reply.send(output_devices::list());
                return Ok(self.snapshot.clone());
            }
            Command::OutputDevice(id) => self.set_output_device(id)?,
            Command::Karaoke(active) => self.set_karaoke(active)?,
            Command::KaraokeGuide(path, gain) => {
                crate::karaoke::set_gain(Path::new(&path), gain)?;
                return Ok(self.snapshot.clone());
            }
            Command::Practice(path, settings) => self.set_practice(&path, settings)?,
            Command::Visualizer(reply) => {
                let bands = if self.snapshot.status == "playing" {
                    self.visualizer.bands()
                } else {
                    vec![0.; crate::visualizer::BANDS]
                };
                let _ = reply.send(bands);
                return Ok(self.snapshot.clone());
            }
            Command::Load(path) => {
                // Validate before replacing a playing track, so bad selections
                // leave the existing track and playback intact.
                let decoder = open_decoder(&path)?;
                let duration_ms = decoder.total_duration().map(millis).unwrap_or(0);
                self.ensure_output()?;
                self.replace_source(&path, decoder, 0)?;
                self.snapshot.path = path.clone();
                self.snapshot.title = track_title(&path);
                self.snapshot.duration_ms = duration_ms;
                self.snapshot.position_ms = 0;
                self.snapshot.status = "stopped".into();
            }
            Command::Play => {
                self.require_track()?;
                if self.snapshot.status == "ended" || self.player.is_none() {
                    self.reload()?;
                }
                self.restore_output_transport("playing");
            }
            Command::Pause => {
                if let Some(player) = &self.player {
                    player.pause();
                    if self.snapshot.status == "playing" {
                        if let Some(control) = &self.gapless {
                            control.set_paused(true);
                        }
                        self.refresh();
                        if self.snapshot.status == "playing" {
                            self.snapshot.status = "paused".into();
                        }
                    }
                }
            }
            Command::Stop => {
                self.snapshot.practice = None;
                // Clearing is immediate and also succeeds if the original file
                // has subsequently disappeared. Reopen only on the next play.
                self.player.take();
                self.gapless.take();
                self.snapshot.position_ms = 0;
                self.snapshot.status = "stopped".into();
                self.invalidate_source_clock();
                self.clear_transition();
            }
            Command::Seek(position_ms) => {
                self.require_track()?;
                if self.snapshot.duration_ms == 0 {
                    bail!("Seek is unavailable for live or unknown-length audio");
                }
                let target = bounded_position(position_ms, self.snapshot.duration_ms);
                let target = self
                    .snapshot
                    .practice
                    .map_or(target, |p| p.constrain(target));
                let resume = self.snapshot.status == "playing";
                // Seek and reopen off the device callback, invalidating all
                // prepared successors without relying on Rodio's callback seek.
                let path = self.snapshot.path.clone();
                let decoder = open_decoder(&path)?;
                self.ensure_output()?;
                self.replace_source_at(&path, decoder, target, true)?;
                self.snapshot.position_ms = target;
                if self.snapshot.duration_ms > 0 && target == self.snapshot.duration_ms {
                    self.restore_output_transport("ended");
                } else if resume {
                    self.restore_output_transport("playing");
                } else {
                    self.restore_output_transport("paused");
                }
            }
            Command::Equalizer {
                enabled,
                preamp_db,
                bands_db,
            } => {
                let settings = EqSettings::validated(enabled, preamp_db, bands_db)?;
                let mut slot = self
                    .equalizer
                    .lock()
                    .map_err(|_| anyhow!("Equalizer state is unavailable"))?;
                *slot = EqSettings {
                    balance: slot.balance,
                    ..settings
                };
            }
            Command::Volume(volume) => {
                if !volume.is_finite() || !(0.0..=1.0).contains(&volume) {
                    bail!("Volume must be a finite number between 0 and 1");
                }
                self.snapshot.volume = volume;
                if let Some(player) = &self.player {
                    player.set_volume(volume as f32);
                }
            }
            Command::Balance(balance) => {
                if !balance.is_finite() || !(-1.0..=1.0).contains(&balance) {
                    bail!("Balance must be a finite number between -1 and 1");
                }
                self.equalizer
                    .lock()
                    .map_err(|_| anyhow!("Audio settings are unavailable"))?
                    .balance = balance;
                self.snapshot.balance = balance;
            }
            Command::Transition(config) => {
                if let Some(saved) = &mut self.karaoke_transition {
                    *saved = config;
                } else {
                    self.apply_transition(config);
                }
            }
            Command::Queue(queue) => {
                crate::gapless::validate_queue(&queue)?;
                if let Some(control) = &self.gapless {
                    control.set_queue(queue.clone());
                    self.refresh();
                }
                self.queue = queue;
            }
            Command::Next | Command::Previous => {
                let previous = matches!(command, Command::Previous);
                let mut random = std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap_or_default()
                    .as_nanos() as u64
                    | 1;
                if let Some(path) =
                    self.queue
                        .select_manual(&self.snapshot.path, previous, &mut random)
                {
                    let decoder = open_decoder(&path)?;
                    self.ensure_output()?;
                    self.replace_source(&path, decoder, 0)?;
                    self.snapshot.path = path.clone();
                    self.snapshot.title = track_title(&path);
                    self.snapshot.position_ms = 0;
                    self.restore_output_transport("playing");
                }
            }
        }
        if self.snapshot.status != "playing" {
            self.visualizer.capture.reset();
        }
        self.snapshot.error = None;
        self.refresh();
        Ok(self.snapshot.clone())
    }

    fn require_track(&self) -> Result<()> {
        if self.snapshot.path.is_empty() {
            bail!("Open a local audio file first");
        }
        Ok(())
    }

    fn apply_transition(&mut self, config: crate::gapless::TransitionConfig) {
        self.transition = config.clone();
        self.snapshot.transition_mode = config.mode.clone();
        if let Some(control) = &self.gapless {
            control.set_transition(config);
        }
    }

    fn invalidate_source_clock(&mut self) {
        self.snapshot.source_generation = crate::gapless::next_source_generation();
        self.snapshot.source_advancing = false;
        self.snapshot.source_uncertainty_ms = 1;
    }

    fn set_practice(&mut self, path: &str, settings: PracticeSettings) -> Result<()> {
        self.require_track()?;
        if self.snapshot.path != path
            || !matches!(MediaSource::parse(path)?, MediaSource::LocalFile(_))
        {
            bail!("Choose the currently playing local recording");
        }
        settings.validate(self.snapshot.duration_ms)?;
        let next = (!settings.neutral()).then_some(settings);
        if self.snapshot.practice == next {
            return Ok(());
        }
        if !matches!(self.snapshot.status.as_str(), "playing" | "paused") {
            if next.is_none() {
                self.snapshot.practice = None;
                return Ok(());
            }
            bail!("Play or pause a local recording before practicing");
        }
        let status = self.freeze_for_output_switch();
        let result = (|| {
            if self.snapshot.path != path || status == "ended" {
                bail!("The recording changed while preparing practice");
            }
            let old = self.snapshot.practice;
            let changed_range =
                old.map(|p| (p.start_ms, p.end_ms)) != Some((settings.start_ms, settings.end_ms));
            let position = if changed_range && settings.end_ms != 0 {
                u64::from(settings.start_ms)
            } else {
                settings.constrain(self.snapshot.position_ms)
            };
            let decoder = open_decoder(path)?;
            self.ensure_output()?;
            let (source, control) = crate::gapless::Stream::prepare_configured(
                path,
                decoder,
                self.queue.clone(),
                position,
                self.transition.clone(),
                true,
                next,
            )?;
            let player = Player::connect_new(self.output.as_ref().unwrap().mixer());
            self.install_source(player, source, control);
            self.snapshot.practice = next;
            Ok(())
        })();
        self.restore_output_transport(&status);
        result
    }

    fn set_karaoke(&mut self, active: bool) -> Result<()> {
        if active == self.karaoke_transition.is_some() {
            return Ok(());
        }
        if !active {
            let saved = self.karaoke_transition.take().unwrap();
            self.apply_transition(saved);
            return Ok(());
        }

        let prepared = self.prepare_karaoke_source().and_then(|prepared| {
            if prepared.is_some() {
                self.ensure_output()?;
            }
            Ok(prepared)
        });
        match prepared {
            Ok(Some((source, control))) => {
                let player = Player::connect_new(self.output.as_ref().unwrap().mixer());
                self.install_source(player, source, control);
                Ok(())
            }
            Ok(None) => Ok(()),
            Err(error) => {
                self.snapshot.error = Some(format!("Cannot enter karaoke: {error:#}"));
                Err(error.context("Cannot enter karaoke; playback remains paused"))
            }
        }
    }

    fn prepare_karaoke_source(
        &mut self,
    ) -> Result<Option<(crate::gapless::Stream, crate::gapless::Control)>> {
        // Gate the source before capturing its currently visible occurrence.
        // Reopening then removes both halves of an overlap and all lookahead;
        // a failed reopen must never resume the old, mixed source.
        self.freeze_for_output_switch();
        self.karaoke_transition = Some(self.transition.clone());
        self.snapshot.practice = None;
        self.transition = crate::gapless::TransitionConfig::default();
        self.snapshot.transition_mode = "original".into();
        self.player.take();
        self.gapless.take();
        self.invalidate_source_clock();
        self.clear_transition();
        self.visualizer.capture.reset();
        if self.snapshot.path.is_empty() {
            return Ok(None);
        }
        self.snapshot.status = "paused".into();
        let path = self.snapshot.path.clone();
        let position = bounded_position(self.snapshot.position_ms, self.snapshot.duration_ms);
        let prepared = crate::gapless::Stream::prepare_with_transition(
            &path,
            open_decoder(&path)?,
            self.queue.clone(),
            position,
            self.transition.clone(),
            true,
        )?;
        prepared.1.set_paused(true);
        Ok(Some(prepared))
    }

    fn replace_source(
        &mut self,
        path: &str,
        decoder: AudioDecoder,
        position_ms: u64,
    ) -> Result<()> {
        self.replace_source_at(path, decoder, position_ms, false)
    }

    fn replace_source_at(
        &mut self,
        path: &str,
        decoder: AudioDecoder,
        position_ms: u64,
        explicit_seek: bool,
    ) -> Result<()> {
        let practice = if explicit_seek {
            self.snapshot.practice
        } else {
            None
        };
        let (source, control) = crate::gapless::Stream::prepare_configured(
            path,
            decoder,
            self.queue.clone(),
            position_ms,
            self.transition.clone(),
            explicit_seek,
            practice,
        )?;
        let player = Player::connect_new(self.output.as_ref().unwrap().mixer());
        self.install_source(player, source, control);
        self.snapshot.practice = practice;
        Ok(())
    }

    fn install_source(
        &mut self,
        player: Player,
        source: crate::gapless::Stream,
        control: crate::gapless::Control,
    ) {
        player.pause();
        control.set_paused(true);
        player.set_volume(self.snapshot.volume as f32);
        self.visualizer.capture = Arc::default();
        let synthetic_samples = source.synthetic_samples();
        let recording_epoch = source.recording_epoch.clone();
        player.append(
            crate::visualizer::Analyzed::new(
                self.vocal.wrap(
                    Equalized::new(source, self.equalizer.clone()),
                    synthetic_samples.clone(),
                    recording_epoch,
                ),
                self.visualizer.capture.clone(),
            )
            .with_synthetic_samples(synthetic_samples),
        );
        self.player = Some(player);
        self.adopt_prepared_control(control);
    }

    fn adopt_prepared_control(&mut self, control: crate::gapless::Control) {
        self.gapless = Some(control);
        // A seek installs a new source even when playback remains paused. The
        // paused snapshot belongs to the old source and must not hide this
        // source's position, identity, or cleared overlap telemetry.
        self.refresh_source(true);
    }

    fn reload(&mut self) -> Result<()> {
        let decoder = open_decoder(&self.snapshot.path)?;
        self.ensure_output()?;
        let path = self.snapshot.path.clone();
        self.replace_source(&path, decoder, 0)?;
        self.snapshot.position_ms = 0;
        Ok(())
    }

    fn clear_transition(&mut self) {
        self.snapshot.transition_phase = "idle".into();
        self.snapshot.transition_progress = 0.;
        self.snapshot.transition_outgoing_path.clear();
        self.snapshot.transition_incoming_path.clear();
        self.snapshot.transition_notice = None;
    }

    fn refresh(&mut self) {
        self.vocal.check();
        self.refresh_source(false);
        crate::community_pcm::transport(self.snapshot.status == "playing");
    }

    fn refresh_source(&mut self, source_replaced: bool) {
        // Installation happens inside transport commands which still need the
        // prepared player. Defer asynchronous device failure teardown until
        // their ordinary final refresh, after those player operations finish.
        let error = if source_replaced {
            None
        } else {
            self.stream_error
                .lock()
                .ok()
                .and_then(|mut slot| slot.take())
        };
        if let Some(error) = error {
            self.vocal
                .disable(Some("Microphone stopped after output loss."));
            self.snapshot.practice = None;
            self.player.take();
            self.gapless.take();
            self.output.take();
            self.snapshot.status = "stopped".into();
            self.snapshot.position_ms = 0;
            self.invalidate_source_clock();
            self.clear_transition();
            self.snapshot.error = Some(error);
            return;
        }
        if let Some(control) = &self.gapless {
            let view = control.view();
            // Rodio observes Player.pause on a later callback. Freeze the
            // captured paused view; a final in-flight half-frame is inaudible
            // UI progress. Queue removal must still be observed while paused.
            if self.snapshot.status == "paused" && !view.stopped && !source_replaced {
                self.snapshot.source_advancing = false;
                self.snapshot.source_uncertainty_ms = 1;
                // Remote input telemetry can arrive while paused. Keep it tied
                // to the frozen snapshot's source even if a final callback
                // half-frame crossed the overlap midpoint after Pause.
                if view.path == self.snapshot.path {
                    self.snapshot.sample_rate = view.input_format.sample_rate;
                    self.snapshot.channels = view.input_format.channels;
                    self.snapshot.bitrate_kbps = view.input_format.bitrate_kbps;
                    self.snapshot.stream_title = view.stream_title;
                }
                return;
            }
            self.snapshot.sample_rate = view.input_format.sample_rate;
            self.snapshot.channels = view.input_format.channels;
            self.snapshot.bitrate_kbps = view.input_format.bitrate_kbps;
            self.snapshot.stream_title = view.stream_title;
            self.snapshot.transition_mode = view.transition_mode;
            self.snapshot.transition_phase = view.transition_phase;
            self.snapshot.transition_progress = view.transition_progress;
            self.snapshot.transition_outgoing_path = view.transition_outgoing_path;
            self.snapshot.transition_incoming_path = view.transition_incoming_path;
            self.snapshot.transition_notice = view.transition_notice;
            self.snapshot.path = view.path;
            self.snapshot.title = track_title(&self.snapshot.path);
            self.snapshot.duration_ms = view.duration_ms;
            self.snapshot.position_ms = bounded_position(view.position_ms, view.duration_ms);
            self.snapshot.source_generation = view.source_generation;
            self.snapshot.source_advancing =
                self.snapshot.status == "playing" && view.source_advancing;
            self.snapshot.source_uncertainty_ms = if self.snapshot.source_advancing {
                view.source_uncertainty_ms
            } else {
                1
            };
            if view.stopped {
                self.vocal.disable(None);
                self.snapshot.practice = None;
                self.player.take();
                self.gapless.take();
                self.snapshot.status = "stopped".into();
                self.snapshot.position_ms = 0;
                self.invalidate_source_clock();
                self.clear_transition();
            } else if view.ended {
                self.vocal.finish(view.error.is_some());
                self.snapshot.practice = None;
                self.snapshot.status = "ended".into();
                self.snapshot.error = view.error;
                if self.snapshot.duration_ms > 0 && self.transition.original() {
                    self.snapshot.position_ms = self.snapshot.duration_ms;
                }
            }
        } else if let Some(player) = &self.player {
            if self.snapshot.status == "playing" {
                if player.empty() {
                    self.snapshot.status = "ended".into();
                    if self.snapshot.duration_ms > 0 {
                        self.snapshot.position_ms = self.snapshot.duration_ms;
                    }
                } else {
                    self.snapshot.position_ms =
                        bounded_position(millis(player.get_pos()), self.snapshot.duration_ms);
                }
            }
        }
    }
}

fn millis(duration: Duration) -> u64 {
    duration.as_millis().min(u64::MAX as u128) as u64
}

fn bounded_position(position: u64, duration: u64) -> u64 {
    if duration == 0 {
        position
    } else {
        position.min(duration)
    }
}

fn track_title(path: &str) -> String {
    let local = match MediaSource::parse(path) {
        Ok(MediaSource::HttpMedia(url) | MediaSource::LiveStream(url)) => {
            if let Ok(url) = url::Url::parse(&url) {
                return url.host_str().unwrap_or("Remote audio").into();
            }
            return "Remote audio".into();
        }
        Ok(MediaSource::LocalFile(local)) => local,
        Err(_) => path.into(),
    };
    Path::new(&local)
        .file_stem()
        .unwrap_or_default()
        .to_string_lossy()
        .into_owned()
}

pub(crate) fn open_decoder(path: &str) -> Result<AudioDecoder> {
    open_decoder_with_remote(path, None)
}
pub(crate) fn open_decoder_with_remote(
    path: &str,
    remote: Option<Arc<crate::remote::RemoteState>>,
) -> Result<AudioDecoder> {
    let local = match MediaSource::parse(path)? {
        MediaSource::HttpMedia(url) => {
            return Ok(AudioDecoder::Remote(
                crate::remote::RemoteDecoder::open_with_state(url, false, remote)?,
            ))
        }
        MediaSource::LiveStream(url) => {
            return Ok(AudioDecoder::Remote(
                crate::remote::RemoteDecoder::open_with_state(url, true, remote)?,
            ))
        }
        MediaSource::LocalFile(local) => local,
    };
    let path = Path::new(&local);
    if !path.is_absolute() {
        bail!("Choose an absolute local audio file path");
    }
    let file =
        File::open(path).with_context(|| format!("Cannot open audio file {}", path.display()))?;
    if !file
        .metadata()
        .context("Cannot inspect the audio file")?
        .is_file()
    {
        bail!("Audio path must point to a regular file");
    }
    if crate::karaoke::managed(path) {
        let (backing, guide) = crate::karaoke::open(path, file)?;
        return Ok(AudioDecoder::Karaoke(backing, guide));
    }
    let len = file.metadata()?.len();
    let decoder = Decoder::builder()
        .with_data(BufReader::new(file))
        .with_byte_len(len)
        .with_gapless(true)
        .build()
        .context("Cannot decode audio; use a valid MP3, FLAC, WAV, or OGG Vorbis file")?;
    if decoder.channels().get() > 2 {
        bail!("Audio with more than two channels is not supported; use a mono or stereo file");
    }
    let mut format = crate::metadata::input_format(&local);
    // Decoder values are still the original local input, before UniformSourceIterator.
    format
        .sample_rate
        .get_or_insert(decoder.sample_rate().get());
    format
        .channels
        .get_or_insert(u32::from(decoder.channels().get()));
    Ok(AudioDecoder::Local(decoder, format))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    fn wav() -> Vec<u8> {
        // 100 ms mono 8 kHz, signed 16-bit PCM, a constant nonzero signal.
        let data_len = 800_u32 * 2;
        let mut bytes = Vec::new();
        bytes.extend(b"RIFF");
        bytes.extend((36 + data_len).to_le_bytes());
        bytes.extend(b"WAVEfmt ");
        bytes.extend(16_u32.to_le_bytes());
        bytes.extend(1_u16.to_le_bytes());
        bytes.extend(1_u16.to_le_bytes());
        bytes.extend(8000_u32.to_le_bytes());
        bytes.extend(16000_u32.to_le_bytes());
        bytes.extend(2_u16.to_le_bytes());
        bytes.extend(16_u16.to_le_bytes());
        bytes.extend(b"data");
        bytes.extend(data_len.to_le_bytes());
        for _ in 0..800 {
            bytes.extend(8192_i16.to_le_bytes());
        }
        bytes
    }

    #[test]
    fn decoder_reads_duration_samples_and_seeks_without_an_audio_device() {
        let bytes = wav();
        let mut decoder = Decoder::builder()
            .with_byte_len(bytes.len() as u64)
            .with_data(Cursor::new(bytes))
            .build()
            .unwrap();
        assert_eq!(decoder.total_duration(), Some(Duration::from_millis(100)));
        assert!((decoder.next().unwrap() - 0.25).abs() < 0.001);
        decoder.try_seek(Duration::from_millis(50)).unwrap();
        let remaining = decoder.count();
        assert!(
            (390..=410).contains(&remaining),
            "remaining samples: {remaining}"
        );
    }

    #[test]
    fn decoder_rejects_corrupt_audio() {
        assert!(Decoder::try_from(Cursor::new(b"not audio".to_vec())).is_err());
    }

    #[test]
    fn seeks_clamp_only_when_duration_is_known() {
        assert_eq!(bounded_position(500, 100), 100);
        assert_eq!(bounded_position(50, 100), 50);
        assert_eq!(bounded_position(500, 0), 500);
        assert_eq!(bounded_position(u64::MAX, 100), 100);
    }

    #[test]
    fn empty_player_controls_are_safe_and_invalid_inputs_do_not_change_state() {
        let mut engine = Engine::default();
        assert!(engine.execute(Command::Play).is_err());
        assert!(engine.execute(Command::Seek(20)).is_err());
        for volume in [f64::NAN, f64::INFINITY, -0.1, 1.1] {
            assert!(engine.execute(Command::Volume(volume)).is_err());
            assert_eq!(engine.snapshot.volume, 0.75);
        }
        assert_eq!(engine.execute(Command::Pause).unwrap().status, "stopped");
        assert_eq!(engine.execute(Command::Stop).unwrap().position_ms, 0);
        assert_eq!(engine.execute(Command::Volume(0.0)).unwrap().volume, 0.0);
    }

    #[test]
    fn balance_validates_without_changing_transport_or_equalizer_state() {
        let mut engine = Engine::default();
        for balance in [f64::NAN, f64::INFINITY, -1.1, 1.1] {
            let before = engine.snapshot.clone();
            assert!(engine.execute(Command::Balance(balance)).is_err());
            assert_eq!(engine.snapshot, before);
            assert_eq!(engine.equalizer.lock().unwrap().balance, 0.);
        }
        assert_eq!(
            engine.execute(Command::Balance(-0.5)).unwrap().balance,
            -0.5
        );
        engine
            .execute(Command::Equalizer {
                enabled: true,
                preamp_db: -6.,
                bands_db: vec![0.; 10],
            })
            .unwrap();
        assert_eq!(engine.equalizer.lock().unwrap().balance, -0.5);
        assert_eq!(engine.execute(Command::Snapshot).unwrap().status, "stopped");
    }

    #[test]
    fn occurrence_wrapped_local_decoder_reports_original_mono_format() {
        let path = std::env::temp_dir().join(format!(
            "crossamp-input-metadata-{}.wav",
            std::process::id()
        ));
        std::fs::write(&path, wav()).unwrap();
        {
            let first = format!("crossamp-entry:occurrence-1:{}", path.display());
            let second = format!("crossamp-entry:occurrence-2:{}", path.display());
            let reference: Vec<_> = rodio::source::UniformSourceIterator::new(
                open_decoder(&first).unwrap(),
                2.try_into().unwrap(),
                48_000.try_into().unwrap(),
            )
            .collect();
            let decoder = open_decoder(&first).unwrap();
            assert_eq!(
                decoder.input_format(),
                crate::metadata::InputFormat {
                    sample_rate: Some(8000),
                    channels: Some(1),
                    bitrate_kbps: Some(128)
                }
            );
            assert_eq!(
                track_title(&first),
                path.file_stem().unwrap().to_string_lossy()
            );
            let (source, control) = crate::gapless::Stream::prepare(
                &first,
                decoder,
                crate::gapless::Queue {
                    paths: vec![first.clone(), second.clone()],
                    ..Default::default()
                },
                0,
            )
            .unwrap();
            assert_eq!(source.sample_rate().get(), 48_000);
            assert_eq!(source.channels().get(), 2);
            assert_eq!(control.view().input_format.channels, Some(1));
            let pcm: Vec<_> = Equalized::new(
                source,
                Arc::new(Mutex::new(EqSettings {
                    balance: -1.,
                    ..Default::default()
                })),
            )
            .collect();
            let expected: Vec<_> = reference
                .iter()
                .chain(&reference)
                .enumerate()
                .map(|(index, sample)| if index.is_multiple_of(2) { *sample } else { 0. })
                .collect();
            assert_eq!(
                pcm, expected,
                "both occurrences must produce the full independently resampled reference PCM"
            );
            assert!(pcm.iter().step_by(2).any(|sample| sample.abs() > 0.005));
            assert!(pcm.iter().skip(1).step_by(2).all(|sample| *sample == 0.));
            assert_eq!(control.view().error, None);
            assert_eq!(
                control.view().path,
                second,
                "same file occurrences must remain independently playable"
            );
            assert_eq!(control.view().input_format.sample_rate, Some(8000));
        }
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    #[ignore = "requires qualified FFmpeg; uses a private loopback mono WAV fixture"]
    fn remote_fixture_reports_original_mono_input_while_paused_before_pcm_consumption() {
        use std::io::{Read, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let server = std::thread::spawn(move || {
            let (mut connection, _) = listener.accept().unwrap();
            connection
                .set_read_timeout(Some(Duration::from_secs(10)))
                .unwrap();
            let mut request = Vec::new();
            let mut byte = [0u8; 1];
            while !request.ends_with(b"\r\n\r\n") && request.len() < 8192 {
                if connection.read(&mut byte).unwrap() == 0 {
                    return;
                }
                request.push(byte[0]);
            }
            let data = wav();
            write!(connection, "HTTP/1.1 200 OK\r\nContent-Type: audio/wav\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", data.len()).unwrap();
            connection.write_all(&data).unwrap();
        });
        let path = format!("crossamp-entry:remote-mono:crossamp-http:http://{address}/mono.wav");
        let (source, control) = crate::gapless::Stream::prepare(
            &path,
            open_decoder(&path).unwrap(),
            crate::gapless::Queue::default(),
            0,
        )
        .unwrap();
        control.set_paused(true);
        let mut engine = Engine::default();
        engine.snapshot.status = "paused".into();
        engine.snapshot.sample_rate = Some(44_100);
        engine.snapshot.channels = Some(2);
        engine.adopt_prepared_control(control.clone());
        let deadline = std::time::Instant::now() + Duration::from_secs(12);
        while control.view().input_format.sample_rate.is_none()
            && std::time::Instant::now() < deadline
        {
            std::thread::sleep(Duration::from_millis(10));
        }
        engine.refresh();
        assert_eq!(engine.snapshot.path, path);
        assert_eq!(engine.snapshot.sample_rate, Some(8000));
        assert_eq!(engine.snapshot.channels, Some(1));
        assert_eq!(engine.snapshot.bitrate_kbps, Some(128));
        assert_eq!(engine.snapshot.position_ms, 0);
        assert_eq!(engine.snapshot.status, "paused");
        control.set_paused(false);
        let pcm: Vec<_> = Equalized::new(
            source,
            Arc::new(Mutex::new(EqSettings {
                balance: 1.,
                ..Default::default()
            })),
        )
        .collect();
        assert!(pcm.iter().step_by(2).all(|sample| *sample == 0.));
        assert!(pcm
            .iter()
            .skip(1)
            .step_by(2)
            .any(|sample| sample.abs() > 0.005));
        server.join().unwrap();
    }

    #[test]
    fn bad_load_preserves_the_current_track() {
        let mut engine = Engine::default();
        engine.snapshot.path = "existing.wav".into();
        engine.snapshot.status = "paused".into();
        let before = engine.snapshot.clone();
        assert!(engine
            .execute(Command::Load("https://example.test/audio.mp3".into()))
            .is_err());
        assert_eq!(engine.snapshot, before);
    }

    #[test]
    fn paused_seek_replaces_overlap_telemetry_before_snapshot_freezes_again() {
        let paths: Vec<_> = ["wav", "flac"]
            .iter()
            .map(|extension| {
                format!(
                    "{}/tests/fixtures/tone.{extension}",
                    env!("CARGO_MANIFEST_DIR")
                )
            })
            .collect();
        let queue = crate::gapless::Queue {
            paths: paths.clone(),
            ..Default::default()
        };
        let config = crate::gapless::TransitionConfig::validated("crossfade".into(), 1000).unwrap();
        let (mut source, control) = crate::gapless::Stream::prepare_with_transition(
            &paths[0],
            open_decoder(&paths[0]).unwrap(),
            queue.clone(),
            0,
            config.clone(),
            false,
        )
        .unwrap();
        let mut engine = Engine::default();
        engine.transition = config.clone();
        engine.player = Some(Player::new().0);
        engine.adopt_prepared_control(control.clone());
        engine.snapshot.status = "playing".into();
        for _ in 0..48_000 {
            source.next().unwrap();
            if control.view().transition_progress > 0.1 {
                break;
            }
        }
        // Finish the current stereo frame before taking the paused view.
        source.next();
        let paused = engine.execute(Command::Pause).unwrap();
        assert_eq!(paused.status, "paused");
        assert_eq!(paused.transition_phase, "overlapping");
        assert!(paused.transition_progress > 0.);
        assert!(!paused.transition_incoming_path.is_empty());

        let (replacement, replacement_control) = crate::gapless::Stream::prepare_with_transition(
            &paused.path,
            open_decoder(&paused.path).unwrap(),
            queue,
            100,
            config,
            true,
        )
        .unwrap();
        drop(source);
        // This is the same installation path used by replace_source_at after
        // player_seek prepares its new stream; no audio device is required.
        engine.adopt_prepared_control(replacement_control);
        let sought = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(sought.status, "paused");
        assert_eq!(sought.position_ms, 100);
        assert_ne!(sought.transition_phase, "overlapping");
        assert_eq!(sought.transition_progress, 0.);
        assert!(sought.transition_outgoing_path.is_empty());
        assert!(sought.transition_incoming_path.is_empty());
        assert!(sought.transition_notice.is_none());
        assert_eq!(engine.execute(Command::Snapshot).unwrap(), sought);
        drop(replacement);
    }

    #[test]
    fn prepared_source_adoption_defers_device_failure_until_transport_finishes() {
        let path = format!("{}/tests/fixtures/tone.wav", env!("CARGO_MANIFEST_DIR"));
        let (source, control) = crate::gapless::Stream::prepare(
            &path,
            open_decoder(&path).unwrap(),
            crate::gapless::Queue::default(),
            100,
        )
        .unwrap();
        let mut engine = Engine::default();
        engine.player = Some(Player::new().0);
        engine.snapshot.status = "paused".into();
        *engine.stream_error.lock().unwrap() = Some("synthetic device failure during seek".into());

        engine.adopt_prepared_control(control);
        let generation = engine.snapshot.source_generation;
        assert!(
            engine.player.is_some(),
            "the surrounding seek still needs its prepared player"
        );
        assert!(engine.gapless.is_some());
        assert_eq!(engine.snapshot.position_ms, 100);
        assert!(engine.stream_error.lock().unwrap().is_some());
        // Mirror the remaining transport operation before its final refresh.
        engine.player.as_ref().unwrap().pause();
        let failed = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(failed.status, "stopped");
        assert_ne!(failed.source_generation, generation);
        assert!(!failed.source_advancing);
        assert_eq!(
            failed.error.as_deref(),
            Some("synthetic device failure during seek")
        );
        assert!(engine.player.is_none());
        assert!(engine.gapless.is_none());
        assert!(engine.stream_error.lock().unwrap().is_none());
        drop(source);
    }

    #[test]
    fn playback_progress_eof_pause_and_stop_use_the_actual_source() {
        let (player, mut output) = Player::new();
        player.append(Decoder::try_from(Cursor::new(wav())).unwrap());
        let mut engine = Engine::default();
        engine.player = Some(player);
        engine.snapshot.path = "fixture.wav".into();
        engine.snapshot.duration_ms = 100;
        engine.snapshot.status = "playing".into();
        for _ in 0..240 {
            output.next();
        }
        let state = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(state.status, "playing");
        assert!(state.position_ms > 0 && state.position_ms < 100);
        let state = engine.execute(Command::Pause).unwrap();
        assert_eq!(state.status, "paused");
        assert!(engine.player.as_ref().unwrap().is_paused());
        engine.execute(Command::Play).unwrap();
        for _ in 0..1200 {
            output.next();
        }
        let state = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(state.status, "ended");
        assert_eq!(state.position_ms, 100);
        let state = engine.execute(Command::Stop).unwrap();
        assert_eq!(state.status, "stopped");
        assert_eq!(state.position_ms, 0);
        assert!(engine.player.is_none());
    }

    #[test]
    fn removing_current_track_during_overlap_clears_transition_telemetry() {
        let path = format!("{}/tests/fixtures/tone.wav", env!("CARGO_MANIFEST_DIR"));
        let queue = crate::gapless::Queue {
            paths: vec![path.clone()],
            repeat: true,
            shuffle: false,
        };
        let config = crate::gapless::TransitionConfig::validated("crossfade".into(), 1000).unwrap();
        let (mut source, control) = crate::gapless::Stream::prepare_with_transition(
            &path,
            open_decoder(&path).unwrap(),
            queue,
            0,
            config,
            false,
        )
        .unwrap();
        let mut engine = Engine::default();
        engine.player = Some(Player::new().0);
        engine.adopt_prepared_control(control.clone());
        engine.snapshot.status = "playing".into();
        for _ in 0..48_000 {
            source.next().unwrap();
            if control.view().transition_progress > 0.1 {
                break;
            }
        }
        assert_eq!(
            engine.execute(Command::Snapshot).unwrap().transition_phase,
            "overlapping"
        );
        control.set_queue(crate::gapless::Queue::default());
        let state = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(state.status, "stopped");
        assert_eq!(state.transition_phase, "idle");
        assert_eq!(state.transition_progress, 0.);
        assert!(state.transition_outgoing_path.is_empty());
        assert!(state.transition_incoming_path.is_empty());
        assert!(state.transition_notice.is_none());
        assert!(engine.player.is_none());
        assert!(engine.gapless.is_none());
    }

    #[test]
    fn output_failure_is_visible_and_resets_playback() {
        let mut engine = Engine::default();
        engine.snapshot.status = "playing".into();
        engine.snapshot.position_ms = 42;
        engine.snapshot.transition_phase = "overlapping".into();
        engine.snapshot.transition_progress = 0.4;
        engine.snapshot.transition_outgoing_path = "out.wav".into();
        engine.snapshot.transition_incoming_path = "in.wav".into();
        engine.snapshot.transition_notice = Some("fallback".into());
        *engine.stream_error.lock().unwrap() = Some("Output disconnected".into());
        let state = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(state.status, "stopped");
        assert_eq!(state.position_ms, 0);
        assert_eq!(state.error.as_deref(), Some("Output disconnected"));
        assert_eq!(state.transition_phase, "idle");
        assert_eq!(state.transition_progress, 0.);
        assert!(state.transition_outgoing_path.is_empty());
        assert!(state.transition_incoming_path.is_empty());
        assert!(state.transition_notice.is_none());
    }

    #[test]
    fn paused_snapshot_stays_fixed_while_rodio_consumes_output() {
        let path = format!("{}/tests/fixtures/tone.wav", env!("CARGO_MANIFEST_DIR"));
        let queue = crate::gapless::Queue {
            paths: vec![path.clone()],
            repeat: true,
            shuffle: false,
        };
        let (source, control) =
            crate::gapless::Stream::prepare(&path, open_decoder(&path).unwrap(), queue.clone(), 0)
                .unwrap();
        let (player, mut output) = Player::new();
        player.append(source);
        let mut engine = Engine::default();
        engine.player = Some(player);
        engine.gapless = Some(control);
        engine.queue = queue;
        engine.snapshot.status = "playing".into();
        output.by_ref().take(4000).for_each(drop);
        let paused = engine.execute(Command::Pause).unwrap();
        assert!(paused.position_ms > 0);
        output.by_ref().take(20_000).for_each(drop);
        assert_eq!(engine.execute(Command::Snapshot).unwrap(), paused);
        engine.execute(Command::Play).unwrap();
        output.by_ref().take(4000).for_each(drop);
        assert!(engine.execute(Command::Snapshot).unwrap().position_ms > paused.position_ms);
        engine.execute(Command::Stop).unwrap();
        output.by_ref().take(20_000).for_each(drop);
        let stopped = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(stopped.status, "stopped");
        assert_eq!(stopped.position_ms, 0);
    }

    #[test]
    fn pause_at_eof_preserves_ended_state_for_replay() {
        let path = format!("{}/tests/fixtures/tone.wav", env!("CARGO_MANIFEST_DIR"));
        let queue = crate::gapless::Queue {
            paths: vec![path.clone()],
            ..Default::default()
        };
        let (source, control) =
            crate::gapless::Stream::prepare(&path, open_decoder(&path).unwrap(), queue, 0).unwrap();
        let (player, mut output) = Player::new();
        player.append(source);
        let mut engine = Engine::default();
        engine.player = Some(player);
        engine.gapless = Some(control);
        engine.snapshot.status = "playing".into();
        // Do not refresh engine snapshots while the callback reaches EOF.
        output.by_ref().take(30_000).for_each(drop);
        let state = engine.execute(Command::Pause).unwrap();
        assert_eq!(state.status, "ended");
        assert_eq!(state.position_ms, state.duration_ms);
    }
}

const EQ_FREQUENCIES: [f64; 10] = [
    60., 170., 310., 600., 1000., 3000., 6000., 12000., 14000., 16000.,
];

#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct EqSettings {
    enabled: bool,
    preamp_db: f64,
    bands_db: [f64; 10],
    balance: f64,
}

impl EqSettings {
    fn validated(enabled: bool, preamp_db: f64, bands_db: Vec<f64>) -> Result<Self> {
        if bands_db.len() != 10 {
            bail!("Equalizer requires exactly ten frequency bands");
        }
        if !std::iter::once(&preamp_db)
            .chain(bands_db.iter())
            .all(|gain| gain.is_finite() && (-12.0..=12.0).contains(gain))
        {
            bail!("Equalizer and preamp gains must be finite values between -12 and 12 dB");
        }
        Ok(Self {
            enabled,
            preamp_db,
            bands_db: bands_db.try_into().unwrap(),
            balance: 0.,
        })
    }
}

/// Normalized RBJ peaking-EQ biquad coefficients, with per-channel delay state.
#[derive(Clone, Copy)]
struct Biquad {
    b0: f64,
    b1: f64,
    b2: f64,
    a1: f64,
    a2: f64,
}

impl Biquad {
    const IDENTITY: Self = Self {
        b0: 1.,
        b1: 0.,
        b2: 0.,
        a1: 0.,
        a2: 0.,
    };

    fn peak(frequency: f64, sample_rate: f64, gain_db: f64) -> Self {
        // Frequencies beyond this recording's Nyquist limit cannot be boosted.
        if gain_db == 0. || frequency >= sample_rate * 0.49 {
            return Self::IDENTITY;
        }
        let amplitude = 10_f64.powf(gain_db / 40.);
        let omega = 2. * std::f64::consts::PI * frequency / sample_rate;
        let alpha = omega.sin() / (2. * 1.4);
        let a0 = 1. + alpha / amplitude;
        Self {
            b0: (1. + alpha * amplitude) / a0,
            b1: -2. * omega.cos() / a0,
            b2: (1. - alpha * amplitude) / a0,
            a1: -2. * omega.cos() / a0,
            a2: (1. - alpha / amplitude) / a0,
        }
    }

    fn process(self, input: f64, delay: &mut [f64; 2]) -> f64 {
        let output = self.b0 * input + delay[0];
        delay[0] = self.b1 * input - self.a1 * output + delay[1];
        delay[1] = self.b2 * input - self.a2 * output;
        output
    }
}

struct Equalized<S> {
    source: S,
    shared: Arc<Mutex<EqSettings>>,
    settings: EqSettings,
    filters: [Biquad; 10],
    delays: Vec<[[f64; 2]; 10]>,
    channel: usize,
    frames_until_update: usize,
    gain: f64,
    sample_rate: u32,
    balance_gains: [f32; 2],
}

impl<S: Source<Item = f32>> Equalized<S> {
    fn new(source: S, shared: Arc<Mutex<EqSettings>>) -> Self {
        let channels = source.channels().get() as usize;
        let sample_rate = source.sample_rate().get();
        let mut result = Self {
            source,
            shared,
            settings: EqSettings::default(),
            filters: [Biquad::IDENTITY; 10],
            delays: vec![[[0.; 2]; 10]; channels],
            channel: 0,
            frames_until_update: 0,
            gain: 1.,
            sample_rate,
            balance_gains: [1.; 2],
        };
        result.update_settings();
        result
    }

    fn update_settings(&mut self) {
        // The audio callback never waits for UI settings. Retry the next block
        // if the owner is updating; only a small fixed-size struct is copied.
        let settings = self.shared.try_lock().ok().map(|slot| *slot);
        if let Some(settings) = settings {
            if settings != self.settings {
                let eq_changed = settings.enabled != self.settings.enabled
                    || settings.preamp_db != self.settings.preamp_db
                    || settings.bands_db != self.settings.bands_db;
                self.settings = settings;
                let balance = if settings.balance.is_finite() {
                    settings.balance.clamp(-1., 1.)
                } else {
                    0.
                };
                self.balance_gains = [(1. - balance.max(0.)) as f32, (1. + balance.min(0.)) as f32];
                if !eq_changed {
                    return;
                }
                self.gain = 10_f64.powf(settings.preamp_db / 20.);
                for (index, frequency) in EQ_FREQUENCIES.iter().enumerate() {
                    self.filters[index] = Biquad::peak(
                        *frequency,
                        self.sample_rate as f64,
                        settings.bands_db[index],
                    );
                }
                self.delays.fill([[0.; 2]; 10]);
            }
        }
    }
}

impl<S: Source<Item = f32>> Iterator for Equalized<S> {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        let input = self.source.next()?;
        // Chained containers can change their format between decoder spans.
        let channels = self.source.channels().get() as usize;
        let sample_rate = self.source.sample_rate().get();
        if channels != self.delays.len() || sample_rate != self.sample_rate {
            self.delays = vec![[[0.; 2]; 10]; channels];
            self.channel = 0;
            self.sample_rate = sample_rate;
            for (index, frequency) in EQ_FREQUENCIES.iter().enumerate() {
                self.filters[index] = Biquad::peak(
                    *frequency,
                    sample_rate as f64,
                    self.settings.bands_db[index],
                );
            }
        }
        if self.channel == 0 {
            if self.frames_until_update == 0 {
                self.update_settings();
                self.frames_until_update = 128;
            }
            self.frames_until_update -= 1;
        }
        let output = if self.settings.enabled {
            let mut value = input as f64 * self.gain;
            for (filter, delay) in self
                .filters
                .iter()
                .zip(self.delays[self.channel].iter_mut())
            {
                value = filter.process(value, delay);
            }
            value.clamp(-1., 1.) as f32
        } else {
            input
        };
        // Stream is always normalized stereo, so this attenuates either output
        // channel for mono, stereo, local, remote, and mixed transitions alike.
        let balanced = if self.delays.len() == 2 {
            output * self.balance_gains[self.channel]
        } else {
            output
        };
        self.channel = (self.channel + 1) % self.delays.len();
        Some(balanced)
    }
    fn size_hint(&self) -> (usize, Option<usize>) {
        self.source.size_hint()
    }
}

impl<S: Source<Item = f32>> Source for Equalized<S> {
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
    fn try_seek(
        &mut self,
        position: Duration,
    ) -> std::result::Result<(), rodio::source::SeekError> {
        self.source.try_seek(position)?;
        self.delays.fill([[0.; 2]; 10]);
        self.channel = 0;
        Ok(())
    }
}

#[cfg(test)]
mod equalizer_tests {
    use super::*;
    use rodio::buffer::SamplesBuffer;

    fn signal(settings: EqSettings, stereo: bool) -> Vec<f32> {
        let samples: Vec<f32> = (0..4800)
            .flat_map(|index| {
                let sample =
                    (index as f64 * 2. * std::f64::consts::PI * 1000. / 48000.).sin() as f32 * 0.1;
                if stereo {
                    vec![sample, 0.]
                } else {
                    vec![sample]
                }
            })
            .collect();
        let source = SamplesBuffer::new(
            (if stereo { 2 } else { 1 }).try_into().unwrap(),
            48000.try_into().unwrap(),
            samples,
        );
        Equalized::new(source, Arc::new(Mutex::new(settings))).collect()
    }

    fn rms(samples: &[f32]) -> f64 {
        (samples.iter().map(|v| (*v as f64).powi(2)).sum::<f64>() / samples.len() as f64).sqrt()
    }

    #[test]
    fn enabled_flat_equalizer_preserves_samples_exactly() {
        assert_eq!(
            signal(EqSettings::default(), false),
            signal(
                EqSettings {
                    enabled: true,
                    ..Default::default()
                },
                false
            )
        );
    }

    #[test]
    fn stereo_balance_attenuates_only_the_opposite_channel_with_eq_disabled_or_flat() {
        let samples = vec![0.8, -0.6, -0.2, 0.4];
        for enabled in [false, true] {
            for (balance, gains) in [
                (-1., [1., 0.]),
                (-0.5, [1., 0.5]),
                (0., [1., 1.]),
                (0.5, [0.5, 1.]),
                (1., [0., 1.]),
            ] {
                let source = SamplesBuffer::new(
                    2.try_into().unwrap(),
                    48000.try_into().unwrap(),
                    samples.clone(),
                );
                let output: Vec<_> = Equalized::new(
                    source,
                    Arc::new(Mutex::new(EqSettings {
                        enabled,
                        balance,
                        ..Default::default()
                    })),
                )
                .collect();
                assert_eq!(
                    output,
                    samples
                        .iter()
                        .enumerate()
                        .map(|(index, sample)| *sample * gains[index % 2])
                        .collect::<Vec<_>>()
                );
                assert!(output
                    .iter()
                    .zip(&samples)
                    .all(|(actual, input)| actual.abs() <= input.abs()));
            }
        }
    }

    #[test]
    fn balance_updates_live_without_resetting_filter_history() {
        let samples: Vec<_> = (0..2048)
            .map(|index| (index as f32 * 0.1).sin() * 0.1)
            .collect();
        let settings = EqSettings {
            enabled: true,
            bands_db: [6.; 10],
            ..Default::default()
        };
        let shared = Arc::new(Mutex::new(settings));
        let source = || {
            SamplesBuffer::new(
                2.try_into().unwrap(),
                48000.try_into().unwrap(),
                samples.clone(),
            )
        };
        let reference: Vec<_> = Equalized::new(source(), Arc::new(Mutex::new(settings))).collect();
        let mut balanced = Equalized::new(source(), shared.clone());
        let mut output: Vec<_> = balanced.by_ref().take(256).collect();
        shared.lock().unwrap().balance = -1.;
        output.extend(balanced);
        for (index, sample) in output.iter().enumerate() {
            assert_eq!(
                *sample,
                if index >= 256 && index % 2 == 1 {
                    0.
                } else {
                    reference[index]
                }
            );
        }
    }

    #[test]
    #[ignore = "requires loopback fixture server and qualified FFmpeg"]
    fn remote_fixture_balance_attenuates_real_http_icy_hls_pcm_with_entry_ids() {
        let base = std::env::var("CROSSAMP_FIXTURE_URL").expect("start the fixture server");
        for (index, (path, live)) in [("/tone.wav", false), ("/icy", true), ("/index.m3u8", true)]
            .iter()
            .enumerate()
        {
            let path = format!(
                "crossamp-entry:remote-{index}:crossamp-{}:{base}{path}",
                if *live { "live" } else { "http" }
            );
            let (source, control) = crate::gapless::Stream::prepare(
                &path,
                open_decoder(&path).unwrap(),
                crate::gapless::Queue::default(),
                0,
            )
            .unwrap();
            let mut output = Equalized::new(
                source,
                Arc::new(Mutex::new(EqSettings {
                    balance: -1.,
                    ..Default::default()
                })),
            );
            // Remote preparation is deliberately asynchronous; the device
            // source emits underrun silence until FFmpeg's first PCM arrives.
            let deadline = std::time::Instant::now() + Duration::from_secs(12);
            let mut pcm = Vec::new();
            while std::time::Instant::now() < deadline {
                let block: Vec<_> = output.by_ref().take(960).collect();
                if block.is_empty() {
                    break;
                }
                pcm.extend(block);
                if pcm.len() >= 48_000 && pcm.iter().step_by(2).any(|sample| sample.abs() > 0.005) {
                    break;
                }
                std::thread::sleep(Duration::from_millis(10));
            }
            assert!(pcm.len() >= 48_000);
            assert!(pcm.iter().step_by(2).any(|sample| sample.abs() > 0.005));
            assert!(pcm.iter().skip(1).step_by(2).all(|sample| *sample == 0.));
            let view = control.view();
            assert_eq!(view.path, path);
            assert_eq!(view.input_format.sample_rate, Some(48_000));
            assert_eq!(view.input_format.channels, Some(2));
            assert!(view
                .input_format
                .bitrate_kbps
                .is_none_or(|bitrate| bitrate > 0));
        }
    }

    #[test]
    fn preamp_and_center_band_change_the_actual_signal() {
        let flat = signal(EqSettings::default(), false);
        let attenuated = signal(
            EqSettings {
                enabled: true,
                preamp_db: -6.,
                ..Default::default()
            },
            false,
        );
        let mut boosted = EqSettings {
            enabled: true,
            ..Default::default()
        };
        boosted.bands_db[4] = 6.;
        let boosted = signal(boosted, false);
        assert!((rms(&attenuated[1000..]) / rms(&flat[1000..]) - 0.5012).abs() < 0.001);
        assert!((rms(&boosted[1000..]) / rms(&flat[1000..]) - 1.9953).abs() < 0.01);
    }

    #[test]
    fn filter_history_never_leaks_between_stereo_channels() {
        let settings = EqSettings {
            enabled: true,
            bands_db: [6.; 10],
            ..Default::default()
        };
        let output = signal(settings, true);
        assert!(output.iter().skip(1).step_by(2).all(|sample| *sample == 0.));
        assert!(output
            .iter()
            .all(|sample| sample.is_finite() && sample.abs() <= 1.));
    }

    #[test]
    fn rejects_bad_band_counts_and_nonfinite_or_excessive_gain() {
        assert!(EqSettings::validated(true, 0., vec![0.; 9]).is_err());
        assert!(EqSettings::validated(true, f64::NAN, vec![0.; 10]).is_err());
        assert!(EqSettings::validated(true, 0., vec![12.1; 10]).is_err());
        assert!(EqSettings::validated(true, -12., vec![12.; 10]).is_ok());
    }

    #[test]
    fn live_settings_take_effect_without_restarting_the_source() {
        let shared = Arc::new(Mutex::new(EqSettings::default()));
        let source = SamplesBuffer::new(
            1.try_into().unwrap(),
            48000.try_into().unwrap(),
            vec![0.1; 512],
        );
        let mut output = Equalized::new(source, shared.clone());
        assert_eq!(output.next().unwrap(), 0.1);
        *shared.lock().unwrap() = EqSettings {
            enabled: true,
            preamp_db: -6.,
            ..Default::default()
        };
        for _ in 0..128 {
            output.next();
        }
        assert!((output.next().unwrap() - 0.05012).abs() < 0.0001);
    }

    #[test]
    fn seeking_clears_filter_history() {
        let shared = Arc::new(Mutex::new(EqSettings {
            enabled: true,
            bands_db: [6.; 10],
            ..Default::default()
        }));
        let source = SamplesBuffer::new(
            2.try_into().unwrap(),
            48000.try_into().unwrap(),
            vec![0.1; 2048],
        );
        let mut output = Equalized::new(source, shared);
        let initial: Vec<_> = output.by_ref().take(128).collect();
        output.by_ref().take(512).for_each(drop);
        output.try_seek(Duration::ZERO).unwrap();
        assert_eq!(output.take(128).collect::<Vec<_>>(), initial);
    }

    #[test]
    fn unrepresentable_high_frequency_bands_are_identity() {
        let mut delay = [0.; 2];
        assert_eq!(
            Biquad::peak(16000., 8000., 12.).process(0.5, &mut delay),
            0.5
        );
    }

    #[test]
    fn real_gapless_boundary_preserves_nonflat_equalizer_history() {
        let paths: Vec<_> = ["wav", "flac"]
            .iter()
            .map(|extension| {
                format!(
                    "{}/tests/fixtures/tone.{extension}",
                    env!("CARGO_MANIFEST_DIR")
                )
            })
            .collect();
        let mut reference_pcm = Vec::new();
        for path in &paths {
            let decoder = open_decoder(path).unwrap();
            let channels = decoder.channels();
            let rate = decoder.sample_rate();
            // Tiny fixtures only: decode whole reference files in the test to
            // eliminate packet spans from the independent resampling reference.
            let decoded = SamplesBuffer::new(channels, rate, decoder.collect::<Vec<_>>());
            reference_pcm.extend(rodio::source::UniformSourceIterator::new(
                decoded,
                2.try_into().unwrap(),
                48000.try_into().unwrap(),
            ));
        }
        assert_eq!(reference_pcm.len(), 48_000);
        let settings = Arc::new(Mutex::new(EqSettings {
            enabled: true,
            preamp_db: -3.,
            bands_db: [6.; 10],
            ..Default::default()
        }));
        let expected: Vec<_> = Equalized::new(
            SamplesBuffer::new(
                2.try_into().unwrap(),
                48000.try_into().unwrap(),
                reference_pcm.clone(),
            ),
            settings.clone(),
        )
        .collect();
        // Demonstrate that this signal/settings combination detects a reset.
        let reset_second: Vec<_> = Equalized::new(
            SamplesBuffer::new(
                2.try_into().unwrap(),
                48000.try_into().unwrap(),
                reference_pcm[24_000..].to_vec(),
            ),
            settings.clone(),
        )
        .take(64)
        .collect();
        assert_ne!(reset_second, expected[24_000..24_064]);
        let queue = crate::gapless::Queue {
            paths: paths.clone(),
            ..Default::default()
        };
        let (source, _) =
            crate::gapless::Stream::prepare(&paths[0], open_decoder(&paths[0]).unwrap(), queue, 0)
                .unwrap();
        let mut equalized = Equalized::new(source, settings);
        let mut actual = Vec::new();
        let start = std::time::Instant::now();
        for buffer in 0..1000 {
            for _ in 0..96 {
                let Some(sample) = equalized.next() else {
                    assert_eq!(actual, expected);
                    return;
                };
                actual.push(sample);
            }
            if let Some(wait) = (start + Duration::from_millis(buffer + 1))
                .checked_duration_since(std::time::Instant::now())
            {
                std::thread::sleep(wait);
            }
        }
        panic!("gapless equalizer stream failed to reach EOF");
    }
}

#[cfg(test)]
mod codec_tests {
    use super::*;

    #[test]
    fn generated_mp3_flac_wav_and_vorbis_files_decode_and_seek() {
        for extension in ["mp3", "flac", "wav", "ogg"] {
            let path = format!(
                "{}/tests/fixtures/tone.{extension}",
                env!("CARGO_MANIFEST_DIR")
            );
            let mut decoder = open_decoder(&path).unwrap_or_else(|e| panic!("{extension}: {e:#}"));
            assert_eq!(decoder.channels().get(), 2, "{extension}");
            assert_eq!(decoder.sample_rate().get(), 44100, "{extension}");
            if let Some(duration) = decoder.total_duration() {
                assert!(
                    (200..=350).contains(&millis(duration)),
                    "{extension}: {duration:?}"
                );
            }
            assert!(
                decoder
                    .by_ref()
                    .take(4096)
                    .any(|sample| sample.abs() > 0.01),
                "{extension}"
            );
            decoder
                .try_seek(Duration::from_millis(100))
                .unwrap_or_else(|e| panic!("{extension}: {e}"));
            assert!(
                decoder.take(4096).any(|sample| sample.abs() > 0.01),
                "{extension}"
            );
        }
    }

    #[test]
    #[ignore = "requires a working system audio output device; playback is muted"]
    fn native_device_load_seek_stop_and_eof_round_trip() {
        let mut engine = Engine::default();
        engine.execute(Command::Volume(0.)).unwrap();
        let path = format!("{}/tests/fixtures/tone.flac", env!("CARGO_MANIFEST_DIR"));
        let state = engine.execute(Command::Load(path)).unwrap();
        assert_eq!(state.status, "stopped");
        assert_eq!(state.position_ms, 0);
        assert_eq!(engine.execute(Command::Seek(100)).unwrap().status, "paused");
        assert_eq!(engine.execute(Command::Stop).unwrap().position_ms, 0);
        assert_eq!(engine.execute(Command::Play).unwrap().status, "playing");
        let deadline = std::time::Instant::now() + Duration::from_secs(3);
        loop {
            let state = engine.execute(Command::Snapshot).unwrap();
            assert!(state.error.is_none(), "{:?}", state.error);
            if state.status == "ended" {
                assert_eq!(state.position_ms, state.duration_ms);
                break;
            }
            assert!(
                std::time::Instant::now() < deadline,
                "Playback never reached EOF: {state:?}"
            );
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(engine.execute(Command::Play).unwrap().position_ms, 0);
        assert_eq!(engine.execute(Command::Pause).unwrap().status, "paused");
        assert_eq!(engine.execute(Command::Stop).unwrap().status, "stopped");
    }
}

#[cfg(test)]
mod visualizer_integration_tests {
    use super::*;
    use crate::visualizer::Analyzed;
    use rodio::buffer::SamplesBuffer;

    fn signal() -> SamplesBuffer {
        SamplesBuffer::new(
            1.try_into().unwrap(),
            48000.try_into().unwrap(),
            (0..8192)
                .map(|i| (std::f32::consts::TAU * 1500. * i as f32 / 48000.).sin() * 0.1)
                .collect::<Vec<_>>(),
        )
    }
    fn bands(engine: &mut Engine) -> Vec<f32> {
        let (tx, rx) = mpsc::channel();
        engine.execute(Command::Visualizer(tx)).unwrap();
        rx.recv().unwrap()
    }
    #[test]
    fn muted_playback_still_visualizes_and_paused_stopped_ended_clear() {
        let mut engine = Engine::default();
        let (player, mut output) = Player::new();
        player.set_volume(0.);
        player.append(Analyzed::new(signal(), engine.visualizer.capture.clone()));
        engine.player = Some(player);
        engine.snapshot.path = "fixture.wav".into();
        engine.snapshot.status = "playing".into();
        assert!(output.by_ref().take(2048).all(|sample| sample == 0.));
        assert!(bands(&mut engine).iter().any(|v| *v > 0.5));
        engine.execute(Command::Pause).unwrap();
        assert_eq!(bands(&mut engine), vec![0.; 20]);
        engine.execute(Command::Play).unwrap();
        output.by_ref().take(2048).for_each(drop);
        assert!(bands(&mut engine).iter().any(|v| *v > 0.5));
        output.by_ref().take(16384).for_each(drop);
        assert_eq!(bands(&mut engine), vec![0.; 20]);
        assert_eq!(engine.snapshot.status, "ended");
        engine.execute(Command::Stop).unwrap();
        assert_eq!(bands(&mut engine), vec![0.; 20]);
    }
    #[test]
    fn visualizer_observes_equalized_pcm() {
        let mut levels = Vec::new();
        for preamp_db in [0., -12.] {
            let mut analyzer = crate::visualizer::Analyzer::default();
            let settings = Arc::new(Mutex::new(EqSettings {
                enabled: true,
                preamp_db,
                ..Default::default()
            }));
            let mut tap =
                Analyzed::new(Equalized::new(signal(), settings), analyzer.capture.clone());
            tap.by_ref().take(2048).for_each(drop);
            levels.push(analyzer.bands().into_iter().fold(0_f32, f32::max));
        }
        assert!((levels[0] - levels[1] - 0.2).abs() < 0.001);
    }
}

#[cfg(test)]
mod output_switch_tests {
    use super::*;

    fn fixture_engine(status: &str) -> (Engine, rodio::queue::SourcesQueueOutput) {
        let local = format!("{}/tests/fixtures/tone.wav", env!("CARGO_MANIFEST_DIR"));
        let path = format!("crossamp-entry:occurrence-a:{local}");
        let mut engine = Engine::default();
        engine.queue = crate::gapless::Queue {
            paths: vec![path.clone(), format!("crossamp-entry:occurrence-b:{local}")],
            shuffle: false,
            repeat: true,
        };
        engine.snapshot.volume = 0.37;
        engine.snapshot.balance = 1.;
        *engine.equalizer.lock().unwrap() = EqSettings {
            enabled: true,
            preamp_db: -6.,
            balance: 1.,
            ..Default::default()
        };
        let (source, control) = crate::gapless::Stream::prepare(
            &path,
            open_decoder(&path).unwrap(),
            engine.queue.clone(),
            100,
        )
        .unwrap();
        let (player, output) = Player::new();
        engine.install_source(player, source, control);
        engine.restore_output_transport(status);
        (engine, output)
    }

    #[test]
    fn starting_a_replacement_from_pause_resumes_the_vocal_bus() {
        let (mut engine, _old_output) = fixture_engine("paused");
        engine.vocal = crate::vocal::tests::silent_music_bus();
        engine.vocal.set_paused(true);
        let (source, control) = engine.prepare_output_source().unwrap().unwrap();
        let (player, mut output) = Player::new();
        engine.install_source(player, source, control);
        engine.restore_output_transport("playing");
        // The vocal music fader is zero. A stuck gate bypasses that fader
        // and leaks the fixture's tone instead of recording the new source.
        assert!(output.by_ref().take(4800).all(|s| s == 0.));
        assert!(engine.gapless.as_ref().unwrap().view().position_ms > 100);
    }

    #[test]
    fn output_replacement_retains_finite_position_occurrence_settings_and_transport() {
        for status in ["playing", "paused", "stopped"] {
            let (mut engine, _old_samples) = fixture_engine(status);
            let before = engine.snapshot.clone();
            let settings = *engine.equalizer.lock().unwrap();
            let capture = engine.visualizer.capture.clone();
            let resume = engine.freeze_for_output_switch();
            let (source, control) = engine.prepare_output_source().unwrap().unwrap();
            assert_eq!(control.view().path, before.path);
            assert_eq!(control.view().position_ms, 100);
            // Exercise the same prepared source installation without opening or
            // changing any personal output endpoint.
            let (player, mut samples) = Player::new();
            engine.player.take();
            engine.gapless.take();
            engine.install_source(player, source, control);
            engine.restore_output_transport(&resume);
            let after = engine.execute(Command::Snapshot).unwrap();
            assert_eq!(after.path, before.path);
            assert_eq!(after.position_ms, before.position_ms);
            assert_eq!(after.status, status);
            assert_eq!(after.volume, 0.37);
            assert_eq!(after.balance, 1.);
            assert_eq!(*engine.equalizer.lock().unwrap(), settings);
            assert!(!Arc::ptr_eq(&capture, &engine.visualizer.capture));
            assert_eq!(engine.queue.paths.len(), 2);
            assert_ne!(engine.queue.paths[0], engine.queue.paths[1]);
            if status != "playing" {
                assert!(samples.by_ref().take(2048).all(|sample| sample == 0.));
                assert_eq!(engine.execute(Command::Snapshot).unwrap().position_ms, 100);
                engine.execute(Command::Play).unwrap();
            }
            let pcm: Vec<_> = samples.by_ref().take(4096).collect();
            assert!(pcm.iter().any(|sample| sample.abs() > 0.001));
            // The original stereo balance is still in the PCM chain.
            assert!(pcm.chunks_exact(2).all(|frame| frame[0].abs() < 0.00001));
            assert!(engine.visualizer.bands().iter().any(|level| *level > 0.));
            assert!(engine.execute(Command::Snapshot).unwrap().position_ms > 100);
        }
    }

    #[test]
    fn output_replacement_cancels_active_overlap_at_the_visible_occurrence() {
        let (mut engine, _) = fixture_engine("paused");
        engine.transition =
            crate::gapless::TransitionConfig::validated("crossfade".into(), 1000).unwrap();
        let (source, control) = crate::gapless::Stream::prepare_with_transition(
            &engine.snapshot.path,
            open_decoder(&engine.snapshot.path).unwrap(),
            engine.queue.clone(),
            0,
            engine.transition.clone(),
            false,
        )
        .unwrap();
        let (player, mut samples) = Player::new();
        engine.install_source(player, source, control);
        engine.restore_output_transport("playing");
        for _ in 0..48_000 {
            samples.next();
            if engine.gapless.as_ref().unwrap().view().transition_progress > 0.1 {
                break;
            }
        }
        samples.next();
        engine.refresh();
        assert_eq!(engine.snapshot.transition_phase, "overlapping");
        let status = engine.freeze_for_output_switch();
        let before = engine.snapshot.clone();
        let (source, control) = engine.prepare_output_source().unwrap().unwrap();
        let (player, _new_samples) = Player::new();
        engine.install_source(player, source, control);
        engine.restore_output_transport(&status);
        let after = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(after.path, before.path);
        assert_eq!(after.position_ms, before.position_ms);
        assert_eq!(after.transition_mode, "crossfade");
        assert_ne!(after.transition_phase, "overlapping");
        assert_eq!(after.transition_progress, 0.);
        assert!(after.transition_incoming_path.is_empty());
        assert!(after.transition_outgoing_path.is_empty());
        assert_eq!(engine.queue.paths.len(), 2);
    }

    #[test]
    fn karaoke_entry_reopens_the_visible_occurrence_paused_without_overlap() {
        let (mut engine, _) = fixture_engine("paused");
        let configured =
            crate::gapless::TransitionConfig::validated("crossfade".into(), 1000).unwrap();
        engine.transition = configured.clone();
        let (source, control) = crate::gapless::Stream::prepare_with_transition(
            &engine.snapshot.path,
            open_decoder(&engine.snapshot.path).unwrap(),
            engine.queue.clone(),
            0,
            configured.clone(),
            false,
        )
        .unwrap();
        let (player, mut old_samples) = Player::new();
        engine.install_source(player, source, control);
        engine.restore_output_transport("playing");
        for _ in 0..48_000 {
            old_samples.next();
            if engine.gapless.as_ref().unwrap().view().transition_progress > 0.6 {
                break;
            }
        }
        old_samples.next();
        engine.refresh();
        assert!(engine.snapshot.transition_progress > 0.5);
        let before = engine.snapshot.clone();
        let (source, control) = engine.prepare_karaoke_source().unwrap().unwrap();
        let prepared = control.view();
        assert_eq!(prepared.path, before.path);
        assert_eq!(prepared.position_ms, before.position_ms);
        assert_eq!(prepared.transition_mode, "original");
        assert_ne!(prepared.transition_phase, "overlapping");
        assert!(!prepared.source_advancing);
        assert_ne!(prepared.source_generation, before.source_generation);
        assert_eq!(engine.karaoke_transition, Some(configured));
        assert!(engine.player.is_none());
        assert!(engine.gapless.is_none());
        assert!(old_samples.by_ref().take(2048).all(|sample| sample == 0.));
        let (player, mut new_samples) = Player::new();
        engine.install_source(player, source, control);
        let paused = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(paused.status, "paused");
        assert_eq!(paused.position_ms, before.position_ms);
        assert!(new_samples.by_ref().take(2048).all(|sample| sample == 0.));
        assert_eq!(engine.execute(Command::Snapshot).unwrap(), paused);
        engine.execute(Command::Play).unwrap();
        assert!(new_samples
            .by_ref()
            .take(2048)
            .any(|sample| sample.abs() > 0.001));
        assert!(engine.execute(Command::Snapshot).unwrap().source_advancing);
    }

    #[test]
    fn karaoke_restores_the_latest_normal_preference_without_resuming() {
        let mut engine = Engine::default();
        let first = crate::gapless::TransitionConfig::validated("crossfade".into(), 1000).unwrap();
        let latest = crate::gapless::TransitionConfig::validated("beatSync".into(), 2000).unwrap();
        engine.execute(Command::Transition(first)).unwrap();
        assert_eq!(
            engine
                .execute(Command::Karaoke(true))
                .unwrap()
                .transition_mode,
            "original"
        );
        engine.execute(Command::Transition(latest.clone())).unwrap();
        assert_eq!(engine.snapshot.transition_mode, "original");
        assert!(engine.transition.original());
        assert_eq!(engine.karaoke_transition, Some(latest.clone()));
        // Idempotent entry cannot overwrite the saved preference.
        engine.execute(Command::Karaoke(true)).unwrap();
        let restored = engine.execute(Command::Karaoke(false)).unwrap();
        assert_eq!(restored.transition_mode, "beatSync");
        assert_eq!(restored.status, "stopped");
        assert_eq!(engine.transition, latest);
        assert!(engine.karaoke_transition.is_none());
    }

    #[test]
    fn failed_karaoke_reopen_discards_old_audio_and_stays_paused_under_original() {
        let (mut engine, mut old_samples) = fixture_engine("playing");
        engine.snapshot.path =
            format!("{}/missing-karaoke-fixture.wav", env!("CARGO_MANIFEST_DIR"));
        // Freeze before changing the locator so refresh cannot restore it from
        // the still-valid old source; then exercise the same API error path.
        engine.execute(Command::Pause).unwrap();
        engine.snapshot.path =
            format!("{}/missing-karaoke-fixture.wav", env!("CARGO_MANIFEST_DIR"));
        let before = engine.snapshot.source_generation;
        assert!(engine.set_karaoke(true).is_err());
        let failed = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(failed.status, "paused");
        assert_eq!(failed.transition_mode, "original");
        assert!(failed
            .error
            .as_deref()
            .unwrap()
            .contains("Cannot enter karaoke"));
        assert!(!failed.source_advancing);
        assert_ne!(failed.source_generation, before);
        assert!(engine.player.is_none());
        assert!(engine.gapless.is_none());
        assert!(old_samples.by_ref().take(2048).all(|sample| sample == 0.));
        assert!(engine.karaoke_transition.is_some());
        engine.execute(Command::Karaoke(false)).unwrap();
        assert_eq!(engine.snapshot.status, "paused");
    }

    #[test]
    fn failed_source_reopen_retains_the_previous_player_and_resumes_its_pcm() {
        let (mut engine, mut samples) = fixture_engine("playing");
        let original = engine.snapshot.path.clone();
        let status = engine.freeze_for_output_switch();
        // Simulate a locator which became unavailable after the old decoder
        // already buffered its audio. Preparation must not replace that player.
        engine.snapshot.path = format!(
            "{}/missing-output-switch-fixture.wav",
            env!("CARGO_MANIFEST_DIR")
        );
        let before = engine.snapshot.clone();
        assert!(engine.prepare_output_source().is_err());
        engine.restore_output_transport(&status);
        assert_eq!(engine.snapshot.position_ms, before.position_ms);
        assert!(!engine.player.as_ref().unwrap().is_paused());
        let pcm: Vec<_> = samples.by_ref().take(4096).collect();
        assert!(pcm.iter().any(|sample| sample.abs() > 0.001));
        let after = engine.execute(Command::Snapshot).unwrap();
        assert_eq!(after.path, original);
        assert_eq!(after.status, "playing");
        assert!(after.position_ms > 100);
    }

    #[test]
    fn invalid_output_id_does_not_pause_or_replace_playback() {
        let (mut engine, mut samples) = fixture_engine("playing");
        let before = engine.snapshot.clone();
        assert!(engine
            .execute(Command::OutputDevice(Some("Speakers".into())))
            .is_err());
        assert_eq!(engine.snapshot, before);
        assert!(engine.output_device_id.is_none());
        assert!(!engine.player.as_ref().unwrap().is_paused());
        assert!(samples
            .by_ref()
            .take(4096)
            .any(|sample| sample.abs() > 0.001));
    }

    #[test]
    fn stopped_and_ended_output_selection_does_not_reopen_missing_media() {
        let mut engine = Engine::default();
        engine.snapshot.path = "missing-after-stop.wav".into();
        assert!(engine.prepare_output_source().unwrap().is_none());
        engine.snapshot.status = "ended".into();
        engine.player = Some(Player::new().0);
        assert!(engine.prepare_output_source().unwrap().is_none());
    }

    #[test]
    fn unknown_length_output_replacement_restarts_without_attempting_seek() {
        let (mut engine, _samples) = fixture_engine("paused");
        engine.snapshot.duration_ms = 0;
        let (_source, control) = engine.prepare_output_source().unwrap().unwrap();
        assert_eq!(control.view().path, engine.snapshot.path);
        assert_eq!(control.view().position_ms, 0);
    }

    #[test]
    #[cfg(windows)]
    #[ignore = "opt-in real Windows endpoint proof; all playback is muted"]
    fn real_output_switch_is_muted_and_preserves_play_pause_stop() {
        let devices = output_devices::list().unwrap();
        assert!(!devices.is_empty());
        let mut engine = Engine::default();
        engine.execute(Command::Volume(0.)).unwrap();
        let local = format!("{}/tests/fixtures/tone.wav", env!("CARGO_MANIFEST_DIR"));
        engine.execute(Command::Load(local)).unwrap();
        engine.execute(Command::Seek(100)).unwrap();
        let before = engine.snapshot.clone();
        let after = engine
            .execute(Command::OutputDevice(Some(devices[0].id.clone())))
            .unwrap();
        assert_eq!(after.status, "paused");
        assert_eq!(after.path, before.path);
        assert_eq!(after.position_ms, 100);
        assert_eq!(after.volume, 0.);
        engine.execute(Command::Play).unwrap();
        let after = engine.execute(Command::OutputDevice(None)).unwrap();
        assert_eq!(after.status, "playing");
        assert_eq!(after.volume, 0.);
        engine.execute(Command::Stop).unwrap();
        let after = engine
            .execute(Command::OutputDevice(Some(devices[0].id.clone())))
            .unwrap();
        assert_eq!(after.status, "stopped");
        assert_eq!(after.position_ms, 0);
        engine.execute(Command::Stop).unwrap();
    }
}
