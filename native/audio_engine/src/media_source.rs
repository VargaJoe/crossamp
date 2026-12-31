// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! Typed source identity at the bridge boundary. Remote wire keys are private
//! queue identities, never passed as protocols to the network decoder.
use anyhow::{bail, Result};
use rodio::Source;
use std::{
    fs::File,
    io::BufReader,
    sync::{atomic::AtomicBool, Arc},
    time::Duration,
};

pub(crate) enum AudioDecoder {
    Karaoke(crate::karaoke::Wave, Option<crate::karaoke::Guide>),
    Local(
        rodio::Decoder<BufReader<File>>,
        crate::metadata::InputFormat,
    ),
    Remote(crate::remote::RemoteDecoder),
}
impl AudioDecoder {
    pub fn take_guide(&mut self) -> Option<crate::karaoke::Guide> {
        match self {
            Self::Karaoke(_, guide) => guide.take(),
            _ => None,
        }
    }

    pub fn remote_state(&self) -> Option<Arc<crate::remote::RemoteState>> {
        match self {
            Self::Remote(d) => Some(d.state.clone()),
            Self::Local(..) | Self::Karaoke(..) => None,
        }
    }
    pub fn input_format(&self) -> crate::metadata::InputFormat {
        match self {
            Self::Local(_, format) => *format,
            Self::Karaoke(..) => crate::metadata::InputFormat {
                channels: Some(2),
                sample_rate: Some(48_000),
                bitrate_kbps: Some(1536),
            },
            Self::Remote(d) => d.state.input_format(),
        }
    }
    pub fn cancel_on(&mut self, cancel: Arc<AtomicBool>) {
        if let Self::Remote(d) = self {
            d.cancel_on(cancel);
        }
    }
}
impl Iterator for AudioDecoder {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        match self {
            Self::Local(d, _) => d.next(),
            Self::Karaoke(d, _) => d.next(),
            Self::Remote(d) => d.next(),
        }
    }
}
impl Source for AudioDecoder {
    fn current_span_len(&self) -> Option<usize> {
        match self {
            Self::Local(d, _) => d.current_span_len(),
            Self::Karaoke(..) => None,
            Self::Remote(d) => d.current_span_len(),
        }
    }
    fn channels(&self) -> rodio::ChannelCount {
        match self {
            Self::Local(d, _) => d.channels(),
            Self::Karaoke(..) => 2.try_into().unwrap(),
            Self::Remote(d) => d.channels(),
        }
    }
    fn sample_rate(&self) -> rodio::SampleRate {
        match self {
            Self::Local(d, _) => d.sample_rate(),
            Self::Karaoke(..) => 48_000.try_into().unwrap(),
            Self::Remote(d) => d.sample_rate(),
        }
    }
    fn total_duration(&self) -> Option<Duration> {
        match self {
            Self::Local(d, _) => d.total_duration(),
            Self::Karaoke(d, _) => Some(d.duration()),
            Self::Remote(d) => d.total_duration(),
        }
    }
    fn try_seek(
        &mut self,
        position: Duration,
    ) -> std::result::Result<(), rodio::source::SeekError> {
        match self {
            Self::Local(d, _) => d.try_seek(position),
            Self::Karaoke(d, guide) => {
                d.seek(position)?;
                if let Some(guide) = guide {
                    guide.wave.seek(position)?;
                }
                Ok(())
            }
            Self::Remote(d) => d.try_seek(position),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) enum MediaSource {
    LocalFile(String),
    HttpMedia(String),
    LiveStream(String),
}
impl MediaSource {
    pub fn parse(key: &str) -> Result<Self> {
        // Queue occurrence identity stays in Track.path. Only the underlying
        // source locator reaches the filesystem or network decoder.
        let key = if let Some(entry) = key.strip_prefix("crossamp-entry:") {
            let (id, source) = entry
                .split_once(':')
                .ok_or_else(|| anyhow::anyhow!("Invalid queue entry identity"))?;
            if id.is_empty()
                || id.len() > 64
                || !id.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-')
                || source.starts_with("crossamp-entry:")
            {
                bail!("Invalid queue entry identity");
            }
            source
        } else {
            key
        };
        let (live, url) = if let Some(url) = key.strip_prefix("crossamp-live:") {
            (true, url)
        } else if let Some(url) = key.strip_prefix("crossamp-http:") {
            (false, url)
        } else {
            if !std::path::Path::new(key).is_absolute() {
                bail!("Choose an absolute local path or an HTTP/HTTPS media URL");
            }
            return Ok(Self::LocalFile(key.into()));
        };
        let parsed = url::Url::parse(url).map_err(|_| anyhow::anyhow!("Invalid media URL"))?;
        if !matches!(parsed.scheme(), "http" | "https")
            || parsed.host_str().is_none()
            || parsed.port() == Some(0)
            || !parsed.username().is_empty()
            || parsed.password().is_some()
            || parsed.fragment().is_some()
            || url.len() > 4096
            || url.contains('\\')
            || url.as_bytes().windows(3).any(|s| {
                s[0] == b'%'
                    && (s[1] == b'0'
                        || s[1] == b'1'
                        || s[1] == b'7' && s[2].eq_ignore_ascii_case(&b'f'))
            })
            || url.chars().any(|c| c.is_control() || c.is_whitespace())
        {
            bail!("Use an HTTP/HTTPS URL without credentials, fragments or spaces");
        }
        Ok(if live {
            Self::LiveStream(url.into())
        } else {
            Self::HttpMedia(url.into())
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn typed_sources_validate_network_boundary() {
        assert!(matches!(
            MediaSource::parse("crossamp-http:https://example.test/audio?token=public").unwrap(),
            MediaSource::HttpMedia(_)
        ));
        assert!(matches!(
            MediaSource::parse("crossamp-live:http://example.test/radio").unwrap(),
            MediaSource::LiveStream(_)
        ));
        for key in [
            "crossamp-live:file:///secret",
            "crossamp-http:https://user:pass@example.test/a",
            "crossamp-live:https://example.test/#x",
            "crossamp-live:http://",
            "crossamp-http:https://example.test/a\n",
        ] {
            assert!(MediaSource::parse(key).is_err(), "{key}");
        }
    }
    #[test]
    fn queue_entry_wrapper_validates_identity_and_underlying_source() {
        assert!(matches!(
            MediaSource::parse("crossamp-entry:row-2:crossamp-live:https://example.test/radio").unwrap(),
            MediaSource::LiveStream(url) if url == "https://example.test/radio"
        ));
        let local = std::env::temp_dir().join("source.wav");
        assert_eq!(
            MediaSource::parse(&format!("crossamp-entry:row-1:{}", local.display())).unwrap(),
            MediaSource::LocalFile(local.to_string_lossy().into_owned())
        );
        for key in [
            "crossamp-entry::crossamp-live:https://example.test/a",
            "crossamp-entry:bad_id:crossamp-live:https://example.test/a",
            "crossamp-entry:row:crossamp-entry:nested:crossamp-live:https://example.test/a",
            "crossamp-entry:row:crossamp-live:file:///secret",
            "crossamp-entry:row:relative.wav",
        ] {
            assert!(MediaSource::parse(key).is_err());
        }
        assert!(MediaSource::parse(&format!(
            "crossamp-entry:{}:{}",
            "a".repeat(65),
            local.display()
        ))
        .is_err());
    }
}
