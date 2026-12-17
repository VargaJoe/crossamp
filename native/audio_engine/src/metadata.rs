// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use symphonia::core::codecs::CODEC_TYPE_NULL;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::{
    Limit, MetadataOptions, MetadataRevision, StandardTagKey, StandardVisualKey,
};
use symphonia::core::probe::Hint;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct InputFormat {
    pub sample_rate: Option<u32>,
    pub channels: Option<u32>,
    pub bitrate_kbps: Option<u32>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrackMetadata {
    pub path: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_ms: u64,
    pub sample_rate: Option<u32>,
    pub channels: Option<u32>,
    pub bitrate_kbps: Option<u32>,
    pub error: Option<String>,
}

/// Library imports have their own metadata shape so queue probing stays compatible.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LibraryMetadata {
    pub path: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub genre: String,
    pub year: Option<u32>,
    pub duration_ms: u64,
    pub artwork_path: Option<String>,
    pub error: Option<String>,
}

pub fn probe_library_tracks(paths: Vec<String>, artwork_directory: String) -> Vec<LibraryMetadata> {
    let directory = Path::new(&artwork_directory);
    paths
        .into_iter()
        .map(|path| match probe(&path, true) {
            Ok(info) => LibraryMetadata {
                path,
                title: info.tags.title,
                artist: info.tags.artist,
                album: info.tags.album,
                genre: info.tags.genre,
                year: info.tags.year,
                duration_ms: info.duration_ms,
                // Artwork is optional. A read-only/full cache must not hide playable audio.
                artwork_path: info
                    .tags
                    .artwork
                    .and_then(|artwork| cache_artwork(directory, &artwork).ok())
                    .map(|path| path.to_string_lossy().into_owned()),
                error: None,
            },
            Err(error) => LibraryMetadata {
                path,
                title: String::new(),
                artist: String::new(),
                album: String::new(),
                genre: String::new(),
                year: None,
                duration_ms: 0,
                artwork_path: None,
                error: Some(error),
            },
        })
        .collect()
}

pub fn probe_tracks(paths: Vec<String>) -> Vec<TrackMetadata> {
    paths.into_iter().map(probe_track).collect()
}

fn probe_track(path: String) -> TrackMetadata {
    match probe(&path, false) {
        Ok(info) => TrackMetadata {
            path,
            title: info.tags.title,
            artist: info.tags.artist,
            album: info.tags.album,
            duration_ms: info.duration_ms,
            sample_rate: info.format.sample_rate,
            channels: info.format.channels,
            bitrate_kbps: info.format.bitrate_kbps,
            error: None,
        },
        Err(error) => TrackMetadata {
            path,
            title: String::new(),
            artist: String::new(),
            album: String::new(),
            duration_ms: 0,
            sample_rate: None,
            channels: None,
            bitrate_kbps: None,
            error: Some(error),
        },
    }
}

pub(crate) fn input_format(path: &str) -> InputFormat {
    probe(path, false)
        .map(|info| info.format)
        .unwrap_or_default()
}

const MAX_ARTWORK_BYTES: usize = 8 * 1024 * 1024;

#[derive(Default)]
struct TaggedMetadata {
    title: String,
    artist: String,
    album: String,
    genre: String,
    year: Option<u32>,
    year_priority: u8,
    artwork: Option<Artwork>,
}

struct Artwork {
    extension: &'static str,
    front_cover: bool,
    data: Vec<u8>,
}

struct ProbedMetadata {
    tags: TaggedMetadata,
    duration_ms: u64,
    format: InputFormat,
}

