//! FFmpeg demuxes remote audio in a cancellable child process. Only bounded
//! PCM crosses into our existing Rodio mixer; no network I/O on owner/callback.
use anyhow::{Context, Result};
use rodio::{source::SeekError, Source};
use std::{
    collections::VecDeque,
    io::{BufRead, BufReader, Read},
    path::PathBuf,
    process::{Child, Command, Stdio},
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        mpsc, Arc, Mutex,
    },
    time::{Duration, Instant},
};

const TIMEOUT: Duration = Duration::from_secs(12);
pub(crate) const LIVE_NOTICE: &str = "Live/unknown-length stream boundary: using Original (Eredeti); Radio/DJ analysis and seek are unavailable.";

#[derive(Default)]
pub(crate) struct RemoteState {
    pub duration_ms: AtomicU64,
    pub live: bool,
    pub error: Mutex<Option<String>>,
}
impl RemoteState {
    pub fn is_live(&self) -> bool {
        self.live || self.duration_ms.load(Ordering::Acquire) == 0
    }
    pub fn error(&self) -> Option<String> {
        self.error.lock().ok().and_then(|e| e.clone())
    }
}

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
        "info",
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
        let cancelled = Arc::new(AtomicBool::new(false));
        let transport = crate::media_transport::Transport::start(&url, cancelled.clone())?;
        let mut child = command(transport.url(), position).spawn()
            .context("Remote audio backend is missing. Install/bundle FFmpeg using tests/setup-remote-backend.ps1")?;
        let mut stdout = child.stdout.take().unwrap();
        let stderr = child.stderr.take().unwrap();
        let child = Arc::new(Mutex::new(child));
        let (sender, receiver) = mpsc::sync_channel(4); // <= 64 KiB PCM, plus decoder block.
        let telemetry = state.clone();
        std::thread::spawn(move || {
            for line in BufReader::new(stderr)
                .lines()
                .map_while(std::result::Result::ok)
            {
                if !telemetry.live {
                    if let Some(ms) = duration(&line) {
                        telemetry.duration_ms.store(ms, Ordering::Release);
                    }
                }
            }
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
