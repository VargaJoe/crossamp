// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

use super::*;
use rodio::buffer::SamplesBuffer;

fn fixture() -> (Vocal, Arc<input::Input>) {
    let v = Vocal::default();
    let mic = Arc::new(input::Input::new(48000));
    *v.shared.mix.lock().unwrap() = Some(Box::new(Mix::new(mic.clone())));
    v.shared.active.store(true, Release);
    (
        Vocal {
            device: Some(input::synthetic(mic.clone())),
            ..v
        },
        mic,
    )
}

pub(crate) fn silent_music_bus() -> Vocal {
    let (mut v, _) = fixture();
    v.execute(
        Action::Settings(VocalSettings {
            music: 0.,
            ..Default::default()
        }),
        &PlayerSnapshot::default(),
    )
    .unwrap();
    v
}

fn source(samples: Vec<f32>) -> SamplesBuffer {
    SamplesBuffer::new(2.try_into().unwrap(), 48000.try_into().unwrap(), samples)
}

#[test]
fn bypass_is_transparent_including_an_odd_tail() {
    let v = Vocal::default();
    let samples = vec![0.05, 1.1, -0.2];
    let output = v.wrap(source(samples.clone()), Arc::default(), Arc::default());
    assert_eq!(output.collect::<Vec<_>>(), samples);
}

#[test]
fn independent_clocks_drift_starvation_and_overrun() {
    let mic = input::Input::new(44100);
    let mut r = input::Reader::default();
    mic.push(std::iter::repeat(0.25).take(550));
    for n in 0..4000 {
        for _ in 0..120 {
            assert_eq!(r.next(&mic), 0.25);
        }
        let len = if n % 4 == 0 { 111 } else { 110 };
        mic.push(std::iter::repeat(0.25).take(len + usize::from(n % 22 == 0)));
    }
    assert_eq!(r.lost, 0);
    for _ in 0..3000 {
        r.next(&mic);
    }
    assert_eq!(r.lost, 1);
    mic.push(std::iter::repeat(-0.4).take(40000));
    assert_eq!(r.next(&mic), -0.4);
    mic.push(std::iter::repeat(0.5).take(40000));
    assert_eq!(r.next(&mic), 0.5);
    assert_eq!(r.lost, 2);
    assert_eq!(mic.level(), 0.5);
    assert_eq!(mic.level(), 0.);
}

#[test]
fn high_rate_reader_skips_overwritten_audio_after_a_stall() {
    let mic = input::Input::new(192000);
    let mut r = input::Reader::default();
    // Starve the reader until the reserve doubles from 12 to 96 ms.
    for ms in [12, 24, 48] {
        // At 4:1 the fractional read head can finish a few input frames
        // beyond the previous buffer. Include one extra output frame.
        mic.push(std::iter::repeat(0.25).take(192 * ms + 4));
        for _ in 0..48 * ms + 20 {
            r.next(&mic);
        }
    }
    assert_eq!(r.lost, 3);
    mic.push(std::iter::repeat(0.25).take(192 * 96 + 4));
    assert_eq!(r.next(&mic), 0.25);
    // More than a ring, but less than four reserves. The newest sample
    // range is distinct from the data at the wrapped stale cursor.
    mic.push(std::iter::repeat(-0.5).take(192 * 96));
    mic.push(std::iter::repeat(0.75).take(192 * 96));
    assert_eq!(r.next(&mic), 0.75);
    assert_eq!(r.lost, 4);
}

#[test]
fn bursty_capture_learns_a_bounded_reserve_across_takes() {
    // Simulate a device batching three 10 ms reads, with alternating jitter.
    let mic = Arc::new(input::Input::new(48000));
    let mut r = input::Reader::default();
    for round in 0..2 {
        r.restart(&mic);
        let mut audible = 0;
        for i in 0..400 {
            let block = if i % 2 == 0 { 1920 } else { 960 };
            mic.push(std::iter::repeat(0.25).take(block));
            for _ in 0..block {
                if r.next(&mic) == 0.25 {
                    audible += 1;
                }
            }
        }
        assert!(r.lost <= 3, "{round}: {} losses", r.lost);
        assert!(audible > 570000, "{audible}");
        if round == 1 {
            assert_eq!(r.lost, 0);
        }
    }
}

