// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Media3/MediaCodec decodes on Android workers. JNI transfers bounded PCM
//! blocks into the existing Rust decode worker; CPAL remains the sole output.
use super::RemoteState;
use anyhow::Result;
use jni::objects::{GlobalRef, JFloatArray, JString};
use rodio::{source::SeekError, Source};
use std::{
    collections::VecDeque,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::{Duration, Instant},
};

pub(crate) struct RemoteDecoder {
    url: String,
    pub state: Arc<RemoteState>,
    decoder: GlobalRef,
    samples: VecDeque<f32>,
    cancel: Option<Arc<AtomicBool>>,
    last_pcm: Instant,
    position_ms: u64,
    decoded_samples: u64,
    ended: bool,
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
        *state.format.lock().unwrap() = Default::default();
        *state.title.lock().unwrap() = None;
        state.duration_ms.store(0, Ordering::Release);
        let position_ms = position.as_millis().min(u64::MAX as u128) as u64;
        let decoder = crate::android::start_remote(&url, position_ms, state.live)?;
        Ok(Self {
            url,
            state,
            decoder,
            samples: VecDeque::new(),
            cancel: None,
            last_pcm: Instant::now(),
            position_ms,
            decoded_samples: 0,
            ended: false,
        })
    }
    pub fn cancel_on(&mut self, cancel: Arc<AtomicBool>) {
        self.cancel = Some(cancel);
    }
    fn close(&self) {
        let _ = crate::android::with_env(|env| {
            env.call_method(self.decoder.as_obj(), "close", "()V", &[])?;
            Ok(())
        });
    }
    fn poll(&mut self) -> Result<i32> {
        crate::android::with_env(|env| {
            // Local references never accumulate on the long-lived worker.
            env.with_local_frame(16, |env| -> Result<i32> {
                let object = self.decoder.as_obj();
                let array = env.call_method(object, "pollPcm", "()[F", &[])?.l()?;
                if !array.is_null() {
                    let array = JFloatArray::from(array);
                    let len = env.get_array_length(&array)? as usize;
                    anyhow::ensure!(len <= 4096 && len % 2 == 0, "Invalid Android PCM block");
                    let mut pcm = vec![0.; len];
                    env.get_float_array_region(&array, 0, &mut pcm)?;
                    self.decoded_samples += len as u64;
                    self.samples
                        .extend(pcm.into_iter().map(|s| if s.is_finite() { s } else { 0. }));
                }
                let duration = env
                    .call_method(object, "durationMs", "()J", &[])?
                    .j()?
                    .max(0) as u64;
                self.state.duration_ms.store(
                    if self.state.live { 0 } else { duration },
                    Ordering::Release,
                );
                let rate = env.call_method(object, "sampleRate", "()I", &[])?.i()?;
                let channels = env.call_method(object, "channels", "()I", &[])?.i()?;
                let bitrate = env.call_method(object, "bitrateKbps", "()I", &[])?.i()?;
                *self.state.format.lock().unwrap() = crate::metadata::InputFormat {
                    sample_rate: (rate > 0).then_some(rate as u32),
                    channels: (channels > 0).then_some(channels as u32),
                    bitrate_kbps: (bitrate > 0).then_some(bitrate as u32),
                };
                let title = env
                    .call_method(object, "title", "()Ljava/lang/String;", &[])?
                    .l()?;
                let title = if !title.is_null() {
                    let text: String = env.get_string(&JString::from(title))?.into();
                    let text = text
                        .chars()
                        .filter(|c| !c.is_control())
                        .take(512)
                        .collect::<String>();
                    (!text.trim().is_empty()).then_some(text)
                } else {
                    None
                };
                // An empty ICY update clears the previous song as well.
                *self.state.title.lock().unwrap() = title;
                Ok(env.call_method(object, "status", "()I", &[])?.i()?)
            })
        })
    }
    fn fail(&mut self, message: &str) -> Option<f32> {
        *self.state.error.lock().unwrap() = Some(message.into());
        self.ended = true;
        self.close();
        None
    }
}
impl Drop for RemoteDecoder {
    fn drop(&mut self) {
        self.close();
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
                self.close();
                return None;
            }
            if let Some(sample) = self.samples.pop_front() {
                return Some(sample);
            }
            let status = match self.poll() {
                Ok(status) => status,
                Err(_) => return self.fail("The Android stream could not be decoded. Check the URL/connection, retry Play or choose Next."),
            };
            if !self.samples.is_empty() {
                self.last_pcm = Instant::now();
                continue;
            }
            if status != 0 {
                let duration = self.state.duration_ms.load(Ordering::Acquire);
                if status != 1
                    || self.state.live
                    || self.decoded_samples == 0
                    || (duration > 0
                        && self.position_ms + self.decoded_samples / 96 + 500 < duration)
                {
                    return self.fail("The stream ended unexpectedly or the connection failed. Retry Play or choose Next.");
                }
                self.ended = true;
                self.close();
                return None;
            }
            if self.last_pcm.elapsed() >= Duration::from_secs(12) {
                return self.fail(
                    "Remote audio timed out. Check the connection, retry Play or choose Next.",
                );
            }
            std::thread::sleep(Duration::from_millis(10));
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
        // The owner validates the audible source's duration. A replacement
        // decoder has no telemetry yet; Android validates the new timeline.
        if self.state.live {
            return Err(SeekError::NotSupported {
                underlying_source: "live stream",
            });
        }
        self.close();
        let mut replacement =
            Self::start(self.url.clone(), self.state.clone(), position).map_err(|_| {
                SeekError::NotSupported {
                    underlying_source: "Android remote decoder",
                }
            })?;
        replacement.cancel = self.cancel.clone();
        *self = replacement;
        Ok(())
    }
}
