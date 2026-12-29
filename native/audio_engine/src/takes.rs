// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! The recording bus is pre-monitor and pre-master. Dry samples retain their
//! capture timing. For positive input compensation D, mixed frame n combines
//! music[n] with wet[n+D]. The worker delays the music and flushes its last
//! D frames with silence on the vocal branch, preserving the take duration.
//! A private <id>.part directory keeps both WAVs and metadata together until
//! one directory rename publishes the complete set.

use anyhow::{anyhow, bail, ensure, Context, Result};
use std::{
    fs::{self, File, OpenOptions},
    io::{BufWriter, Read, Seek, Write},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc::{sync_channel, Receiver, SyncSender},
        Arc, Mutex,
    },
    thread::JoinHandle,
    time::{SystemTime, UNIX_EPOCH},
};

const RATE: u32 = 48_000;
const HEADER: u64 = 44;
const BYTE_LIMIT: u64 = 2 * 1024 * 1024 * 1024;
const FRAME_LIMIT: u64 = 2 * 3600 * RATE as u64;
const META_LIMIT: u64 = 128 * 1024;
pub(crate) const BLOCK: usize = 256;

#[derive(Clone, Copy, Default)]
pub(crate) struct Frame {
    pub dry: f32,
    pub wet: f32,
    pub music: [f32; 2],
}

pub(crate) struct Spec {
    pub source: String,
    pub start_ms: u64,
    pub tempo: u32,
    pub semitones: i32,
    pub compensation_ms: u32,
    pub dry: bool,
    pub mix: bool,
}

#[derive(Debug)]
pub(crate) struct Take {
    pub id: String,
    pub frames: u64,
    pub dry: bool,
    pub mix: bool,
    pub partial: bool,
    pub incomplete: bool,
    pub dropouts: u64,
    pub compensation_ms: u32,
}

// Keep storage inline. The bounded channel preallocates all block slots so
// push never has to allocate, wait for the worker or touch the filesystem.
#[allow(clippy::large_enum_variant)]
enum Message {
    Audio([Frame; BLOCK], usize),
    Finish(u64, bool),
}

pub(crate) struct Writer {
    tx: SyncSender<Message>,
    pub(crate) failed: Arc<AtomicBool>,
    worker: JoinHandle<Result<String>>,
}

impl Writer {
    pub fn start(root: &Path, spec: Spec) -> Result<Self> {
        ensure!(spec.dry || spec.mix, "Select a recording output");
        ensure!(spec.compensation_ms <= 500, "Invalid input compensation");
        ensure!(
            !spec.source.is_empty() && spec.source.len() <= 32768,
            "Invalid recording source"
        );
        check_root(root, true)?;
        let mut random = [0; 8];
        getrandom::getrandom(&mut random).map_err(|_| anyhow!("Cannot create recording ID"))?;
        let now = SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis();
        let id = format!("{now:013}-{:016x}", u64::from_le_bytes(random));
        let guard = Busy::acquire(&id)?;
        let dir = root.join(format!("{id}.part"));
        ensure!(!root.join(&id).try_exists()?, "Recording already exists");
        fs::create_dir(&dir).context("Cannot create recording folder")?;
        let files = Recording::open(&dir, &spec)
            .inspect_err(|_| {
                // No input has been accepted yet. A setup failure should not
                // leave an unusable interrupted take in the recordings list.
                let _ = remove_partial(&dir);
            })
            .context("Cannot start WAV recording")?;
        let (tx, rx) = sync_channel(128);
        let failed = Arc::new(AtomicBool::new(false));
        let error = failed.clone();
        let worker = std::thread::Builder::new()
            .name("crossamp-wav".into())
            .spawn(move || {
                let _guard = guard;
                let result = files
                    .record(rx, &dir, &id)
                    .context("Cannot save WAV recording");
                error.store(result.is_err(), Ordering::Release);
                result
            })?;
        Ok(Self { tx, failed, worker })
    }

