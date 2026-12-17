// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Platform decoders share source telemetry and feed the one Rust PCM owner.
use std::sync::{
    atomic::{AtomicU64, Ordering},
    Mutex,
};

pub(crate) const LIVE_NOTICE: &str = "Live/unknown-length stream boundary: using Original (Eredeti); Radio/DJ analysis and seek are unavailable.";

#[derive(Default)]
pub(crate) struct RemoteState {
    pub duration_ms: AtomicU64,
    pub live: bool,
    pub error: Mutex<Option<String>>,
    pub(super) format: Mutex<crate::metadata::InputFormat>,
    #[cfg(not(target_os = "android"))]
    pub(super) generation: AtomicU64,
    pub(super) title: Mutex<Option<String>>,
}
impl RemoteState {
    pub fn is_live(&self) -> bool {
        self.live || self.duration_ms.load(Ordering::Acquire) == 0
    }
    pub fn error(&self) -> Option<String> {
        self.error.lock().ok().and_then(|e| e.clone())
    }
    pub fn input_format(&self) -> crate::metadata::InputFormat {
        self.format.lock().map(|format| *format).unwrap_or_default()
    }
    pub fn stream_title(&self) -> Option<String> {
        self.title.lock().ok().and_then(|title| title.clone())
    }
}

#[cfg(not(target_os = "android"))]
#[path = "remote_ffmpeg.rs"]
mod platform;
#[cfg(target_os = "android")]
#[path = "remote_android.rs"]
mod platform;
pub(crate) use platform::RemoteDecoder;