#[test]
fn effects_are_bounded_and_muting_clears_buffered_audio() {
    let mic = Arc::new(input::Input::new(48000));
    let mut m = Mix::new(mic.clone());
    let shared = Shared::default();
    mic.push(std::iter::repeat(1.).take(576));
    assert_eq!(m.frame([0.3, -0.2], &shared), [0.3, -0.2]);
    let fx = VocalSettings {
        monitor: true,
        echo: 0.6,
        reverb: 0.6,
        gain: 3.,
        music: 0.5,
        muted: false,
    };
    m.settings(fx);
    assert_eq!(m.frame([0.5, 0.5], &shared), [1., 1.]);
    for _ in 0..12000 {
        mic.push(std::iter::once(0.));
        assert!(m.frame([0., 0.], &shared)[0].abs() <= 1.);
    }
    assert!(m.echo.ring.iter().any(|x| *x != 0.));
    assert!(m.room[0].ring.iter().any(|x| *x != 0.));
    m.settings(VocalSettings { muted: true, ..fx });
    mic.push(std::iter::repeat(1.).take(576));
    assert_eq!(m.frame([0.5, 0.5], &shared), [0.25, 0.25]);
    m.settings(fx);
    for _ in 0..22000 {
        mic.push(std::iter::once(0.));
        assert_eq!(m.frame([0., 0.], &shared), [0., 0.]);
    }
    assert!(VocalSettings {
        gain: f64::NAN as _,
        ..fx
    }
    .validate()
    .is_err());
    assert!(VocalSettings { echo: 0.61, ..fx }.validate().is_err());
}

#[test]
fn local_take_ignores_monitor_and_master_and_stops_before_successor() -> Result<()> {
    let (mut v, mic) = fixture();
    let root = tempfile::tempdir()?;
    let snapshot = PlayerSnapshot {
        path: root.path().join("input.wav").display().to_string(),
        status: "playing".into(),
        duration_ms: 98000,
        position_ms: 1800,
        volume: 0.,
        ..Default::default()
    };
    let record = || Action::Record {
        root: root.path().display().to_string(),
        dry: true,
        mix: true,
        compensation_ms: 0,
    };
    assert!(v.execute(record(), &PlayerSnapshot::default()).is_err());
    v.execute(
        Action::Settings(VocalSettings {
            gain: 2.,
            music: 0.5,
            ..Default::default()
        }),
        &snapshot,
    )?;
    v.execute(record(), &snapshot)?;
    assert!(v.execute(record(), &snapshot).is_err());
    let epoch = Arc::new(AtomicU64::new(5));
    let mut output = v.wrap(source(vec![0.25; 10000]), Arc::default(), epoch);
    for _ in 0..2 {
        v.set_paused(false);
        mic.push(std::iter::repeat(0.25).take(576));
        for _ in 0..320 {
            mic.push(std::iter::once(0.25));
            for _ in 0..2 {
                assert_eq!(output.next(), Some(0.125));
            }
        }
        v.set_paused(true);
        mic.push(std::iter::repeat(-0.75).take(9600));
        for _ in 0..200 {
            output.next();
        }
    }
    v.set_paused(false);
    v.shared.boundary.store(true, Release);
    for _ in 0..100 {
        assert_eq!(output.next(), Some(0.25));
    }
    v.disable(None);
    assert!(!v.active());
    assert!(!mic.enabled.load(Acquire));
    let takes = takes::list(root.path())?;
    assert_eq!(takes.len(), 1);
    let take = &takes[0];
    assert_eq!(take.frames, 640);
    assert!(!take.partial && !take.incomplete);
    let sample = |name: &str| {
        let bytes = std::fs::read(root.path().join(&take.id).join(name)).unwrap();
        i16::from_le_bytes([bytes[44], bytes[45]])
    };
    assert_eq!(sample("dry.wav"), 16384);
    assert_eq!(sample("mix.wav"), 20479);
    Ok(())
}