    pub fn push(&self, frames: &[Frame; BLOCK], len: usize) -> bool {
        len <= BLOCK && self.tx.try_send(Message::Audio(*frames, len)).is_ok()
    }

    pub fn finish(self, dropouts: u64, incomplete: bool) -> Result<String> {
        // A disconnected receiver reports its original I/O error via join.
        let _ = self.tx.send(Message::Finish(dropouts, incomplete));
        self.worker
            .join()
            .map_err(|_| anyhow!("Recording worker stopped"))?
    }
}

struct Recording {
    dry: Option<BufWriter<File>>,
    mix: Option<BufWriter<File>>,
    delay: Vec<[f32; 2]>,
    frames: u64,
}

impl Recording {
    fn open(dir: &Path, spec: &Spec) -> Result<Self> {
        // Escaping the source keeps even a path containing newlines on one
        // line. It is an opaque identity and is never opened by recovery.
        let meta = format!(
            "schema=1\nsource={:?}\nstart_ms={}\ntempo_percent={}\nsemitones={}\ncompensation_ms={}\ndry={}\nmix={}\nsample_rate={RATE}\nformat=PCM16\n",
            spec.source, spec.start_ms, spec.tempo, spec.semitones, spec.compensation_ms, spec.dry, spec.mix
        );
        ensure!(
            meta.len() + 256 <= META_LIMIT as usize,
            "Recording metadata too large"
        );
        let mut file = File::create_new(dir.join("metadata.txt"))?;
        file.write_all(meta.as_bytes())?;
        file.sync_all()?;
        let open = |name: &str, channels| -> Result<_> {
            let mut wav = File::create_new(dir.join(name))?;
            wav.write_all(&header(channels, 0)?)?;
            Ok(BufWriter::new(wav))
        };
        Ok(Self {
            dry: spec.dry.then(|| open("dry.wav", 1)).transpose()?,
            mix: spec.mix.then(|| open("mix.wav", 2)).transpose()?,
            delay: vec![[0.0; 2]; (spec.compensation_ms * (RATE / 1000)) as usize],
            frames: 0,
        })
    }

    fn record(mut self, rx: Receiver<Message>, dir: &Path, id: &str) -> Result<String> {
        let (dropouts, incomplete) = loop {
            match rx.recv() {
                Ok(Message::Audio(block, len)) => self.write(&block[..len])?,
                Ok(Message::Finish(d, i)) => break (d, i),
                Err(_) => bail!("Recording interrupted"),
            }
        };
        if self.frames == 0 {
            drop(self);
            remove_partial(dir)?;
            bail!("Recording contains no audio");
        }
        if let Some(out) = &mut self.mix {
            let lag = self.delay.len() as u64;
            for n in self.frames.saturating_sub(lag)..self.frames {
                write_mix(out, self.delay[(n % lag) as usize], 0.0)?;
            }
            out.flush()?;
        }
        if let Some(out) = &mut self.dry {
            out.flush()?;
        }
        let frames = self.frames;
        drop(self);
        publish(dir, id, Some(frames), dropouts, incomplete)?;
        Ok(id.to_owned())
    }

    fn write(&mut self, frames: &[Frame]) -> Result<()> {
        ensure!(
            self.frames + frames.len() as u64 <= FRAME_LIMIT,
            "Recording reached two hours"
        );
        for sample in frames {
            if let Some(out) = &mut self.dry {
                out.write_all(&pcm(sample.dry))?;
            }
            if let Some(out) = &mut self.mix {
                let lag = self.delay.len() as u64;
                let music = if lag == 0 {
                    sample.music
                } else {
                    std::mem::replace(&mut self.delay[(self.frames % lag) as usize], sample.music)
                };
                if self.frames >= lag {
                    write_mix(out, music, sample.wet)?;
                }
            }
            self.frames += 1;
        }
        Ok(())
    }
}

fn pcm(value: f32) -> [u8; 2] {
    ((value.clamp(-1.0, 1.0) * 32767.0).round() as i16).to_le_bytes()
}

