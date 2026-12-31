// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! Canonical, frame-aligned package stems. Only the owner and decode workers
//! touch files or the registry. The device reads a shared level once per frame.
use anyhow::{bail, ensure, Context, Result};
use std::{
    collections::HashMap,
    fs::File,
    io::{BufReader, Read, Seek, SeekFrom},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU32, Ordering},
        Arc, LazyLock, Mutex,
    },
    time::Duration,
};

pub(crate) type Level = Arc<AtomicU32>;
static LEVELS: LazyLock<Mutex<HashMap<PathBuf, Level>>> = LazyLock::new(Default::default);

pub(crate) fn managed(path: &Path) -> bool {
    let Some(package) = path.parent() else {
        return false;
    };
    path.is_absolute()
        && path.file_name().is_some_and(|s| s == "backing.wav")
        && package
            .parent()
            .is_some_and(|p| p.ends_with("karaoke/packages"))
        && package
            .file_name()
            .and_then(|s| s.to_str())
            .is_some_and(|id| {
                id.len() == 32 && id.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
            })
}

fn level(path: &Path) -> Level {
    LEVELS
        .lock()
        .unwrap()
        .entry(path.to_owned())
        .or_default()
        .clone()
}

pub(crate) fn set_gain(path: &Path, gain: f64) -> Result<()> {
    ensure!(managed(path), "Choose a managed karaoke backing path");
    ensure!(
        (0.0..=1.0).contains(&gain),
        "Guide level must be between 0 and 1"
    );
    let known = LEVELS.lock().unwrap().get(path).cloned();
    // Allow configuration before loading the package. Subsequent slider
    // events update the same slot already held by every prepared occurrence.
    let slot = if let Some(slot) = known {
        slot
    } else {
        let (_, Some(guide)) = open(path, File::open(path)?)? else {
            bail!("This package has no guide track");
        };
        guide.level
    };
    slot.store((gain as f32).to_bits(), Ordering::Release);
    Ok(())
}

pub(crate) fn open(path: &Path, file: File) -> Result<(Wave, Option<Guide>)> {
    let backing = Wave::new(file).context("Invalid karaoke backing")?;
    let sibling = path.with_file_name("guide.wav");
    let guide = match sibling.symlink_metadata() {
        Ok(meta) => {
            ensure!(meta.is_file(), "Expected a regular guide file");
            let wave = Wave::new(File::open(sibling)?).context("Invalid karaoke guide")?;
            ensure!(
                wave.frames == backing.frames,
                "Karaoke tracks have different lengths"
            );
            Some(Guide {
                wave,
                level: level(path),
            })
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
        Err(e) => return Err(e.into()),
    };
    Ok((backing, guide))
}

// PCM16 stereo at 48 kHz has a fixed four-byte frame. Seeking by byte
// offset avoids independent codec packet rounding at practice boundaries.
pub(crate) struct Wave {
    file: BufReader<File>,
    frames: u64,
    remaining: u64,
}

impl Wave {
    fn new(mut file: File) -> Result<Self> {
        let mut h = [0; 44];
        file.read_exact(&mut h)?;
        let size = |at| u64::from(u32::from_le_bytes(h[at..at + 4].try_into().unwrap()));
        let bytes = size(40);
        ensure!(
            &h[..4] == b"RIFF"
                && size(4) == bytes + 36
                && &h[8..16] == b"WAVEfmt "
                && size(16) == 16
                && h[20..24] == [1, 0, 2, 0]
                && size(24) == 48_000
                && size(28) == 192_000
                && h[32..36] == [4, 0, 16, 0]
                && &h[36..40] == b"data"
                && bytes > 0
                && bytes % 4 == 0
                && file.metadata()?.len() == bytes + 44,
            "Expected a canonical 48 kHz stereo PCM16 WAV"
        );
        Ok(Self {
            file: BufReader::new(file),
            frames: bytes / 4,
            remaining: bytes / 2,
        })
    }

    pub fn duration(&self) -> Duration {
        Duration::from_nanos(self.frames * 1_000_000_000 / 48_000)
    }

    pub fn seek(&mut self, position: Duration) -> Result<(), rodio::source::SeekError> {
        let frame = (position.as_nanos() * 48_000 / 1_000_000_000).min(self.frames as u128) as u64;
        self.file
            .seek(SeekFrom::Start(44 + 4 * frame))
            .map_err(|e| rodio::source::SeekError::Other(Arc::new(e)))?;
        self.remaining = 2 * (self.frames - frame);
        Ok(())
    }
}

impl Iterator for Wave {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        self.remaining = self.remaining.checked_sub(1)?;
        let mut bytes = [0; 2];
        self.file.read_exact(&mut bytes).ok()?;
        Some(f32::from(i16::from_le_bytes(bytes)) / 32768.0)
    }
}

pub(crate) struct Guide {
    pub wave: Wave,
    pub level: Level,
}

impl Guide {
    pub fn mix_sample(&mut self, backing: f32) -> f32 {
        mix(
            backing,
            self.wave.next().unwrap_or_default(),
            gain(&self.level),
        )
    }
}

fn gain(level: &Level) -> f32 {
    f32::from_bits(level.load(Ordering::Acquire))
}

fn mix(backing: f32, guide: f32, gain: f32) -> f32 {
    if gain == 0.0 {
        backing
    } else {
        (backing + guide * gain).clamp(-1.0, 1.0)
    }
}

pub(crate) struct Block {
    pcm: Vec<f32>,
    level: Level,
    gain: f32,
}

impl Block {
    pub fn new(level: &Level, pcm: Vec<f32>) -> Self {
        Self {
            pcm,
            level: level.clone(),
            gain: 0.0,
        }
    }

    pub fn mix(&mut self, backing: f32, offset: usize) -> f32 {
        if offset % 2 == 0 {
            self.gain = gain(&self.level);
        }
        mix(
            backing,
            self.pcm.get(offset).copied().unwrap_or_default(),
            self.gain,
        )
    }
}
