// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! Asynchronous Flutter bridge entry points. All device ownership stays on one Rust thread.
use anyhow::Result;

use crate::player as engine;

/// One currently available Windows output endpoint. The ID is CPAL's stable
/// WASAPI endpoint ID, never a display-name or enumeration-order surrogate.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AudioOutputDevice {
    pub id: String,
    pub name: String,
    pub is_default: bool,
}

/// Practice is scoped to one local recording. A zero end disables looping.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PracticeSettings {
    pub start_ms: u32,
    pub end_ms: u32,
    pub tempo_percent: u32,
    pub semitones: i32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct PlayerSnapshot {
    pub practice: Option<PracticeSettings>,
    pub path: String,
    pub title: String,
    /// Ephemeral ICY now-playing text; does not rename the saved station.
    pub stream_title: Option<String>,
    /// Zero when the decoder cannot determine a duration.
    pub duration_ms: u64,
    pub position_ms: u64,
    /// Identity of this original-source playback occurrence. Changes on source
    /// replacement, seek, repeat, Stop and terminal playback failure.
    pub source_generation: u64,
    /// True only while recent real PCM is being consumed, excluding inserted
    /// pause/buffering silence. Clients must also require status == playing.
    pub source_advancing: bool,
    /// Conservative source-clock sampling uncertainty; excludes bridge transit
    /// and device output latency. Frozen source clocks report one millisecond.
    pub source_uncertainty_ms: u32,
    /// Linear gain from 0 (mute) to 1 (full volume).
    pub volume: f64,
    /// Stereo attenuation: -1 is left, 0 preserves both channels, 1 is right.
    pub balance: f64,
    /// Original input format, before resampling/downmixing; unknown is None.
    pub sample_rate: Option<u32>,
    pub channels: Option<u32>,
    /// Input stream bitrate, or the local file's average encoded bitrate.
    pub bitrate_kbps: Option<u32>,
    /// stopped, playing, paused, or ended.
    pub status: String,
    pub error: Option<String>,
    pub transition_mode: String,
    pub transition_phase: String,
    pub transition_progress: f64,
    pub transition_outgoing_path: String,
    pub transition_incoming_path: String,
    pub transition_notice: Option<String>,
}

/// Read display metadata without loading a source into the audio queue. The
/// bridge runs this synchronous probe on its worker pool, so large imports do
/// not block Flutter's UI isolate or create another audio-device owner.
pub fn track_probe(paths: Vec<String>) -> Vec<crate::metadata::TrackMetadata> {
    crate::metadata::probe_tracks(paths)
}

/// Read library tags and cache bounded embedded cover art without touching playback.
pub fn library_probe(
    paths: Vec<String>,
    artwork_directory: String,
) -> Vec<crate::metadata::LibraryMetadata> {
    crate::metadata::probe_library_tracks(paths, artwork_directory)
}

/// Explicitly edit one local source (or an Android transaction work copy).
/// Audio ownership and the playback queue are never involved.
pub fn library_write_tags(
    path: String,
    title: String,
    artist: String,
    album: String,
    genre: String,
    year: Option<u32>,
    artwork_path: Option<String>,
    remove_artwork: bool,
) -> Result<()> {
    crate::collection_edit::write_tags(
        &path,
        &title,
        &artist,
        &album,
        &genre,
        year,
        artwork_path.as_deref(),
        remove_artwork,
    )
}

/// Prepare a local file at position zero; call player_play to start playback.
pub fn player_load(path: String) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Load(path))
}

pub fn player_play() -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Play)
}

pub fn player_pause() -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Pause)
}

/// Atomically enter/leave karaoke's Original playback policy. Entry freezes the
/// visible occurrence, discards overlap/lookahead, and reopens at its original
/// position paused. Play is a separate explicit action. Transition preferences
/// edited while active are saved and restored on exit.
pub fn player_set_karaoke(active: bool) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Karaoke(active))
}

/// Set the live guide level for a managed package's absolute backing path.
/// The level defaults to zero and lasts for the current player session.
pub fn karaoke_guide(path: String, gain: f64) -> Result<()> {
    engine::request(engine::Command::KaraokeGuide(path, gain))?;
    Ok(())
}

/// Atomically reconfigure the audible recording, retaining source time.
pub fn player_set_practice(path: String, settings: PracticeSettings) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Practice(path, settings))
}

/// Stop playback and reset the loaded track to position zero.
pub fn player_stop() -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Stop)
}

pub fn player_seek(position_ms: u64) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Seek(position_ms))
}

pub fn player_set_volume(volume: f64) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Volume(volume))
}

pub fn player_set_balance(balance: f64) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Balance(balance))
}

/// Enumerate available Windows audio outputs on the audio owner thread.
/// Other platforms return an explicit unsupported error.
pub fn player_output_devices() -> Result<Vec<AudioOutputDevice>> {
    engine::output_devices()
}

/// Select a Windows endpoint by its stable ID, or the current system default
/// with None. A missing endpoint is an error; no other device is substituted.
/// Finite playback retains its position and transport state. Live/unknown-length
/// sources restart their decoder; an active overlap restarts from the currently
/// visible queue occurrence, retaining the configured transition mode.
pub fn player_set_output_device(id: Option<String>) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::OutputDevice(id))
}

pub fn player_snapshot() -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Snapshot)
}

/// Publish the editable queue. Native playback owns automatic progression.
pub fn player_set_queue(paths: Vec<String>, shuffle: bool, repeat: bool) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Queue(crate::gapless::Queue {
        paths,
        shuffle,
        repeat,
    }))
}

pub fn player_next() -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Next)
}

pub fn player_previous() -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Previous)
}

/// Configure the ten classic frequency bands (60, 170, 310, 600, 1000,
/// 3000, 6000, 12000, 14000, 16000 Hz). Gains must be within -12..12 dB.
pub fn player_set_equalizer(
    enabled: bool,
    preamp_db: f64,
    bands_db: Vec<f64>,
) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Equalizer {
        enabled,
        preamp_db,
        bands_db,
    })
}

/// Twenty logarithmic 20 Hz–20 kHz post-EQ, pre-volume magnitudes (0..1).
/// Paused, stopped, ended, missing or stale PCM frames return zeroes.
pub fn visualizer_get_bands() -> Vec<f32> {
    let (reply, result) = std::sync::mpsc::channel();
    if engine::request(engine::Command::Visualizer(reply)).is_err() {
        return vec![0.; 20];
    }
    result.recv().unwrap_or_else(|_| vec![0.; 20])
}

/// Configure Original, Crossfade, or beat-synchronised Crossfade. Changes apply
/// to the next transition which has not started being heard.
pub fn player_set_transition(mode: String, duration_ms: u32) -> Result<PlayerSnapshot> {
    engine::request(engine::Command::Transition(
        crate::gapless::TransitionConfig::validated(mode, duration_ms)?,
    ))
}
