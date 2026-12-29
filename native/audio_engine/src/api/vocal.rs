// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

use crate::{takes, vocal};
use anyhow::{bail, Result};
use std::path::Path;

#[derive(Debug, Clone, Copy)]
pub struct VocalSettings {
    pub music: f32,
    pub gain: f32,
    pub monitor: bool,
    pub muted: bool,
    pub echo: f32,
    pub reverb: f32,
}

#[derive(Debug)]
pub struct VocalStatus {
    pub active: bool,
    pub recording: bool,
    pub level: f32,
    pub frames: u64,
    pub dropouts: u64,
    pub error: Option<String>,
    pub notice: Option<String>,
}

#[derive(Debug)]
pub struct VocalInput {
    pub id: String,
    pub name: String,
}

#[derive(Debug)]
pub struct VocalTake {
    pub id: String,
    pub frames: u64,
    pub dry: bool,
    pub mix: bool,
    pub partial: bool,
    pub incomplete: bool,
    pub dropouts: u64,
    pub compensation_ms: u32,
}

pub fn vocal_devices() -> Result<Vec<VocalInput>> {
    vocal::devices()
}

/// All state changes, including disabling the mic, run on the audio owner.
pub fn vocal_control(
    action: String,
    input_id: String,
    token: u32,
    settings: VocalSettings,
    root: String,
    dry: bool,
    mix: bool,
    compensation_ms: u32,
) -> Result<VocalStatus> {
    vocal::request(match action.as_str() {
        "enable" => vocal::Action::Enable(input_id, token),
        "disable" => vocal::Action::Disable,
        "settings" => vocal::Action::Settings(settings),
        "record" => vocal::Action::Record {
            root,
            dry,
            mix,
            compensation_ms,
        },
        "finish" => vocal::Action::Finish,
        "status" => vocal::Action::Status,
        _ => bail!("Unknown microphone command"),
    })
}

pub fn vocal_takes(root: String, action: String, id: String) -> Result<Vec<VocalTake>> {
    let root = Path::new(&root);
    match action.as_str() {
        "recover" => takes::recover(root, &id)?,
        "discard" => takes::discard(root, &id)?,
        "list" => (),
        _ => bail!("Unknown recording command"),
    }
    Ok(takes::list(root)?
        .into_iter()
        .map(|t| VocalTake {
            id: t.id,
            frames: t.frames,
            dry: t.dry,
            mix: t.mix,
            partial: t.partial,
            incomplete: t.incomplete,
            dropouts: t.dropouts,
            compensation_ms: t.compensation_ms,
        })
        .collect())
}