fn write_mix(out: &mut impl Write, music: [f32; 2], wet: f32) -> Result<()> {
    let [l, r] = music.map(|v| v + wet);
    // Linked stereo peak limiting preserves the channel balance.
    let peak = 1.0_f32.max(l.abs()).max(r.abs());
    out.write_all(&pcm(l / peak))?;
    out.write_all(&pcm(r / peak))?;
    Ok(())
}

fn header(channels: u16, frames: u64) -> Result<[u8; 44]> {
    let align = channels * 2;
    ensure!(
        frames <= FRAME_LIMIT && frames * u64::from(align) <= BYTE_LIMIT - HEADER,
        "Recording too large"
    );
    let bytes = frames as u32 * u32::from(align);
    let mut wav = [0; 44];
    let mut out = &mut wav[..];
    out.write_all(b"RIFF")?;
    out.write_all(&(bytes + 36).to_le_bytes())?;
    out.write_all(b"WAVEfmt \x10\0\0\0\x01\0")?;
    out.write_all(&channels.to_le_bytes())?;
    out.write_all(&RATE.to_le_bytes())?;
    out.write_all(&(RATE * u32::from(align)).to_le_bytes())?;
    out.write_all(&align.to_le_bytes())?;
    out.write_all(b"\x10\0data")?;
    out.write_all(&bytes.to_le_bytes())?;
    Ok(wav)
}

// Exclude live takes and serialize recovery/discard for each ID. Never held
// on the audio thread, and a process exit releases all reservations.
static ACTIVE: Mutex<Vec<String>> = Mutex::new(Vec::new());

struct Busy(String);
impl Busy {
    fn acquire(id: &str) -> Result<Self> {
        ensure!(valid_id(id), "Invalid recording ID");
        let mut active = ACTIVE.lock().unwrap();
        ensure!(!active.iter().any(|x| x == id), "Recording in progress");
        active.push(id.to_owned());
        Ok(Self(id.to_owned()))
    }
}
impl Drop for Busy {
    fn drop(&mut self) {
        ACTIVE.lock().unwrap().retain(|x| x != &self.0);
    }
}

fn valid_id(id: &str) -> bool {
    let Some((date, salt)) = id.split_once('-') else {
        return false;
    };
    date.len() == 13
        && date.bytes().all(|c| c.is_ascii_digit())
        && salt.len() == 16
        && salt
            .bytes()
            .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
}

fn checked(path: &Path) -> Result<fs::Metadata> {
    let info = path.symlink_metadata()?;
    ensure!(!info.is_symlink(), "Unexpected recording link");
    #[cfg(windows)]
    {
        use std::os::windows::{fs::MetadataExt, io::AsRawHandle};
        use windows_sys::Win32::Storage::FileSystem::{
            GetFileInformationByHandle, BY_HANDLE_FILE_INFORMATION, FILE_ATTRIBUTE_REPARSE_POINT,
        };
        ensure!(
            info.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT == 0,
            "Unexpected recording reparse point"
        );
        if info.is_file() {
            let file = File::open(path)?;
            let mut details = BY_HANDLE_FILE_INFORMATION::default();
            // SAFETY: the live file owns this handle and the output points
            // to a valid, writable BY_HANDLE_FILE_INFORMATION for this call.
            if unsafe { GetFileInformationByHandle(file.as_raw_handle(), &mut details) } == 0 {
                return Err(std::io::Error::last_os_error().into());
            }
            ensure!(
                details.nNumberOfLinks == 1,
                "Unexpected recording hard link"
            );
        }
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        ensure!(
            !info.is_file() || info.nlink() == 1,
            "Unexpected recording hard link"
        );
    }
    Ok(info)
}

fn check_root(root: &Path, create: bool) -> Result<()> {
    ensure!(
        root.is_absolute()
            && !root
                .components()
                .any(|c| c == std::path::Component::ParentDir),
        "Expected an absolute app recording directory"
    );
    if let Some(parent) = root.parent() {
        if parent.try_exists()? {
            ensure!(checked(parent)?.is_dir(), "Invalid app recording parent");
        }
    }
    if create {
        fs::create_dir_all(root)?;
    }
    ensure!(checked(root)?.is_dir(), "Invalid recording directory");
    Ok(())
}

