// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

use super::{tests::write_pcm_wave, *};
use crate::{api::player::karaoke_guide, player::open_decoder};
use std::{fs, path::Path};

const ID: &str = "0123456789abcdef0123456789abcdef";

fn package(root: &Path, id: &str, backing: &[f32], guide: Option<&[f32]>) -> String {
    let dir = root.join("karaoke/packages").join(id);
    fs::create_dir_all(&dir).unwrap();
    let path = dir.join("backing.wav");
    write_pcm_wave(&path, backing);
    if let Some(samples) = guide {
        write_pcm_wave(&dir.join("guide.wav"), samples);
    }
    path.to_str().unwrap().to_owned()
}

fn playback(paths: &[String], start: u64, practice: Option<PracticeSettings>) -> (Stream, Control) {
    Stream::prepare_configured(
        &paths[0],
        open_decoder(&paths[0]).unwrap(),
        Queue {
            paths: paths.to_vec(),
            ..Default::default()
        },
        start,
        Default::default(),
        start != 0,
        practice,
    )
    .unwrap()
}

// Test real PCM only. A worker holding the queue lock can briefly insert
// complete silence frames in a device-less test draining at CPU speed.
fn pcm(stream: &mut Stream, count: usize) -> Vec<f32> {
    let mut result = Vec::with_capacity(count);
    let deadline = Instant::now() + Duration::from_secs(5);
    while result.len() < count {
        let before = stream.shared.underruns.load(Ordering::Relaxed);
        let sample = stream.next().expect("unexpected EOF");
        if stream.shared.underruns.load(Ordering::Relaxed) == before {
            result.push(sample);
        } else {
            assert!(Instant::now() < deadline);
            std::thread::yield_now();
        }
    }
    result
}

#[test]
fn live_gain_is_stereo_atomic_and_keeps_seek_pause_and_occurrence_clocks() {
    let dir = tempfile::tempdir().unwrap();
    let backing = [0.125, -0.125].repeat(4800);
    let guide: Vec<_> = (0..4800)
        .flat_map(|i| {
            let x = i as f32 / 32768.;
            [x, -x]
        })
        .collect();
    let path = package(dir.path(), ID, &backing, Some(&guide));
    let entry = format!("crossamp-entry:one:{path}");
    let (mut stream, control) = playback(std::slice::from_ref(&entry), 37, None);
    let initial = control.view();
    assert_eq!(initial.path, entry);
    assert_eq!((initial.position_ms, initial.duration_ms), (37, 100));
    assert_eq!(initial.input_format.sample_rate, Some(48_000));
    assert_eq!(initial.input_format.channels, Some(2));
    assert_eq!(initial.input_format.bitrate_kbps, Some(1536));
    assert_eq!(pcm(&mut stream, 2), backing[..2]);
    karaoke_guide(path.clone(), 0.5).unwrap();
    let first = 0.125 + guide[37 * 96 + 2] / 2.;
    assert_eq!(stream.next(), Some(first));
    karaoke_guide(path.clone(), 1.).unwrap();
    assert_eq!(stream.next(), Some(-first));
    control.set_paused(true);
    assert!(stream.by_ref().take(960).all(|s| s == 0.));
    assert_eq!(control.view().position_ms, 37);
    for invalid in [f64::NAN, f64::INFINITY, -0.01, 1.01] {
        assert!(karaoke_guide(path.clone(), invalid).is_err());
    }
    control.set_paused(false);
    let next = 0.125 + guide[37 * 96 + 4];
    assert_eq!(pcm(&mut stream, 2), [next, -next]);
    assert_eq!(control.view().source_generation, initial.source_generation);
    let (mut reopened, sought) = playback(&[entry], 52, None);
    let expected = 0.125 + guide[52 * 96];
    assert_eq!(pcm(&mut reopened, 2), [expected, -expected]);
    assert_ne!(sought.view().source_generation, initial.source_generation);
}

