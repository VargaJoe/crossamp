// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! One producer (selected capture endpoint), one consumer (48 kHz music bus).
//! The producer never waits on the consumer. A stalled transport is allowed
//! to lose input. Resume starts at the latest bounded monitor window.
use crate::api::vocal::VocalInput;
#[cfg(not(target_os = "android"))]
use anyhow::bail;
#[cfg(windows)]
use anyhow::Context;
use anyhow::Result;
use std::sync::{
    atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering::*},
    Arc,
};

const CAPACITY: usize = 32768;

pub(super) struct Input {
    data: Box<[AtomicU32]>,
    written: AtomicU64,
    peak: AtomicU32,
    pub(super) failed: AtomicBool,
    pub(super) enabled: AtomicBool,
    rate: u32,
}

impl Input {
    pub(super) fn new(rate: u32) -> Self {
        Self {
            data: (0..CAPACITY).map(|_| AtomicU32::new(0)).collect(),
            peak: 0.into(),
            written: 0.into(),
            failed: false.into(),
            enabled: true.into(),
            rate,
        }
    }

    pub(super) fn push(&self, samples: impl Iterator<Item = f32>) {
        if !self.enabled.load(Acquire) {
            return;
        }
        let mut cursor = self.written.load(Relaxed);
        let mut peak = 0f32;
        for value in samples {
            let value = if value.is_finite() {
                value.clamp(-1., 1.)
            } else {
                0.
            };
            peak = peak.max(value.abs());
            self.data[cursor as usize % CAPACITY].store(value.to_bits(), Relaxed);
            cursor += 1;
        }
        self.written.store(cursor, Release);
        self.peak.fetch_max(peak.to_bits(), Relaxed);
    }

    pub(super) fn level(&self) -> f32 {
        f32::from_bits(self.peak.swap(0, Relaxed))
    }
    pub(super) fn count(&self) -> u64 {
        self.written.load(Acquire)
    }
}

#[derive(Default)]
pub(super) struct Reader {
    cursor: f64,
    running: bool,
    // Grow only after an underrun or overrun. Keep the learned reserve for this
    // input through mute, pause and take boundaries, never across devices.
    reserve_ms: u32,
    step: f64,
    check: u32,
    pub(super) lost: u64,
}

impl Reader {
    pub(super) fn restart(&mut self, input: &Input) {
        *self = Self {
            cursor: input.count() as f64,
            reserve_ms: self.reserve_ms,
            ..Default::default()
        };
    }

    pub(super) fn next(&mut self, input: &Input) -> f32 {
        let written = input.count();
        let ms = self.reserve_ms.max(12);
        let target = f64::from(input.rate) * f64::from(ms) / 1000.;
        let mut depth = written as f64 - self.cursor;
        // At 192 kHz a learned 96 ms reserve exceeds half of the ring.
        // Never index an overwritten frame, even below the latency limit.
        if depth > (target * 4.).min(CAPACITY as f64) || !self.running {
            if self.running {
                self.lost += 1;
                self.reserve_ms = (ms * 2).min(96);
            }
            self.running = false;
            if depth < target {
                return 0.;
            }
            self.cursor = written as f64 - target;
            self.running = true;
            self.check = 0;
            depth = target;
        }
        let base = self.cursor as u64;
        if base + 1 >= written {
            self.running = false;
            self.lost += 1;
            self.reserve_ms = (ms * 2).min(96);
            return 0.;
        }
        // A slow bounded servo absorbs independent capture/playback clocks.
        // Changes are small enough to avoid chasing individual callback bursts.
        if self.check == 0 {
            let nominal = f64::from(input.rate) / 48000.;
            let desired = nominal * (1. + ((depth - target) / target * 0.003).clamp(-0.005, 0.005));
            self.step = if self.step == 0. {
                nominal
            } else {
                self.step * 0.96 + desired * 0.04
            };
        }
        self.check = (self.check + 1) % 240;
        let sample = |i: u64| f32::from_bits(input.data[i as usize % CAPACITY].load(Relaxed));
        let a = sample(base);
        let value = a + (sample(base + 1) - a) * (self.cursor - base as f64) as f32;
        self.cursor += self.step;
        value
    }
}

#[cfg(windows)]
use rodio::cpal::{
    self,
    traits::{DeviceTrait, HostTrait, StreamTrait},
};

#[cfg(windows)]
pub(crate) fn devices() -> Result<Vec<VocalInput>> {
    cpal::default_host()
        .input_devices()?
        .map(|d| {
            Ok(VocalInput {
                id: d.id()?.to_string(),
                name: d.description()?.name().to_owned(),
            })
        })
        .collect()
}

#[cfg(not(windows))]
pub(crate) fn devices() -> Result<Vec<VocalInput>> {
    Ok(vec![])
}

pub(super) struct Device {
    pub(super) input: Arc<Input>,
    #[cfg(windows)]
    _stream: Option<cpal::Stream>,
}

#[cfg(test)]
pub(super) fn synthetic(input: Arc<Input>) -> Device {
    Device {
        input,
        #[cfg(windows)]
        _stream: None,
    }
}