fn check_contents(dir: &Path) -> Result<Vec<PathBuf>> {
    ensure!(checked(dir)?.is_dir(), "Invalid take folder");
    let mut files = Vec::new();
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        ensure!(
            matches!(
                path.file_name().and_then(|s| s.to_str()),
                Some("metadata.txt" | "metadata.tmp" | "dry.wav" | "mix.wav")
            ) && checked(&path)?.is_file(),
            "Unexpected file in recording"
        );
        files.push(path);
    }
    Ok(files)
}

fn read_meta(dir: &Path, id: &str, partial: bool) -> Result<(Take, String)> {
    let mut meta = String::new();
    File::open(dir.join("metadata.txt"))?
        .take(META_LIMIT + 1)
        .read_to_string(&mut meta)?;
    ensure!(
        meta.len() as u64 <= META_LIMIT,
        "Recording metadata too large"
    );
    let field = |key: &str| meta.lines().find_map(|s| s.strip_prefix(key));
    let required = |key: &str| field(key).context("Missing recording metadata");
    ensure!(
        required("schema=")? == "1"
            && required("sample_rate=")? == "48000"
            && required("format=")? == "PCM16",
        "Unsupported recording format"
    );
    let take = Take {
        id: id.to_owned(),
        dry: required("dry=")?.parse()?,
        mix: required("mix=")?.parse()?,
        compensation_ms: required("compensation_ms=")?.parse()?,
        frames: field("frames=").unwrap_or("0").parse()?,
        partial,
        incomplete: partial || required("incomplete=")?.parse()?,
        dropouts: field("dropouts=").unwrap_or("0").parse()?,
    };
    ensure!(
        (take.dry || take.mix) && take.compensation_ms <= 500 && take.frames <= FRAME_LIMIT,
        "Invalid recording metadata"
    );
    Ok((take, meta))
}

fn outputs(take: &Take) -> impl Iterator<Item = (&'static str, u16)> {
    take.dry
        .then_some(("dry.wav", 1))
        .into_iter()
        .chain(take.mix.then_some(("mix.wav", 2)))
}

fn inspect(dir: &Path, take: &Take) -> Result<u64> {
    let mut common = FRAME_LIMIT;
    for (name, channels) in outputs(take) {
        let mut file = File::open(dir.join(name))?;
        let len = file.metadata()?.len();
        ensure!((HEADER..=BYTE_LIMIT).contains(&len), "Invalid WAV length");
        let frames = (len - HEADER) / (2 * u64::from(channels));
        let mut actual = [0; 44];
        file.read_exact(&mut actual)?;
        let expected = header(channels, frames)?;
        // An interrupted header may still have the original zero sizes.
        ensure!(
            actual[..4] == expected[..4] && actual[8..40] == expected[8..40],
            "Invalid WAV header"
        );
        if !take.partial {
            ensure!(
                actual == expected
                    && frames == take.frames
                    && len == HEADER + frames * 2 * u64::from(channels),
                "Incomplete WAV file"
            );
        }
        common = common.min(frames);
    }
    Ok(common)
}

