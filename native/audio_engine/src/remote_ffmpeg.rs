// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! FFmpeg demuxes remote audio in a cancellable child process. Only bounded
//! PCM crosses into our existing Rodio mixer; no network I/O on owner/callback.
use anyhow::{Context, Result};
use rodio::{source::SeekError, Source};
use std::{
    collections::VecDeque,
    io::Read,
    path::PathBuf,
    process::{Child, Command, Stdio},
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc, Arc, Mutex,
    },
    time::{Duration, Instant},
};

use super::RemoteState;
const TIMEOUT: Duration = Duration::from_secs(12);

pub(crate) struct RemoteDecoder {
    url: String,
    pub state: Arc<RemoteState>,
    child: Arc<Mutex<Child>>,
    cancelled: Arc<AtomicBool>,
    _transport: crate::media_transport::Transport,
    receiver: mpsc::Receiver<Vec<f32>>,
    samples: VecDeque<f32>,
    cancel: Option<Arc<AtomicBool>>,
    last_pcm: Instant,
    ended: bool,
}

pub(crate) fn ffmpeg_path() -> PathBuf {
    // Bundled runtime first. Environment override is for fixture/developer use.
    if let Ok(path) = std::env::var("CROSSAMP_FFMPEG") {
        return path.into();
    }
    if let Ok(exe) = std::env::current_exe() {
        let bundled = exe.with_file_name(if cfg!(windows) {
            "ffmpeg.exe"
        } else {
            "ffmpeg"
        });
        if bundled.is_file() {
            return bundled;
        }
    }
    "ffmpeg".into()
}

fn command(url: &str, position: Duration) -> Command {
    let mut command = Command::new(ffmpeg_path());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x08000000); // CREATE_NO_WINDOW
    }
    command.args([
        "-nostdin",
        "-hide_banner",
        "-loglevel",
        "verbose",
        "-protocol_whitelist",
        "http,tcp,crypto",
        "-rw_timeout",
        "8000000",
        "-icy",
        "1",
    ]);
    command.args(["-i", url]);
    if !position.is_zero() {
        command.args(["-ss", &format!("{:.3}", position.as_secs_f64())]);
    }
    command.args([
        "-map",
        "0:a:0",
        "-vn",
        "-sn",
        "-dn",
        "-ac",
        "2",
        "-ar",
        "48000",
        "-f",
        "f32le",
        "-acodec",
        "pcm_f32le",
        "pipe:1",
    ]);
    command
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .stdin(Stdio::null());
    command
}

fn duration(line: &str) -> Option<u64> {
    let text = line.split("Duration: ").nth(1)?.split(',').next()?;
    let parts: Vec<_> = text.split(':').collect();
    if parts.len() != 3 {
        return None;
    }
    let seconds = parts[0].parse::<f64>().ok()? * 3600.
        + parts[1].parse::<f64>().ok()? * 60.
        + parts[2].parse::<f64>().ok()?;
    (seconds.is_finite() && seconds > 0.).then_some((seconds * 1000.) as u64)
}