#[cfg(windows)]
fn capture<T: cpal::SizedSample + Copy>(
    device: &cpal::Device,
    config: &cpal::StreamConfig,
    input: Arc<Input>,
) -> Result<cpal::Stream>
where
    f32: cpal::FromSample<T>,
{
    use cpal::Sample;
    let channels = config.channels as usize;
    let error = input.clone();
    Ok(device.build_input_stream(
        config,
        move |data: &[T], _| {
            input.push(data.chunks_exact(channels).map(|frame| {
                frame.iter().map(|&s| f32::from_sample(s)).sum::<f32>() / channels as f32
            }));
        },
        move |_| error.failed.store(true, Release),
        None,
    )?)
}

#[cfg(windows)]
pub(super) fn open(id: &str, _token: u32) -> Result<Device> {
    let host = cpal::default_host();
    let device = host
        .input_devices()?
        .find(|d| d.id().is_ok_and(|value| value.to_string() == id))
        .context("The selected microphone is unavailable. Select it again.")?;
    let format = device
        .default_input_config()
        .context("Cannot access microphone. Check Windows microphone privacy settings.")?;
    let config = format.config();
    if !(8000..=192000).contains(&config.sample_rate) || !(1..=32).contains(&config.channels) {
        bail!("Unsupported microphone format");
    }
    let input = Arc::new(Input::new(config.sample_rate));
    macro_rules! stream {
        ($t:ty) => {
            capture::<$t>(&device, &config, input.clone())?
        };
    }
    use cpal::SampleFormat::*;
    let stream = match format.sample_format() {
        F32 => stream!(f32),
        I16 => stream!(i16),
        I32 => stream!(i32),
        U16 => stream!(u16),
        F64 => stream!(f64),
        I8 => stream!(i8),
        U8 => stream!(u8),
        U32 => stream!(u32),
        _ => bail!("Unsupported microphone sample format"),
    };
    stream
        .play()
        .context("Could not start the selected microphone")?;
    Ok(Device {
        input,
        _stream: Some(stream),
    })
}

#[cfg(target_os = "android")]
mod android {
    use super::*;
    use jni::{
        objects::{JByteBuffer, JClass},
        JNIEnv,
    };
    use std::sync::Mutex;
    static ACTIVE: Mutex<Option<(u32, Arc<Input>)>> = Mutex::new(None);

    pub(super) fn open(token: u32) -> Result<Device> {
        let input = Arc::new(Input::new(48000));
        *ACTIVE.lock().unwrap() = Some((token, input.clone()));
        Ok(Device { input })
    }

    impl Drop for Device {
        fn drop(&mut self) {
            self.input.enabled.store(false, Release);
            ACTIVE.lock().unwrap().take();
        }
    }

    // AudioRecord.read runs on a dedicated Android worker, never on a system
    // audio callback. The direct buffer stays owned by that worker for this call.
    #[no_mangle]
    pub extern "system" fn Java_app_crossamp_player_NativeAudio_micInput(
        env: JNIEnv,
        _class: JClass,
        token: i64,
        buffer: JByteBuffer,
        bytes: i32,
    ) -> u8 {
        if bytes <= 0 || bytes % 2 != 0 || bytes > 65536 {
            return 0;
        }
        let Ok(active) = ACTIVE.lock() else {
            return 0;
        };
        let Some((id, input)) = active.as_ref() else {
            return 0;
        };
        if i64::from(*id) != token || !input.enabled.load(Acquire) {
            return 0;
        }
        let Ok(capacity) = env.get_direct_buffer_capacity(&buffer) else {
            return 0;
        };
        if capacity < bytes as usize {
            return 0;
        }
        let Ok(ptr) = env.get_direct_buffer_address(&buffer) else {
            return 0;
        };
        if ptr.is_null() {
            return 0;
        }
        // SAFETY: checked direct capacity, synchronous JNI read only, no slice escapes.
        let data = unsafe { std::slice::from_raw_parts(ptr, bytes as usize) };
        input.push(
            data.chunks_exact(2)
                .map(|x| i16::from_le_bytes([x[0], x[1]]) as f32 / 32768.),
        );
        1
    }
    #[no_mangle]
    pub extern "system" fn Java_app_crossamp_player_NativeAudio_micClosed(
        _env: JNIEnv,
        _class: JClass,
        token: i64,
    ) {
        if let Ok(active) = ACTIVE.lock() {
            if let Some((id, input)) = active.as_ref() {
                if i64::from(*id) == token {
                    input.enabled.store(false, Release);
                    input.failed.store(true, Release);
                }
            }
        }
    }
}

#[cfg(target_os = "android")]
pub(super) fn open(_id: &str, token: u32) -> Result<Device> {
    android::open(token)
}

#[cfg(not(any(windows, target_os = "android")))]
pub(super) fn open(_id: &str, _token: u32) -> Result<Device> {
    bail!("Microphone input is not supported on this platform")
}

#[cfg(windows)]
pub(super) fn foreground() -> bool {
    #[link(name = "user32")]
    unsafe extern "system" {
        fn GetForegroundWindow() -> *mut std::ffi::c_void;
        fn GetWindowThreadProcessId(window: *mut std::ffi::c_void, pid: *mut u32) -> u32;
    }
    let mut pid = 0u32;
    // SAFETY: the foreground HWND is queried, the PID pointer is writable.
    unsafe {
        GetWindowThreadProcessId(GetForegroundWindow(), &mut pid);
    }
    pid == std::process::id()
}
#[cfg(not(windows))]
pub(super) fn foreground() -> bool {
    true
}