fn publish(
    dir: &Path,
    id: &str,
    expected: Option<u64>,
    dropouts: u64,
    incomplete: bool,
) -> Result<()> {
    let target = dir.with_file_name(id);
    ensure!(!target.try_exists()?, "Recording already exists");
    check_contents(dir)?;
    let (take, meta) = read_meta(dir, id, true)?;
    let frames = inspect(dir, &take)?;
    ensure!(
        frames > 0 && expected.is_none_or(|n| n == frames),
        "Missing recorded audio"
    );
    for (name, channels) in outputs(&take) {
        let mut file = OpenOptions::new().write(true).open(dir.join(name))?;
        // On recovery, keep complete frames shared by every requested track.
        file.set_len(HEADER + frames * 2 * u64::from(channels))?;
        file.rewind()?;
        file.write_all(&header(channels, frames)?)?;
        file.sync_all()?;
    }
    let tmp = dir.join("metadata.tmp");
    if tmp.try_exists()? {
        fs::remove_file(&tmp)?;
    }
    let mut out = File::create_new(&tmp)?;
    let base = meta.split("\nframes=").next().unwrap().trim_end();
    let dropouts = dropouts.max(take.dropouts);
    let incomplete = incomplete || dropouts > 0 || expected.is_none();
    writeln!(
        out,
        "{base}\nframes={frames}\ndropouts={dropouts}\nincomplete={incomplete}"
    )?;
    out.sync_all()?;
    drop(out);
    fs::rename(tmp, dir.join("metadata.txt"))?;
    fs::rename(dir, target)?;
    Ok(())
}

pub(crate) fn list(root: &Path) -> Result<Vec<Take>> {
    if !root.try_exists()? {
        return Ok(vec![]);
    }
    check_root(root, false)?;
    let mut takes = Vec::new();
    for entry in fs::read_dir(root)? {
        let dir = entry?.path();
        let Some(name) = dir.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        let suffix = name.strip_suffix(".part");
        let partial = suffix.is_some();
        let id = suffix.unwrap_or(name);
        let Ok(_guard) = Busy::acquire(id) else {
            continue;
        };
        if check_contents(&dir).is_err() {
            continue;
        }
        match read_meta(&dir, id, partial) {
            Ok((mut take, _)) => {
                match inspect(&dir, &take) {
                    Ok(frames) => take.frames = frames,
                    Err(_) if partial => take.frames = 0,
                    Err(_) => continue,
                }
                takes.push(take);
            }
            // Even a crash creating the initial manifest must be discardable.
            Err(_) if partial => takes.push(Take {
                id: id.to_owned(),
                frames: 0,
                dry: false,
                mix: false,
                partial: true,
                incomplete: true,
                dropouts: 0,
                compensation_ms: 0,
            }),
            Err(_) => continue,
        }
    }
    takes.sort_unstable_by(|a, b| b.id.cmp(&a.id));
    Ok(takes)
}

pub(crate) fn recover(root: &Path, id: &str) -> Result<()> {
    let _guard = Busy::acquire(id)?;
    check_root(root, false)?;
    publish(&root.join(format!("{id}.part")), id, None, 0, true)
}

pub(crate) fn discard(root: &Path, id: &str) -> Result<()> {
    let _guard = Busy::acquire(id)?;
    check_root(root, false)?;
    remove_partial(&root.join(format!("{id}.part")))
}

