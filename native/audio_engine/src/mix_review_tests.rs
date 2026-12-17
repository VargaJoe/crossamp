// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Independent queue-edit regressions using real WAV decoding and Stream PCM.
use super::*;
use std::time::Instant;

struct Fixture {
    directory: std::path::PathBuf,
    path: String,
}

impl Fixture {
    fn new(frames: usize, seed: i16) -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let directory = std::env::temp_dir().join(format!(
            "crossamp-mix-review-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir_all(&directory).unwrap();
        let path = directory.join("fixture.wav").to_string_lossy().into_owned();
        let data_len = frames as u32 * 4;
        let mut bytes = Vec::with_capacity(data_len as usize + 44);
        bytes.extend(b"RIFF");
        bytes.extend((data_len + 36).to_le_bytes());
        bytes.extend(b"WAVEfmt ");
        bytes.extend(16_u32.to_le_bytes());
        bytes.extend(1_u16.to_le_bytes());
        bytes.extend(2_u16.to_le_bytes());
        bytes.extend(48_000_u32.to_le_bytes());
        bytes.extend(192_000_u32.to_le_bytes());
        bytes.extend(4_u16.to_le_bytes());
        bytes.extend(16_u16.to_le_bytes());
        bytes.extend(b"data");
        bytes.extend(data_len.to_le_bytes());
        for frame in 0..frames {
            // Distinct source values also detect duplicated/skipped intervals.
            let value = seed + (frame % 701) as i16;
            bytes.extend(value.to_le_bytes());
            bytes.extend((-value).to_le_bytes());
        }
        std::fs::write(&path, bytes).unwrap();
        Self { directory, path }
    }

    fn reference(&self) -> Vec<f32> {
        uniform(crate::player::open_decoder(&self.path).unwrap()).collect()
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.directory);
    }
}

fn queue(paths: &[&Fixture]) -> Queue {
    Queue {
        paths: paths.iter().map(|p| p.path.clone()).collect(),
        ..Default::default()
    }
}

fn start(paths: &[&Fixture], position_ms: u64) -> (Stream, Control) {
    Stream::prepare_with_transition(
        &paths[0].path,
        crate::player::open_decoder(&paths[0].path).unwrap(),
        queue(paths),
        position_ms,
        TransitionConfig::validated("crossfade".into(), 1000).unwrap(),
        position_ms != 0,
    )
    .unwrap()
}

// Yield regularly to the worker, count only delivered source PCM, and make a
// stalled producer a bounded test failure rather than an infinite iterator.
fn pull(stream: &mut Stream, count: Option<usize>) -> Vec<f32> {
    let deadline = Instant::now() + Duration::from_secs(3);
    let mut pcm = Vec::new();
    loop {
        if count == Some(pcm.len()) {
            return pcm;
        }
        assert!(
            Instant::now() < deadline,
            "stream stalled before requested source PCM/EOF"
        );
        let before = stream.shared.underruns.load(Ordering::Relaxed);
        match stream.next() {
            Some(sample) if stream.shared.underruns.load(Ordering::Relaxed) == before => {
                pcm.push(sample)
            }
            Some(sample) => {
                assert_eq!(sample, 0.0);
                std::thread::sleep(Duration::from_millis(1));
            }
            None => {
                assert!(
                    count.is_none(),
                    "stream stopped before requested source PCM"
                );
                return pcm;
            }
        }
        if pcm.len() % 960 == 0 {
            std::thread::yield_now();
        }
    }
}

fn two_track_reference(a: &Fixture, b: &Fixture) -> Vec<f32> {
    let first = a.reference();
    let second = b.reference();
    let overlap_frames = (first.len() / 4).min(second.len() / 4).min(48_000);
    let overlap_samples = overlap_frames * 2;
    let mut result = first[..first.len() - overlap_samples].to_vec();
    for frame in 0..overlap_frames {
        let t = frame as f32 / (overlap_frames - 1) as f32;
        for channel in 0..2 {
            result.push(
                first[first.len() - overlap_samples + frame * 2 + channel] * (1.0 - t)
                    + second[frame * 2 + channel] * t,
            );
        }
    }
    result.extend_from_slice(&second[overlap_samples..]);
    result
}

