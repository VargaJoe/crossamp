use std::fs::File;
use std::path::Path;
use std::time::Duration;

use symphonia::core::codecs::CODEC_TYPE_NULL;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::{MetadataOptions, MetadataRevision, StandardTagKey};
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

pub fn probe_tracks(paths: Vec<String>) -> Vec<TrackMetadata> {
    paths.into_iter().map(probe_track).collect()
}

fn probe_track(path: String) -> TrackMetadata {
    match probe(&path) {
        Ok((title, artist, album, duration_ms, format)) => TrackMetadata {
            path,
            title,
            artist,
            album,
            duration_ms,
            sample_rate: format.sample_rate,
            channels: format.channels,
            bitrate_kbps: format.bitrate_kbps,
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
    probe(path)
        .map(|(_, _, _, _, format)| format)
        .unwrap_or_default()
}

fn probe(path: &str) -> Result<(String, String, String, u64, InputFormat), String> {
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
            &MetadataOptions::default(),
        )
        .map_err(|error| error.to_string())?;

    let mut title = String::new();
    let mut artist = String::new();
    let mut album = String::new();
    if let Some(metadata) = probed.metadata.get() {
        read_tags(metadata.current(), &mut title, &mut artist, &mut album);
    }
    if let Some(metadata) = probed.format.metadata().current() {
        read_tags(Some(metadata), &mut title, &mut artist, &mut album);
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
    Ok((
        title,
        artist,
        album,
        duration_ms,
        InputFormat {
            sample_rate,
            channels,
            bitrate_kbps,
        },
    ))
}

fn read_tags(
    revision: Option<&MetadataRevision>,
    title: &mut String,
    artist: &mut String,
    album: &mut String,
) {
    let Some(revision) = revision else { return };
    for tag in revision.tags() {
        let value = tag.value.to_string().trim().to_string();
        match tag.std_key {
            Some(StandardTagKey::TrackTitle) if title.is_empty() => *title = value,
            Some(StandardTagKey::Artist) if artist.is_empty() => *artist = value,
            Some(StandardTagKey::Album) if album.is_empty() => *album = value,
            _ => {}
        }
    }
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
        let (mut title, mut artist, mut album) = Default::default();
        read_tags(Some(&revision), &mut title, &mut artist, &mut album);
        assert_eq!(
            (title.as_str(), artist.as_str(), album.as_str()),
            ("Song", "Artist", "Album")
        );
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