#[derive(Default)]
struct InputTelemetry {
    in_input: bool,
    audio_stream: Option<String>,
}
impl InputTelemetry {
    fn consume(&mut self, line: &str, state: &RemoteState, generation: u64) {
        let mut format_slot = state.format.lock().unwrap();
        if state.generation.load(Ordering::Acquire) != generation {
            return;
        }
        let line = line.trim();
        let message = line
            .split_once("] ")
            .map(|(_, message)| message)
            .unwrap_or(line);
        if let Some(title) = message.strip_prefix("Metadata update for StreamTitle:") {
            let title: String = title
                .trim()
                .chars()
                .filter(|c| !c.is_control())
                .take(512)
                .collect();
            *state.title.lock().unwrap() = (!title.trim().is_empty()).then_some(title);
            return;
        }
        if line.starts_with("Input #0,") {
            self.in_input = true;
            self.audio_stream = None;
        } else if line.starts_with("Output #") || line.starts_with("Input #") {
            self.in_input = false;
        }
        if !self.in_input {
            return;
        }
        if !state.live {
            if let Some(ms) = duration(line) {
                state.duration_ms.store(ms, Ordering::Release);
            }
        }
        let Some((stream, audio)) = line
            .strip_prefix("Stream #0:")
            .and_then(|line| line.split_once(": Audio: "))
        else {
            return;
        };
        // -map 0:a:0 selects the first input audio stream, not stream index 0
        // (which can be video). Ignore all output/resampled PCM descriptions.
        if self
            .audio_stream
            .as_ref()
            .is_some_and(|selected| selected != stream)
        {
            return;
        }
        self.audio_stream.get_or_insert_with(|| stream.into());
        let mut format = crate::metadata::InputFormat::default();
        for field in audio.split(',').map(str::trim) {
            if let Some(rate) = field
                .strip_suffix(" Hz")
                .and_then(|rate| rate.parse::<u32>().ok())
                .filter(|rate| *rate > 0)
            {
                format.sample_rate = Some(rate);
            } else if let Some(bitrate) = field
                .strip_suffix(" kb/s")
                .and_then(|rate| rate.parse::<f64>().ok())
                .filter(|rate| rate.is_finite() && *rate > 0. && *rate <= u32::MAX as f64)
            {
                format.bitrate_kbps = Some(bitrate.round() as u32).filter(|rate| *rate > 0);
            } else if let Some(channels) = input_channels(field) {
                format.channels = Some(channels);
            }
        }
        *format_slot = format;
    }
}
fn input_channels(field: &str) -> Option<u32> {
    match field {
        "mono" => Some(1),
        "stereo" | "downmix" => Some(2),
        "quad" | "quad(side)" => Some(4),
        "hexagonal" => Some(6),
        "octagonal" => Some(8),
        _ => {
            let count = field
                .split_once(" channels")
                .and_then(|(number, _)| number.parse::<u32>().ok())
                .or_else(|| {
                    let layout = field.split('(').next()?;
                    let (main, lfe) = layout.split_once('.')?;
                    main.parse::<u32>()
                        .ok()?
                        .checked_add(lfe.parse::<u32>().ok()?)
                });
            count.filter(|count| (1..=64).contains(count))
        }
    }
}

fn read_input_telemetry(
    mut stderr: impl Read,
    state: &RemoteState,
    generation: u64,
    cancelled: &AtomicBool,
) {
    const MAX_LINE: usize = 8192;
    let mut parser = InputTelemetry::default();
    let mut bytes = [0u8; 2048];
    let mut line = Vec::new();
    let mut oversized = false;
    while let Ok(count) = stderr.read(&mut bytes) {
        if count == 0
            || cancelled.load(Ordering::Acquire)
            || state.generation.load(Ordering::Acquire) != generation
        {
            break;
        }
        for byte in &bytes[..count] {
            if *byte == b'\n' || *byte == b'\r' {
                if !oversized {
                    // Raw stderr can contain signed URLs and proxy capabilities.
                    // Consume numeric telemetry and explicit ICY title updates;
                    // never retain/log the raw line or private source URL.
                    parser.consume(&String::from_utf8_lossy(&line), state, generation);
                }
                line.clear();
                oversized = false;
            } else if line.len() < MAX_LINE && !oversized {
                line.push(*byte);
            } else {
                oversized = true;
                line.clear();
            }
        }
    }
    if !oversized
        && !cancelled.load(Ordering::Acquire)
        && state.generation.load(Ordering::Acquire) == generation
    {
        parser.consume(&String::from_utf8_lossy(&line), state, generation);
    }
}