fn probe(path: &str, collect_artwork: bool) -> Result<ProbedMetadata, String> {
    let file = File::open(path).map_err(|error| error.to_string())?;
    let bytes = file.metadata().ok().map(|metadata| metadata.len());
    let stream = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    if let Some(extension) = Path::new(path).extension().and_then(|value| value.to_str()) {
        hint.with_extension(extension);
    }
    let mut probed = symphonia::default::get_probe()
        .format(
            &hint,
            stream,
            &FormatOptions::default(),
            &MetadataOptions {
                limit_visual_bytes: Limit::Maximum(MAX_ARTWORK_BYTES),
                ..MetadataOptions::default()
            },
        )
        .map_err(|error| error.to_string())?;

    let mut tags = TaggedMetadata::default();
    if let Some(metadata) = probed.metadata.get() {
        read_tags(metadata.current(), &mut tags, collect_artwork);
    }
    if let Some(metadata) = probed.format.metadata().current() {
        read_tags(Some(metadata), &mut tags, collect_artwork);
    }

    let track = probed
        .format
        .tracks()
        .iter()
        .find(|track| track.codec_params.codec != CODEC_TYPE_NULL)
        .ok_or_else(|| "No supported audio track was found.".to_string())?;
    let duration_ms = track
        .codec_params
        .time_base
        .zip(track.codec_params.n_frames)
        .map(|(time_base, frames)| Duration::from(time_base.calc_time(frames)))
        .map(|duration| duration.as_millis().min(u128::from(u64::MAX)) as u64)
        .unwrap_or(0);

    let params = &track.codec_params;
    let sample_rate = params.sample_rate.filter(|value| *value > 0);
    let channels = params
        .channels
        .map(|channels| channels.count() as u32)
        .filter(|value| *value > 0);
    // Symphonia supplies the original stream format. For coded PCM the bit
    // depth gives its exact bitrate; compressed files report the average of
    // their actual encoded bytes (including container/tag overhead), never
    // the normalized float PCM produced by the mixer.
    let bitrate = params
        .bits_per_coded_sample
        .zip(sample_rate)
        .zip(channels)
        .and_then(|((bits, rate), channels)| {
            u64::from(bits)
                .checked_mul(u64::from(rate))?
                .checked_mul(u64::from(channels))
        })
        .map(|bits| bits / 1000)
        .or_else(|| {
            bytes
                .filter(|_| duration_ms > 0)
                .map(|bytes| bytes.saturating_mul(8) / duration_ms)
        });
    let bitrate_kbps = bitrate
        .and_then(|value| u32::try_from(value).ok())
        .filter(|value| *value > 0);
    Ok(ProbedMetadata {
        tags,
        duration_ms,
        format: InputFormat {
            sample_rate,
            channels,
            bitrate_kbps,
        },
    })
}

fn read_tags(
    revision: Option<&MetadataRevision>,
    tags: &mut TaggedMetadata,
    collect_artwork: bool,
) {
    let Some(revision) = revision else { return };
    for tag in revision.tags() {
        let value = tag.value.to_string().trim().to_string();
        match tag.std_key {
            Some(StandardTagKey::TrackTitle) if tags.title.is_empty() => tags.title = value,
            Some(StandardTagKey::Artist) if tags.artist.is_empty() => tags.artist = value,
            Some(StandardTagKey::Album) if tags.album.is_empty() => tags.album = value,
            Some(StandardTagKey::Genre) if tags.genre.is_empty() => tags.genre = value,
            Some(
                key @ (StandardTagKey::ReleaseDate
                | StandardTagKey::Date
                | StandardTagKey::OriginalDate),
            ) => {
                let priority = match key {
                    StandardTagKey::ReleaseDate => 3,
                    StandardTagKey::Date => 2,
                    _ => 1,
                };
                if priority > tags.year_priority {
                    if let Some(year) = parse_year(&value) {
                        tags.year = Some(year);
                        tags.year_priority = priority;
                    }
                }
            }
            _ => {}
        }
    }
    if collect_artwork {
        for visual in revision.visuals() {
            let front_cover = visual.usage == Some(StandardVisualKey::FrontCover);
            if tags
                .artwork
                .as_ref()
                .is_some_and(|old| old.front_cover || !front_cover)
            {
                continue;
            }
            if let Some(extension) = artwork_extension(&visual.data) {
                tags.artwork = Some(Artwork {
                    extension,
                    front_cover,
                    data: visual.data.to_vec(),
                });
            }
        }
    }
}

fn parse_year(value: &str) -> Option<u32> {
    let bytes = value.as_bytes();
    if bytes.len() < 4
        || !bytes[..4].iter().all(u8::is_ascii_digit)
        || bytes
            .get(4)
            .is_some_and(|byte| !matches!(byte, b'-' | b'/' | b'.' | b' ' | b'T'))
    {
        return None;
    }
    value[..4].parse::<u32>().ok().filter(|year| *year > 0)
}

fn artwork_extension(data: &[u8]) -> Option<&'static str> {
    if data.len() > MAX_ARTWORK_BYTES {
        None
    } else if data.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("png")
    } else if data.starts_with(b"\xff\xd8\xff") {
        Some("jpg")
    } else if data.len() >= 12 && &data[..4] == b"RIFF" && &data[8..12] == b"WEBP" {
        Some("webp")
    } else {
        None
    }
}

