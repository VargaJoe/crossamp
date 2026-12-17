// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Device discovery/opening is called only by the existing audio owner thread.
//! Explicit endpoints never fall back to a different device. Rodio's fallback
//! here only tries other supported stream formats on the same endpoint.
use crate::api::player::AudioOutputDevice;
#[cfg(windows)]
use anyhow::anyhow;
use anyhow::{bail, Context, Result};
use rodio::{DeviceSinkBuilder, MixerDeviceSink};
use std::sync::{Arc, Mutex};

type Errors = Arc<Mutex<Option<String>>>;

#[cfg(windows)]
use rodio::cpal::traits::{DeviceTrait, HostTrait};

#[cfg(windows)]
fn validate_id(id: &str) -> Result<()> {
    let parsed: rodio::cpal::DeviceId = id.parse().context("Invalid audio output device ID")?;
    if parsed.0 != rodio::cpal::HostId::Wasapi
        || parsed.1.is_empty()
        || id.chars().any(char::is_control)
        || id.len() > 4096
    {
        bail!("Invalid Windows audio output device ID");
    }
    Ok(())
}

#[cfg(windows)]
pub(super) fn list() -> Result<Vec<AudioOutputDevice>> {
    let host = rodio::cpal::default_host();
    let default_id = host
        .default_output_device()
        .map(|device| {
            device
                .id()
                .context("Cannot identify the default audio output")
        })
        .transpose()?
        .map(|id| id.to_string());
    host.output_devices()
        .context("Cannot enumerate Windows audio outputs")?
        .map(|device| {
            let id = device
                .id()
                .context("Cannot identify an audio output")?
                .to_string();
            let name = device
                .description()
                .context("Cannot read an audio output's name")?
                .name()
                .to_owned();
            Ok(AudioOutputDevice {
                is_default: default_id.as_deref() == Some(&id),
                id,
                name,
            })
        })
        .collect()
}

#[cfg(not(windows))]
pub(super) fn list() -> Result<Vec<AudioOutputDevice>> {
    bail!("Audio output selection is currently supported only on Windows")
}

/// Validate platform and identity before the caller pauses existing playback.
#[cfg(windows)]
pub(super) fn open_selected(id: Option<&str>, errors: Errors) -> Result<MixerDeviceSink> {
    let host = rodio::cpal::default_host();
    let device = match id {
        Some(id) => {
            validate_id(id)?;
            // Only enumerate output endpoints: a syntactically valid input ID
            // must never resolve as an output, nor may a stale name match.
            let mut selected = None;
            for device in host
                .output_devices()
                .context("Cannot enumerate Windows audio outputs")?
            {
                if device
                    .id()
                    .context("Cannot identify an audio output")?
                    .to_string()
                    == id
                {
                    selected = Some(device);
                    break;
                }
            }
            selected.ok_or_else(|| {
                anyhow!(
                "The selected audio output is unavailable; reconnect it or choose System default"
            )
            })?
        }
        None => host
            .default_output_device()
            .ok_or_else(|| anyhow!("No default audio output device is available"))?,
    };
    open_builder(
        DeviceSinkBuilder::from_device(device)
            .context("Cannot configure the selected audio output")?,
        errors,
    )
}

#[cfg(not(windows))]
pub(super) fn open_selected(_id: Option<&str>, _errors: Errors) -> Result<MixerDeviceSink> {
    bail!("Audio output selection is currently supported only on Windows")
}

pub(super) fn open_playback(id: Option<&str>, errors: Errors) -> Result<MixerDeviceSink> {
    #[cfg(windows)]
    {
        open_selected(id, errors)
    }
    #[cfg(not(windows))]
    {
        if id.is_some() {
            bail!("Audio output selection is currently supported only on Windows");
        }
        open_builder(
            DeviceSinkBuilder::from_default_device()
                .context("No default audio output device is available")?,
            errors,
        )
    }
}

fn open_builder(builder: DeviceSinkBuilder, errors: Errors) -> Result<MixerDeviceSink> {
    builder
        .with_error_callback(move |error| {
            if let Ok(mut slot) = errors.lock() {
                *slot = Some(format!("Audio output failed: {error}"));
            }
        })
        .open_sink_or_fallback()
        .context("Cannot open the selected audio output")
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn stable_endpoint_id_round_trips_without_name_or_ordinal_lookup() {
        let id = rodio::cpal::DeviceId(
            rodio::cpal::HostId::Wasapi,
            "{0.0.0.00000000}.{fixture-endpoint-42}".into(),
        );
        validate_id(&id.to_string()).unwrap();
        assert_eq!(id.to_string().parse::<rodio::cpal::DeviceId>().unwrap(), id);
        for invalid in ["", "Speakers", "0", "WASAPI:", "WASAPI:fixture\n"] {
            assert!(validate_id(invalid).is_err(), "{invalid:?}");
        }
    }
}