#[test]
fn prefetched_entries_share_only_their_own_package_level() {
    let dir = tempfile::tempdir().unwrap();
    let backing = [0.25, -0.25].repeat(480);
    let guide = [0.875, -0.875].repeat(480);
    let a = package(dir.path(), ID, &backing, Some(&guide));
    let b = package(dir.path(), &"a".repeat(32), &backing, Some(&guide));
    let c = package(dir.path(), &"b".repeat(32), &backing, None);
    karaoke_guide(a.clone(), 1.).unwrap();
    let paths = [
        format!("crossamp-entry:one:{a}"),
        b.clone(),
        c,
        format!("crossamp-entry:two:{a}"),
    ];
    let (mut stream, control) = playback(&paths, 0, None);
    let first = control.view().source_generation;
    assert_eq!(pcm(&mut stream, 960), [1., -1.].repeat(480));
    assert_eq!(pcm(&mut stream, 960), backing);
    assert_eq!(control.view().path, b);
    karaoke_guide(a, 0.5).unwrap();
    assert_eq!(pcm(&mut stream, 960), backing);
    // The test WAV writer rounds 0.875 * 32767 to signed PCM16 value 28671.
    let mixed = 0.25 + 0.5 * (28671. / 32768.);
    assert_eq!(pcm(&mut stream, 960), [mixed, -mixed].repeat(480));
    assert_eq!(control.view().path, paths[3]);
    assert_ne!(control.view().source_generation, first);
}

#[test]
fn practice_splices_and_reseeks_both_stems_together_with_live_gain() {
    let dir = tempfile::tempdir().unwrap();
    let backing: Vec<_> = (0..14_400)
        .flat_map(|i| {
            let x = ((i * 193) % 8192) as f32 / 32768.;
            [x, -x / 2.]
        })
        .collect();
    let guide: Vec<_> = backing.iter().map(|s| -s).collect();
    let path = package(dir.path(), ID, &backing, Some(&guide));
    let settings = PracticeSettings {
        start_ms: 41,
        end_ms: 191,
        tempo_percent: 125,
        semitones: -3,
    };
    let (mut stream, control) = playback(std::slice::from_ref(&path), 41, Some(settings));
    let pass = 120 * 96;
    let first = pcm(&mut stream, pass);
    assert!(first.iter().any(|s| s.abs() > 0.1));
    let generation = control.view().source_generation;
    karaoke_guide(path.clone(), 1.0).unwrap();
    assert!(pcm(&mut stream, pass).iter().all(|s| *s == 0.0));
    assert_ne!(control.view().source_generation, generation);
    karaoke_guide(path, 0.5).unwrap();
    let third = pcm(&mut stream, pass);
    assert!(first.iter().zip(third).all(|(a, b)| *a * 0.5 == b));
}

#[test]
fn discovery_requires_managed_canonical_matching_stems() {
    let dir = tempfile::tempdir().unwrap();
    let samples = [0.25, -0.25].repeat(480);
    for id in ["short".to_string(), "F".repeat(32), "g".repeat(32)] {
        let path = package(dir.path(), &id, &samples, Some(&samples[..2]));
        assert!(karaoke_guide(path.clone(), 1.).is_err());
        assert_eq!(open_decoder(&path).unwrap().next(), Some(0.25));
    }
    let path = package(dir.path(), ID, &samples, None);
    assert!(karaoke_guide(path.clone(), 1.).is_err());
    assert_eq!(open_decoder(&path).unwrap().next(), Some(0.25));
    let guide = Path::new(&path).with_file_name("guide.wav");
    write_pcm_wave(&guide, &samples[..2]);
    assert!(open_decoder(&path).is_err());
    write_pcm_wave(&guide, &samples);
    let bytes = fs::read(&guide).unwrap();
    for index in [0, 4, 8, 16, 20, 22, 24, 28, 32, 34, 36, 40] {
        let mut bad = bytes.clone();
        bad[index] ^= 1;
        fs::write(&guide, bad).unwrap();
        assert!(open_decoder(&path).is_err(), "guide header byte {index}");
    }
    fs::write(&guide, bytes).unwrap();
    fs::write(&path, b"broken").unwrap();
    assert!(open_decoder(&path).is_err());
}