fn cache_artwork(directory: &Path, artwork: &Artwork) -> std::io::Result<PathBuf> {
    // Explicit FNV-1a constants make cache identities stable across processes and
    // Rust versions. Image bytes, never tag-provided names, determine the basename.
    let hash = artwork
        .data
        .iter()
        .fold(0x6c62272e07bb014262b821756295c58du128, |hash, byte| {
            (hash ^ u128::from(*byte)).wrapping_mul(0x0000000001000000000000000000013bu128)
        });
    fs::create_dir_all(directory)?;
    let path = directory.join(format!("embedded-{hash:032x}.{}", artwork.extension));
    if path.is_file() {
        if fs::read(&path)? == artwork.data {
            return Ok(path);
        }
        return Err(std::io::Error::other("Artwork cache identity collision."));
    }
    static NEXT_TEMPORARY: AtomicU64 = AtomicU64::new(0);
    let temporary = directory.join(format!(
        ".embedded-{hash:032x}-{}-{}.tmp",
        std::process::id(),
        NEXT_TEMPORARY.fetch_add(1, Ordering::Relaxed)
    ));
    let result = (|| {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temporary)?;
        file.write_all(&artwork.data)?;
        file.sync_all()?;
        drop(file);
        // Another importer may have populated the same content while we wrote.
        match fs::rename(&temporary, &path) {
            Ok(()) => Ok(path.clone()),
            Err(_) if fs::read(&path).ok().as_deref() == Some(artwork.data.as_slice()) => {
                Ok(path.clone())
            }
            Err(error) => Err(error),
        }
    })();
    let _ = fs::remove_file(temporary);
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture(extension: &str) -> String {
        format!(
            "{}/tests/fixtures/tone.{extension}",
            env!("CARGO_MANIFEST_DIR")
        )
    }

    #[test]
    fn probes_duration_without_touching_the_player() {
        for extension in ["mp3", "flac", "wav", "ogg"] {
            let item = probe_tracks(vec![fixture(extension)]).remove(0);
            assert_eq!(item.error, None, "{extension}");
            assert!(item.duration_ms > 0, "{extension}");
            assert!(item.duration_ms < 2_000, "{extension}");
        }
    }

    #[test]
    fn isolates_missing_and_valid_file_results() {
        let items = probe_tracks(vec!["missing.wav".into(), fixture("wav")]);
        assert!(items[0].error.is_some());
        assert_eq!(items[0].sample_rate, None);
        assert_eq!(items[0].channels, None);
        assert_eq!(items[0].bitrate_kbps, None);
        assert_eq!(items[0].duration_ms, 0);
        assert_eq!(items[1].error, None);
        assert!(items[1].duration_ms > 0);
    }

    #[test]
    fn input_format_is_the_file_format_before_mixer_normalization() {
        let format = input_format(&fixture("wav"));
        assert_eq!(format.sample_rate, Some(44_100));
        assert_eq!(format.channels, Some(2));
        assert_eq!(format.bitrate_kbps, Some(1_411));
        for extension in ["mp3", "flac", "ogg"] {
            let path = fixture(extension);
            let track = probe_track(path.clone());
            assert_eq!(track.error, None);
            assert_eq!(track.sample_rate, Some(44_100));
            assert_eq!(track.channels, Some(2));
            assert!(track.bitrate_kbps.is_some_and(|bitrate| bitrate > 0));
            assert_eq!(input_format(&path).bitrate_kbps, track.bitrate_kbps);
        }
    }

    #[test]
    fn maps_standard_title_artist_and_album_tags() {
        use symphonia::core::meta::{MetadataBuilder, Tag, Value};

        let mut builder = MetadataBuilder::new();
        builder
            .add_tag(Tag::new(
                Some(StandardTagKey::TrackTitle),
                "TITLE",
                Value::String(" Song ".into()),
            ))
            .add_tag(Tag::new(
                Some(StandardTagKey::Artist),
                "ARTIST",
                Value::String("Artist".into()),
            ))
            .add_tag(Tag::new(
                Some(StandardTagKey::Album),
                "ALBUM",
                Value::String("Album".into()),
            ));
        let revision = builder.metadata();
        let mut tags = TaggedMetadata::default();
        read_tags(Some(&revision), &mut tags, false);
        assert_eq!(
            (
                tags.title.as_str(),
                tags.artist.as_str(),
                tags.album.as_str()
            ),
            ("Song", "Artist", "Album")
        );
    }

    struct TestDirectory(PathBuf);

    impl TestDirectory {
        fn new() -> Self {
            static NEXT_TEST: AtomicU64 = AtomicU64::new(0);
            let directory = std::env::temp_dir().join(format!(
                "crossamp-library-metadata-{}-{}-{}",
                std::process::id(),
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap()
                    .as_nanos(),
                NEXT_TEST.fetch_add(1, Ordering::Relaxed)
            ));
            fs::create_dir_all(&directory).unwrap();
            Self(directory)
        }

        fn cache(&self) -> String {
            self.0.join("artwork").to_string_lossy().into_owned()
        }
    }

    impl Drop for TestDirectory {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn cover_png() -> Vec<u8> {
        use base64::Engine;
        base64::engine::general_purpose::STANDARD
            .decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
            .unwrap()
    }

    /// Create an ID3v2.3 fixture from the checked-in synthetic tone, never user media.
    fn tagged_mp3(directory: &TestDirectory, name: &str) -> String {
        let mut frames = Vec::new();
        let mut add_frame = |id: &[u8; 4], payload: Vec<u8>| {
            frames.extend_from_slice(id);
            frames.extend_from_slice(&(payload.len() as u32).to_be_bytes());
            frames.extend_from_slice(&[0, 0]);
            frames.extend(payload);
        };
        for (id, value) in [
            (b"TIT2", "Synthetic title"),
            (b"TPE1", "Synthetic artist"),
            (b"TALB", "Synthetic album"),
            (b"TCON", "Electronic"),
            (b"TYER", "2026"),
        ] {
            let mut payload = vec![0]; // ISO-8859-1 text, valid for this ASCII fixture.
            payload.extend(value.as_bytes());
            add_frame(id, payload);
        }
        let mut picture = b"\x00image/png\x00\x03\x00".to_vec();
        picture.extend(cover_png());
        add_frame(b"APIC", picture);
        let size = frames.len() as u32;
        let mut data = b"ID3\x03\x00\x00".to_vec();
        data.extend_from_slice(&[
            ((size >> 21) & 0x7f) as u8,
            ((size >> 14) & 0x7f) as u8,
            ((size >> 7) & 0x7f) as u8,
            (size & 0x7f) as u8,
        ]);
        data.extend(frames);
        data.extend(fs::read(fixture("mp3")).unwrap());
        let path = directory.0.join(name);
        fs::write(&path, data).unwrap();
        path.to_string_lossy().into_owned()
    }

    #[test]
    fn library_probe_reads_real_id3_tags_and_caches_embedded_cover() {
        let directory = TestDirectory::new();
        let path = tagged_mp3(&directory, "synthetic.mp3");
        let first = probe_library_tracks(vec![path.clone()], directory.cache()).remove(0);
        assert_eq!(first.error, None);
        assert_eq!(first.title, "Synthetic title");
        assert_eq!(first.artist, "Synthetic artist");
        assert_eq!(first.album, "Synthetic album");
        assert_eq!(first.genre, "Electronic");
        assert_eq!(first.year, Some(2026));
        assert!(first.duration_ms > 0);
        let decoded = probe(&path, true)
            .unwrap()
            .tags
            .artwork
            .expect("embedded APIC picture");
        cache_artwork(Path::new(&directory.cache()), &decoded).expect("atomic artwork cache write");
        let artwork = Path::new(first.artwork_path.as_deref().unwrap());
        assert_eq!(artwork.parent(), Some(Path::new(&directory.cache())));
        assert_eq!(artwork.extension().unwrap(), "png");
        assert_eq!(fs::read(artwork).unwrap(), cover_png());
        let second = probe_library_tracks(vec![path], directory.cache()).remove(0);
        assert_eq!(first, second);
        assert_eq!(fs::read_dir(directory.cache()).unwrap().count(), 1);
        // Queue metadata remains unchanged and never needs an artwork cache.
        assert_eq!(probe_tracks(vec![first.path]).remove(0).title, first.title);
    }

    #[test]
    fn library_probe_isolates_missing_unsupported_and_valid_files() {
        let directory = TestDirectory::new();
        let unsupported = directory.0.join("unsupported.txt");
        fs::write(&unsupported, b"This is not audio.").unwrap();
        let items = probe_library_tracks(
            vec![
                directory
                    .0
                    .join("missing.wav")
                    .to_string_lossy()
                    .into_owned(),
                unsupported.to_string_lossy().into_owned(),
                fixture("wav"),
            ],
            directory.cache(),
        );
        assert!(items[0].error.is_some());
        assert!(items[1].error.is_some());
        assert_eq!(items[2].error, None);
        assert!(items[2].duration_ms > 0);
        assert!(items.iter().all(|item| item.artwork_path.is_none()));
    }

    #[test]
    fn library_probe_keeps_tags_when_artwork_cache_is_unavailable() {
        let directory = TestDirectory::new();
        fs::write(directory.cache(), b"A file blocks this cache directory.").unwrap();
        let path = tagged_mp3(&directory, "synthetic.mp3");
        let item = probe_library_tracks(vec![path], directory.cache()).remove(0);
        assert_eq!(item.title, "Synthetic title");
        assert_eq!(item.error, None);
        assert_eq!(item.artwork_path, None);
    }

    #[test]
    fn library_year_uses_release_then_recording_then_original_date() {
        use symphonia::core::meta::{MetadataBuilder, Tag, Value};
        let mut builder = MetadataBuilder::new();
        for (key, value) in [
            (StandardTagKey::OriginalDate, "1999"),
            (StandardTagKey::EncodingDate, "2030"),
            (StandardTagKey::Date, "2025-04-03"),
            (StandardTagKey::ReleaseDate, "2026-10-28"),
        ] {
            builder.add_tag(Tag::new(Some(key), "DATE", Value::String(value.into())));
        }
        let mut tags = TaggedMetadata::default();
        read_tags(Some(&builder.metadata()), &mut tags, false);
        assert_eq!(tags.year, Some(2026));
        for invalid in ["", "0000", "20", "20261", "2026garbage", "é026"] {
            assert_eq!(parse_year(invalid), None, "{invalid}");
        }
        assert_eq!(parse_year("2024"), Some(2024));
    }

    #[test]
    fn artwork_selection_prefers_front_cover_and_rejects_unsafe_formats_and_sizes() {
        use symphonia::core::meta::{MetadataBuilder, Visual};
        let visual = |data: Vec<u8>, usage| Visual {
            media_type: "image/png".into(),
            dimensions: None,
            bits_per_pixel: None,
            color_mode: None,
            usage,
            tags: Vec::new(),
            data: data.into_boxed_slice(),
        };
        let mut builder = MetadataBuilder::new();
        builder.add_visual(visual(cover_png(), Some(StandardVisualKey::BackCover)));
        let mut front = cover_png();
        front.push(0); // Separate deterministic content identity for selection assertions.
        builder.add_visual(visual(front.clone(), Some(StandardVisualKey::FrontCover)));
        let revision = builder.metadata();
        let mut tags = TaggedMetadata::default();
        read_tags(Some(&revision), &mut tags, true);
        assert_eq!(tags.artwork.unwrap().data, front);
        assert_eq!(
            artwork_extension(b"<svg xmlns='http://www.w3.org/2000/svg'/>"),
            None
        );
        assert_eq!(artwork_extension(b"GIF89a"), None);
        assert_eq!(artwork_extension(b"RIFF1234WEBP"), Some("webp"));
        assert_eq!(artwork_extension(b"\xff\xd8\xff\xe0"), Some("jpg"));
        let mut oversized = vec![0; MAX_ARTWORK_BYTES + 1];
        oversized[..8].copy_from_slice(b"\x89PNG\r\n\x1a\n");
        assert_eq!(artwork_extension(&oversized), None);
        let mut queue_tags = TaggedMetadata::default();
        read_tags(Some(&revision), &mut queue_tags, false);
        assert!(queue_tags.artwork.is_none());
    }

    #[test]
    #[ignore = "run explicitly as the 1000-track import performance gate"]
    fn probes_1000_tracks_under_five_seconds() {
        let directory = std::env::temp_dir().join(format!(
            "crossamp-metadata-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&directory).unwrap();
        let paths = (0..1_000)
            .map(|index| {
                let path = directory.join(format!("track-{index:04}.wav"));
                std::fs::copy(fixture("wav"), &path).unwrap();
                path.to_string_lossy().into_owned()
            })
            .collect();
        let started = std::time::Instant::now();
        let items = probe_tracks(paths);
        let elapsed = started.elapsed();
        std::fs::remove_dir_all(directory).unwrap();
        assert!(items.iter().all(|item| item.error.is_none()));
        assert!(elapsed < Duration::from_secs(5), "elapsed: {elapsed:?}");
    }
}