#[test]
fn completed_overlap_duration_edit_preserves_remaining_source_exactly() {
    let a = Fixture::new(12_000, 3000);
    let b = Fixture::new(12_000, 9000);
    let expected = two_track_reference(&a, &b);
    let (mut stream, control) = start(&[&a, &b], 0);
    let mut actual = pull(&mut stream, Some(a.reference().len()));
    let overlap = stream.chunk.as_ref().unwrap().overlap.as_ref().unwrap();
    assert_eq!(
        overlap.progress.load(Ordering::Acquire),
        overlap.samples as u64
    );
    control.set_paused(true);
    assert_eq!(control.view().path, b.path);
    control.set_transition(TransitionConfig::validated("crossfade".into(), 2000).unwrap());
    control.set_paused(false);
    actual.extend(pull(&mut stream, None));
    assert_eq!(
        actual, expected,
        "editing at completed overlap must not replay the incoming prefix"
    );
    assert!(control.view().ended);
}

#[test]
fn removing_finished_outgoing_at_exact_overlap_end_keeps_incoming_playing() {
    let a = Fixture::new(12_000, 3500);
    let b = Fixture::new(12_000, 9500);
    let expected = two_track_reference(&a, &b);
    let (mut stream, control) = start(&[&a, &b], 0);
    let mut actual = pull(&mut stream, Some(a.reference().len()));
    control.set_paused(true);
    assert_eq!(control.view().path, b.path);
    control.set_queue(queue(&[&b]));
    assert!(
        !control.view().stopped,
        "completed outgoing participant is no longer audible"
    );
    control.set_paused(false);
    actual.extend(pull(&mut stream, None));
    assert_eq!(actual, expected);
    assert_eq!(control.view().path, b.path);
}

#[test]
fn appending_successor_after_eof_preparation_does_not_leave_worker_terminal() {
    let a = Fixture::new(9600, 4000);
    let b = Fixture::new(9600, 11000);
    let (mut stream, control) = start(&[&a], 0);
    assert!(
        control
            .shared
            .state
            .lock()
            .unwrap()
            .packets
            .iter()
            .any(|p| matches!(p, Packet::End(None))),
        "fixture must exercise prepared EOF before the edit"
    );
    control.set_queue(queue(&[&a, &b]));
    let actual = pull(&mut stream, None);
    let mut expected = a.reference();
    expected.extend(b.reference());
    assert_eq!(
        actual, expected,
        "already queued original PCM must survive EOF replan"
    );
    assert!(control.view().ended);
    assert_eq!(control.view().path, b.path);
}

#[test]
fn radio_explicit_seek_keeps_original_source_clock_and_pcm() {
    let a = Fixture::new(48_000, 5000);
    let (mut stream, control) = start(&[&a], 250);
    let prefix = pull(&mut stream, Some(96));
    assert_eq!(control.view().position_ms, 251);
    let mut actual = prefix;
    actual.extend(pull(&mut stream, None));
    assert_eq!(actual, a.reference()[24_000..]);
}

#[test]
fn review_uncommitted_edit_preserves_resampled_current_pcm() {
    let a = Fixture::new(12_000, 3000);
    let mut bytes = std::fs::read(&a.path).unwrap();
    bytes[24..28].copy_from_slice(&44_100_u32.to_le_bytes());
    bytes[28..32].copy_from_slice(&176_400_u32.to_le_bytes());
    std::fs::write(&a.path, bytes).unwrap();
    let stale = Fixture::new(12_000, 6000);
    let b = Fixture::new(12_000, 9000);
    let expected = two_track_reference(&a, &b);
    let (mut stream, control) = start(&[&a, &stale], 0);
    control.set_queue(queue(&[&a, &b]));
    let actual = pull(&mut stream, None);
    assert_eq!(
        actual.len(),
        expected.len(),
        "queue edit changed resampled frame count"
    );
    assert!(
        actual == expected,
        "queue edit changed current PCM at sample {:?}",
        actual.iter().zip(&expected).position(|(a, b)| a != b)
    );
}

#[test]
fn review_original_switch_restores_unconsumed_trailing_silence() {
    let a = Fixture::new(24_000, 3000);
    let mut bytes = std::fs::read(&a.path).unwrap();
    bytes[44 + 12_000 * 4..].fill(0);
    std::fs::write(&a.path, bytes).unwrap();
    let b = Fixture::new(24_000, 9000);
    let (mut stream, control) = start(&[&a, &b], 0);
    control.set_transition(TransitionConfig::validated("original".into(), 1000).unwrap());
    let actual = pull(&mut stream, None);
    let mut expected = a.reference();
    expected.extend(b.reference());
    assert_eq!(
        actual.len(),
        expected.len(),
        "switching to Original before overlap must preserve remaining source silence"
    );
    assert!(actual == expected);
}
