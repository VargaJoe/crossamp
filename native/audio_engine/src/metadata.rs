use std::fs::File;
use std::path::Path;
use std::time::Duration;

use symphonia::core::codecs::CODEC_TYPE_NULL;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::{MetadataOptions, MetadataRevision, StandardTagKey};
use symphonia::core::probe::Hint;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrackMetadata {
    pub path: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_ms: u64,
    pub error: Option<String>,
}

pub fn probe_tracks(paths: Vec<String>) -> Vec<TrackMetadata> {
    paths.into_iter().map(probe_track).collect()
}

fn probe_track(path: String) -> TrackMetadata {
    match probe(&path) {
        Ok((title, artist, album, duration_ms)) => TrackMetadata {
            path,
            title,
            artist,
            album,
            duration_ms,
            error: None,
        },
        Err(error) => TrackMetadata {
            path,
            title: String::new(),
            artist: String::new(),
            album: String::new(),
            duration_ms: 0,
            error: Some(error),
        },
    }
}

fn probe(path: &str) -> Result<(String, String, String, u64), String> {
    let file = File::open(path).map_err(|error| error.to_string())?;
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

    Ok((title, artist, album, duration_ms))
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
        assert_eq!(items[0].duration_ms, 0);
        assert_eq!(items[1].error, None);
        assert!(items[1].duration_ms > 0);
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
        read_tags(
            Some(&revision),
            &mut title,
            &mut artist,
            &mut album,
        );
        assert_eq!((title.as_str(), artist.as_str(), album.as_str()),
            ("Song", "Artist", "Album"));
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