// The caller owns the Busy reservation. Check every entry before removing
// anything, including when rolling back an empty recording.
fn remove_partial(dir: &Path) -> Result<()> {
    for path in check_contents(dir)? {
        fs::remove_file(path)?;
    }
    fs::remove_dir(dir)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec() -> Spec {
        Spec {
            source: "song.wav\nframes=123".into(),
            start_ms: 1735,
            tempo: 90,
            semitones: -2,
            compensation_ms: 1,
            dry: true,
            mix: true,
        }
    }

    fn samples(path: &Path, channels: u16, frames: usize) -> Vec<i16> {
        let wav = fs::read(path).unwrap();
        let bytes = frames * 2 * channels as usize;
        assert_eq!(&wav[..4], b"RIFF");
        assert_eq!(&wav[4..8], &((bytes + 36) as u32).to_le_bytes());
        assert_eq!(&wav[8..16], b"WAVEfmt ");
        assert_eq!(&wav[20..22], &[1, 0]);
        assert_eq!(&wav[22..24], &channels.to_le_bytes());
        assert_eq!(&wav[24..28], &48000u32.to_le_bytes());
        assert_eq!(&wav[34..40], b"\x10\0data");
        assert_eq!(&wav[40..44], &(bytes as u32).to_le_bytes());
        assert_eq!(wav.len(), bytes + 44);
        wav[44..]
            .chunks_exact(2)
            .map(|p| i16::from_le_bytes([p[0], p[1]]))
            .collect()
    }

    #[test]
    fn compensation_crosses_blocks_keeps_raw_timing_and_flushes_music_tail() -> Result<()> {
        let root = tempfile::tempdir()?;
        let writer = Writer::start(root.path(), spec())?;
        assert!(!writer.failed.load(Ordering::Acquire));
        assert!(list(root.path())?.is_empty());
        let mut block = [Frame::default(); BLOCK];
        block[BLOCK - 1].music = [0.75, 0.0];
        assert!(writer.push(&block, BLOCK));
        let mut tail = [Frame::default(); BLOCK];
        tail[47].dry = -0.5;
        tail[47].wet = 0.75;
        tail[49].music = [0.25, -0.25];
        assert!(writer.push(&tail, 50));
        let id = writer.finish(0, false)?;
        let dir = root.path().join(&id);
        let dry = samples(&dir.join("dry.wav"), 1, BLOCK + 50);
        let mix = samples(&dir.join("mix.wav"), 2, BLOCK + 50);
        assert_eq!(dry[BLOCK + 47], -16384);
        assert_eq!(dry[BLOCK - 1], 0);
        assert_eq!(&mix[2 * (BLOCK - 1)..2 * BLOCK], &[32767, 16384]);
        assert_eq!(&mix[2 * (BLOCK + 49)..], &[8192, -8192]);
        let meta = fs::read_to_string(dir.join("metadata.txt"))?;
        assert!(meta.contains("song.wav\\nframes=123"));
        assert!(meta.contains("start_ms=1735\ntempo_percent=90\nsemitones=-2"));
        let takes = list(root.path())?;
        assert_eq!(takes.len(), 1);
        assert_eq!(takes[0].frames, (BLOCK + 50) as u64);
        assert!(!takes[0].partial && !takes[0].incomplete);
        assert!(discard(root.path(), &id).is_err());
        assert!(recover(root.path(), &id).is_err());
        Ok(())
    }

    #[test]
    fn single_outputs_dropouts_and_shorter_than_delay() -> Result<()> {
        let root = tempfile::tempdir()?;
        for dry in [true, false] {
            let writer = Writer::start(
                root.path(),
                Spec {
                    dry,
                    mix: !dry,
                    compensation_ms: 500,
                    ..spec()
                },
            )?;
            let block = [Frame {
                dry: -1.0,
                wet: 1.0,
                music: [0.0, 0.5],
            }; BLOCK];
            assert!(writer.push(&block, 1));
            let id = writer.finish(4, false)?;
            let dir = root.path().join(&id);
            assert_eq!(dir.join("dry.wav").exists(), dry);
            assert_eq!(dir.join("mix.wav").exists(), !dry);
            if dry {
                assert_eq!(samples(&dir.join("dry.wav"), 1, 1), [-32767]);
            } else {
                assert_eq!(samples(&dir.join("mix.wav"), 2, 1), [0, 16384]);
            }
            let take = list(root.path())?.into_iter().find(|t| t.id == id).unwrap();
            assert!(take.incomplete && !take.partial);
            assert_eq!(take.dropouts, 4);
        }
        Ok(())
    }

    #[test]
    fn interrupted_take_requires_explicit_recovery_and_trims_partial_frames() -> Result<()> {
        let root = tempfile::tempdir()?;
        let writer = Writer::start(
            root.path(),
            Spec {
                compensation_ms: 0,
                ..spec()
            },
        )?;
        let dir = fs::read_dir(root.path())?.next().unwrap()?.path();
        let id = dir.file_stem().unwrap().to_str().unwrap();
        assert!(discard(root.path(), id).is_err());
        assert!(recover(root.path(), id).is_err());
        assert!(writer.push(&[Frame::default(); BLOCK], BLOCK));
        drop(writer.tx);
        assert!(writer.worker.join().unwrap().is_err());
        OpenOptions::new()
            .write(true)
            .open(dir.join("mix.wav"))?
            .set_len(44 + 4 * 43 + 3)?;
        let take = list(root.path())?.remove(0);
        assert!(take.partial && take.incomplete);
        assert_eq!(take.frames, 43);
        recover(root.path(), id)?;
        assert!(!dir.exists());
        let take = list(root.path())?.remove(0);
        assert!(!take.partial && take.incomplete);
        samples(&root.path().join(id).join("dry.wav"), 1, 43);
        samples(&root.path().join(id).join("mix.wav"), 2, 43);
        Ok(())
    }

    #[test]
    fn setup_failure_and_stop_before_first_frame_leave_no_empty_take() -> Result<()> {
        let root = tempfile::tempdir()?;
        let invalid = Spec {
            // Escaping control characters exceeds the metadata size limit.
            source: "\u{1}".repeat(32768),
            ..spec()
        };
        assert!(Writer::start(root.path(), invalid).is_err());
        assert_eq!(fs::read_dir(root.path())?.count(), 0);
        let writer = Writer::start(root.path(), spec())?;
        assert!(writer.finish(0, false).is_err());
        assert_eq!(fs::read_dir(root.path())?.count(), 0);
        Ok(())
    }

    #[test]
    fn failed_finalization_is_discardable_and_rejects_unexpected_paths() -> Result<()> {
        let root = tempfile::tempdir()?;
        let writer = Writer::start(root.path(), spec())?;
        assert!(writer.push(&[Frame::default(); BLOCK], BLOCK));
        let dir = fs::read_dir(root.path())?.next().unwrap()?.path();
        let id = dir.file_stem().unwrap().to_str().unwrap();
        fs::remove_file(dir.join("metadata.txt"))?;
        assert!(writer.finish(0, false).is_err());
        assert!(list(root.path())?[0].partial);
        assert!(recover(root.path(), id).is_err());
        assert!(discard(root.path(), &format!("../{id}")).is_err());
        fs::write(dir.join("other"), b"keep")?;
        assert!(discard(root.path(), id).is_err());
        assert!(dir.join("other").exists());
        fs::remove_file(dir.join("other"))?;
        discard(root.path(), id)?;
        assert!(!dir.exists());
        Ok(())
    }

    #[test]
    fn recovery_never_changes_a_linked_file() -> Result<()> {
        let root = tempfile::tempdir()?;
        let id = "1234567890123-0123456789abcdef";
        let dir = root.path().join(format!("{id}.part"));
        fs::create_dir(&dir)?;
        let mut files = Recording::open(
            &dir,
            &Spec {
                dry: false,
                compensation_ms: 0,
                ..spec()
            },
        )?;
        files.write(&[Frame::default(); 2])?;
        drop(files);
        let source = root.path().join("outside.wav");
        fs::hard_link(dir.join("mix.wav"), &source)?;
        let before = fs::read(&source)?;
        assert!(recover(root.path(), id).is_err());
        assert!(discard(root.path(), id).is_err());
        assert_eq!(fs::read(&source)?, before);
        Ok(())
    }

    #[test]
    fn queue_and_duration_are_bounded() -> Result<()> {
        let (tx, _rx) = sync_channel(1);
        let writer = Writer {
            tx,
            failed: Arc::new(AtomicBool::new(false)),
            worker: std::thread::spawn(|| Ok(String::new())),
        };
        let block = [Frame::default(); BLOCK];
        assert!(writer.push(&block, BLOCK));
        assert!(!writer.push(&block, BLOCK));
        assert!(!writer.push(&block, BLOCK + 1));
        let root = tempfile::tempdir()?;
        let mut files = Recording::open(root.path(), &spec())?;
        files.frames = FRAME_LIMIT - 1;
        files.write(&block[..1])?;
        assert!(files.write(&block[..1]).is_err());
        assert!(header(2, FRAME_LIMIT + 1).is_err());
        Ok(())
    }
}