impl RemoteDecoder {
    pub fn open_with_state(
        url: String,
        live: bool,
        state: Option<Arc<RemoteState>>,
    ) -> Result<Self> {
        Self::start(
            url,
            state.unwrap_or_else(|| {
                Arc::new(RemoteState {
                    live,
                    ..Default::default()
                })
            }),
            Duration::ZERO,
        )
    }
    fn start(url: String, state: Arc<RemoteState>, position: Duration) -> Result<Self> {
        *state.error.lock().unwrap() = None;
        let generation = state
            .generation
            .fetch_add(1, Ordering::AcqRel)
            .wrapping_add(1);
        *state.format.lock().unwrap() = Default::default();
        *state.title.lock().unwrap() = None;
        let cancelled = Arc::new(AtomicBool::new(false));
        let transport = crate::media_transport::Transport::start(&url, cancelled.clone())?;
        let mut child = command(transport.url(), position).spawn()
            .context("Remote audio backend is missing. Install/bundle FFmpeg using tests/setup-remote-backend.ps1")?;
        let mut stdout = child.stdout.take().unwrap();
        let stderr = child.stderr.take().unwrap();
        let child = Arc::new(Mutex::new(child));
        let (sender, receiver) = mpsc::sync_channel(4); // <= 64 KiB PCM, plus decoder block.
        let telemetry = state.clone();
        let telemetry_cancelled = cancelled.clone();
        std::thread::spawn(move || {
            read_input_telemetry(stderr, &telemetry, generation, &telemetry_cancelled);
        });
        let process_cancelled = cancelled.clone();
        let process = child.clone();
        let telemetry = state.clone();
        std::thread::spawn(move || {
            let mut bytes = [0u8; 16384];
            let mut decoded_samples = 0u64;
            loop {
                // read_exact preserves f32 alignment across arbitrary pipe reads.
                let mut count = 0;
                while count < bytes.len() {
                    match stdout.read(&mut bytes[count..]) {
                        Ok(0) | Err(_) => break,
                        Ok(n) => count += n,
                    }
                }
                if count > 0 {
                    decoded_samples += (count / 4) as u64;
                    let pcm = bytes[..count]
                        .chunks_exact(4)
                        .map(|b| f32::from_le_bytes(b.try_into().unwrap()))
                        .map(|s| if s.is_finite() { s } else { 0. })
                        .collect();
                    if sender.send(pcm).is_err() {
                        return;
                    }
                }
                if count < bytes.len() {
                    break;
                }
            }
            let mut status = None;
            for _ in 0..20 {
                status = process
                    .lock()
                    .ok()
                    .and_then(|mut c| c.try_wait().ok().flatten());
                if status.is_some() {
                    break;
                }
                std::thread::sleep(Duration::from_millis(5));
            }
            let duration = telemetry.duration_ms.load(Ordering::Acquire);
            let truncated =
                duration > 0 && decoded_samples / 96 + position.as_millis() as u64 + 500 < duration;
            if !process_cancelled.load(Ordering::Acquire)
                && (telemetry.live || truncated || status.is_none_or(|s| !s.success()))
            {
                *telemetry.error.lock().unwrap() = Some(if decoded_samples == 0 {
                    "The remote audio could not be opened. Check the URL/connection or choose Next."
                        .into()
                } else if telemetry.live {
                    "The live stream disconnected. Retry Play or choose Next.".into()
                } else {
                    "The remote audio could not be decoded or the connection failed. Retry or choose Next.".into()
                });
            }
        });
        Ok(Self {
            url,
            state,
            child,
            receiver,
            cancelled,
            _transport: transport,
            samples: VecDeque::new(),
            cancel: None,
            last_pcm: Instant::now(),
            ended: false,
        })
    }
    pub fn cancel_on(&mut self, cancel: Arc<AtomicBool>) {
        self.cancel = Some(cancel);
    }
    fn kill(&self) {
        self.cancelled.store(true, Ordering::Release);
        if let Ok(mut child) = self.child.lock() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}
impl Drop for RemoteDecoder {
    fn drop(&mut self) {
        self.kill();
    }
}
impl Iterator for RemoteDecoder {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        if self.ended {
            return None;
        }
        loop {
            if self
                .cancel
                .as_ref()
                .is_some_and(|c| c.load(Ordering::Acquire))
            {
                self.ended = true;
                self.kill();
                return None;
            }
            if let Some(sample) = self.samples.pop_front() {
                return Some(sample);
            }
            match self.receiver.recv_timeout(Duration::from_millis(100)) {
                Ok(pcm) => {
                    self.last_pcm = Instant::now();
                    self.samples.extend(pcm);
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => {
                    self.ended = true;
                    if self.state.error().is_none()
                        && self.state.duration_ms.load(Ordering::Acquire) == 0
                    {
                        *self.state.error.lock().unwrap() = Some(
                            "No playable remote audio was received. Check the URL or choose Next."
                                .into(),
                        );
                    }
                    return None;
                }
                Err(mpsc::RecvTimeoutError::Timeout) if self.last_pcm.elapsed() >= TIMEOUT => {
                    *self.state.error.lock().unwrap() = Some(
                        "Remote audio timed out. Check the connection, retry Play or choose Next."
                            .into(),
                    );
                    self.ended = true;
                    self.kill();
                    return None;
                }
                Err(_) => {}
            }
        }
    }
}
impl Source for RemoteDecoder {
    fn current_span_len(&self) -> Option<usize> {
        None
    }
    fn channels(&self) -> rodio::ChannelCount {
        2.try_into().unwrap()
    }
    fn sample_rate(&self) -> rodio::SampleRate {
        48000.try_into().unwrap()
    }
    fn total_duration(&self) -> Option<Duration> {
        let ms = self.state.duration_ms.load(Ordering::Acquire);
        (ms > 0 && !self.state.live).then_some(Duration::from_millis(ms))
    }
    fn try_seek(&mut self, position: Duration) -> std::result::Result<(), SeekError> {
        if self.state.live {
            return Err(SeekError::NotSupported {
                underlying_source: "live stream",
            });
        }
        self.kill();
        let mut replacement =
            Self::start(self.url.clone(), self.state.clone(), position).map_err(|_| {
                SeekError::NotSupported {
                    underlying_source: "remote server",
                }
            })?;
        replacement.cancel = self.cancel.clone();
        *self = replacement;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn parses_only_finite_backend_duration() {
        assert_eq!(
            duration("  Duration: 01:02:03.45, start: 0.000000"),
            Some(3723450)
        );
        assert_eq!(duration("  Duration: N/A, start: 0"), None);
    }
    #[test]
    fn icy_titles_parse_ffmpeg_context_and_clear_on_blank_update() {
        let state = RemoteState::default();
        let mut parser = InputTelemetry::default();
        parser.consume(
            "[http @ 0x1234] Metadata update for StreamTitle: Artist - Song",
            &state,
            0,
        );
        assert_eq!(state.stream_title().as_deref(), Some("Artist - Song"));
        parser.consume(
            "[http @ 0x1234] Metadata update for StreamTitle: ",
            &state,
            0,
        );
        assert_eq!(state.stream_title(), None);
    }
    #[test]
    fn input_telemetry_ignores_output_normalization_and_unselected_streams() {
        let state = RemoteState::default();
        let log = b"Input #0, matroska, from 'http://localhost/private?token=secret':\n  Duration: 00:00:06.00, start: 0.000, bitrate: 800 kb/s\n  Stream #0:0: Video: h264, 1920x1080\n  Stream #0:1(eng): Audio: mp3 (mp3float), 44100 Hz, mono, fltp, 128 kb/s\n  Stream #0:2: Audio: aac, 96000 Hz, 5.1, fltp, 320 kb/s\nOutput #0, f32le, to 'pipe:1':\n  Stream #0:0: Audio: pcm_f32le, 48000 Hz, stereo, flt, 3072 kb/s\n";
        read_input_telemetry(&log[..], &state, 0, &AtomicBool::new(false));
        assert_eq!(
            state.input_format(),
            crate::metadata::InputFormat {
                sample_rate: Some(44_100),
                channels: Some(1),
                bitrate_kbps: Some(128)
            }
        );
        assert_eq!(state.duration_ms.load(Ordering::Acquire), 6000);
        assert_eq!(state.error(), None);
    }
    #[test]
    fn telemetry_updates_input_and_keeps_unknown_fields_unknown() {
        let state = RemoteState {
            live: true,
            ..Default::default()
        };
        let mut parser = InputTelemetry::default();
        parser.consume("Input #0, hls, from 'private':", &state, 0);
        parser.consume(
            "Stream #0:0: Audio: aac, 32000 Hz, 5.1(side), fltp, 192 kb/s",
            &state,
            0,
        );
        assert_eq!(state.input_format().channels, Some(6));
        parser.consume("Stream #0:0: Audio: aac, 44100 Hz, stereo, fltp", &state, 0);
        assert_eq!(
            state.input_format(),
            crate::metadata::InputFormat {
                sample_rate: Some(44_100),
                channels: Some(2),
                bitrate_kbps: None
            }
        );
        parser.consume("Duration: 00:00:06.00, start: 0", &state, 0);
        assert_eq!(state.duration_ms.load(Ordering::Acquire), 0);
        state.generation.store(1, Ordering::Release);
        parser.consume(
            "Stream #0:0: Audio: aac, 96000 Hz, 7.1, fltp, 512 kb/s",
            &state,
            0,
        );
        assert_eq!(
            state.input_format().sample_rate,
            Some(44_100),
            "obsolete stderr cannot overwrite a restarted decoder"
        );
    }
    #[test]
    fn telemetry_bounds_lines_and_cancels_without_storing_raw_errors() {
        let state = RemoteState::default();
        let mut log = b"Input #0, mp3, from 'private':\n".to_vec();
        log.extend(vec![b'x'; 20_000]);
        log.extend(b"\nStream #0:0: Audio: mp3, 22050 Hz, mono, fltp, 64 kb/s\n");
        read_input_telemetry(&log[..], &state, 0, &AtomicBool::new(false));
        assert_eq!(state.input_format().sample_rate, Some(22_050));
        let cancelled = RemoteState::default();
        read_input_telemetry(&log[..], &cancelled, 0, &AtomicBool::new(true));
        assert_eq!(cancelled.input_format(), Default::default());
        assert_eq!(cancelled.error(), None);
        for field in [
            "0 channels",
            "128 channels",
            "unknown",
            "NaN Hz",
            "inf kb/s",
        ] {
            assert_eq!(input_channels(field), None);
        }
    }
    #[test]
    #[ignore = "requires loopback fixture server and qualified FFmpeg"]
    fn remote_fixture_repeated_seek_and_drop_reap_children() {
        let base = std::env::var("CROSSAMP_FIXTURE_URL").unwrap();
        let mut decoder =
            RemoteDecoder::open_with_state(format!("{base}/tone.flac"), false, None).unwrap();
        let mut children = Vec::new();
        let mut routes = Vec::new();
        for second in 1..=3 {
            assert!(decoder.by_ref().take(4096).any(|v| v.abs() > 0.005));
            children.push(decoder.child.clone());
            routes.push(decoder._transport.url().to_owned());
            decoder.try_seek(Duration::from_secs(second)).unwrap();
        }
        children.push(decoder.child.clone());
        routes.push(decoder._transport.url().to_owned());
        drop(decoder);
        for child in children {
            assert!(child.lock().unwrap().try_wait().unwrap().is_some());
        }
        for route in routes {
            let url = url::Url::parse(&route).unwrap();
            assert!(std::net::TcpStream::connect(("127.0.0.1", url.port().unwrap())).is_err());
        }
    }
}
