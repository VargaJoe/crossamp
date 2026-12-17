// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Independent latest-frame lane for the native renderer. The audio producer
//! only copies fixed storage under try_lock; it never waits for UI/IPC/GPU work.
use std::sync::{
    atomic::{AtomicBool, AtomicU64, Ordering},
    Mutex,
};
use std::time::{Duration, Instant};

const FRAMES: usize = 1024;
static ENABLED: AtomicBool = AtomicBool::new(false);
static PLAYING: AtomicBool = AtomicBool::new(false);
static EPOCH: AtomicU64 = AtomicU64::new(0);
static LANE: Mutex<Lane> = Mutex::new(Lane {
    pcm: [0.; FRAMES * 2],
    count: 0,
    rate: 0,
    serial: 0,
    captured: None,
});
struct Lane {
    pcm: [f32; FRAMES * 2],
    count: u32,
    rate: u32,
    serial: u64,
    captured: Option<Instant>,
}

pub(crate) fn new_source() -> u64 {
    let epoch = EPOCH.fetch_add(1, Ordering::AcqRel) + 1;
    if let Ok(mut slot) = LANE.lock() {
        slot.captured = None;
    }
    epoch
}
pub(crate) fn transport(playing: bool) {
    PLAYING.store(playing, Ordering::Release);
}
pub(crate) fn publish(
    pcm: &[[f32; FRAMES]; 8],
    frames: usize,
    channels: usize,
    rate: u32,
    epoch: u64,
) {
    if !ENABLED.load(Ordering::Relaxed)
        || !PLAYING.load(Ordering::Acquire)
        || epoch != EPOCH.load(Ordering::Acquire)
    {
        return;
    }
    if let Ok(mut slot) = LANE.try_lock() {
        if epoch != EPOCH.load(Ordering::Acquire) {
            return;
        }
        let frames = frames.min(FRAMES);
        for (output, (left, right)) in slot
            .pcm
            .chunks_exact_mut(2)
            .zip(pcm[0].iter().zip(pcm[usize::from(channels > 1)].iter()))
            .take(frames)
        {
            output[0] = left.clamp(-1., 1.);
            output[1] = right.clamp(-1., 1.);
        }
        slot.count = frames as u32;
        slot.rate = rate;
        slot.serial += 1;
        slot.captured = Some(Instant::now());
    }
}

/// Versioned fixed-layout ABI. `count` is stereo frames, never scalar samples.
#[repr(C)]
pub struct CommunityPcm {
    pub abi: u32,
    pub count: u32,
    pub rate: u32,
    pub playing: u32,
    pub serial: u64,
    pub pcm: [f32; FRAMES * 2],
}

#[no_mangle]
pub extern "C" fn crossamp_visualization_enable(enabled: u32) {
    ENABLED.store(enabled != 0, Ordering::Release);
    if let Ok(mut slot) = LANE.lock() {
        slot.captured = None;
    }
}

/// # Safety
/// `output` must point to writable, aligned storage for one CommunityPcm.
#[no_mangle]
pub unsafe extern "C" fn crossamp_visualization_pcm(output: *mut CommunityPcm) -> u32 {
    let Some(output) = (unsafe { output.as_mut() }) else {
        return 0;
    };
    output.abi = 1;
    output.count = 0;
    output.rate = 0;
    output.playing = u32::from(PLAYING.load(Ordering::Acquire));
    output.serial = 0;
    if output.playing == 0 {
        return 1;
    }
    if let Ok(slot) = LANE.try_lock() {
        if slot
            .captured
            .is_some_and(|time| time.elapsed() <= Duration::from_millis(100))
        {
            output.count = slot.count;
            output.rate = slot.rate;
            output.serial = slot.serial;
            output.pcm = slot.pcm;
        }
    }
    1
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn independent_lane_bounds_transport_epoch_and_contention() {
        crossamp_visualization_enable(1);
        transport(true);
        let epoch = new_source();
        let mut signal = [[0.; FRAMES]; 8];
        signal[0].fill(0.25);
        signal[1].fill(-0.5);
        publish(&signal, FRAMES, 2, 48000, epoch);
        let mut frame = CommunityPcm {
            abi: 0,
            count: 0,
            rate: 0,
            playing: 0,
            serial: 0,
            pcm: [0.; FRAMES * 2],
        };
        unsafe {
            assert_eq!(crossamp_visualization_pcm(&mut frame), 1);
        }
        assert_eq!((frame.count, frame.rate), (1024, 48000));
        assert_eq!(&frame.pcm[..4], &[0.25, -0.5, 0.25, -0.5]);
        let serial = frame.serial;
        {
            let _held = LANE.lock().unwrap();
            publish(&signal, FRAMES, 2, 48000, epoch);
        }
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!(frame.serial, serial); // producer never waits on consumer lock
        let current = new_source();
        publish(&signal, FRAMES, 2, 48000, epoch);
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!(frame.count, 0);
        signal[0].fill(2.);
        publish(&signal, 256, 1, 8000, current);
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!((frame.count, frame.rate), (256, 8000));
        assert_eq!(&frame.pcm[..2], &[1., 1.]);
        transport(false);
        unsafe {
            crossamp_visualization_pcm(&mut frame);
        }
        assert_eq!((frame.playing, frame.count), (0, 0));
        crossamp_visualization_enable(0);
        assert_eq!(std::mem::size_of::<CommunityPcm>(), 8216);
    }
}
