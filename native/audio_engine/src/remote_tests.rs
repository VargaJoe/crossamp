// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

//! Opt-in real network fixture tests. tests/run-remote-tests.ps1 starts the
//! HTTP/TLS servers and runs these through the production decoder/PCM path.
use crate::{
    gapless::{Queue, Stream, TransitionConfig},
    player::open_decoder,
};
use rodio::Source;
use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::{Duration, Instant},
};

fn base() -> String {
    std::env::var("CROSSAMP_FIXTURE_URL").expect("start the fixture server")
}
fn key(path: &str, live: bool) -> String {
    format!(
        "crossamp-{}:{}{}",
        if live { "live" } else { "http" },
        base(),
        path
    )
}
fn drain(
    mut stream: Stream,
    control: &crate::gapless::Control,
    seconds: u64,
) -> (Vec<f32>, Vec<String>, bool) {
    let deadline = Instant::now() + Duration::from_secs(seconds);
    let mut pcm = Vec::new();
    let mut tracks = Vec::new();
    let mut overlap = false;
    while Instant::now() < deadline {
        let samples: Vec<_> = stream.by_ref().take(960).collect();
        let view = control.view();
        if tracks.last() != Some(&view.path) {
            tracks.push(view.path);
        }
        overlap |= view.transition_phase == "overlapping";
        pcm.extend(samples.iter());
        if samples.is_empty() || view.ended {
            break;
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    (pcm, tracks, overlap)
}

#[test]
#[ignore = "requires loopback fixture server and qualified FFmpeg; run tests/run-remote-tests.ps1"]
fn remote_fixture_finite_formats_redirect_mime_and_seek() {
    for path in [
        "/tone.wav",
        "/tone.mp3",
        "/tone.flac",
        "/tone.ogg",
        "/tone.m4a",
        "/tone.aac",
        "/index.m3u8",
        "/extensionless",
        "/redirect",
        "/wrong-mime",
    ] {
        let mut decoder = open_decoder(&key(path, false)).unwrap();
        let pcm: Vec<_> = decoder.by_ref().take(48000).collect();
        assert!(
            pcm.iter().any(|s| s.abs() > 0.005),
            "no actual audio for {path}"
        );
        let duration = decoder.total_duration().expect(path).as_millis();
        assert!((5500..=6500).contains(&duration), "{path}: {duration}");
        decoder.try_seek(Duration::from_secs(3)).unwrap();
        let seek_pcm: Vec<_> = decoder.by_ref().collect();
        assert!(seek_pcm.iter().any(|s| s.abs() > 0.005), "seek {path}");
        assert!(
            decoder.remote_state().unwrap().error().is_none(),
            "seek error {path}"
        );
        println!("verified {path}: decoded PCM, finite duration, seek");
    }
}

#[test]
#[ignore = "requires loopback fixture server and qualified FFmpeg"]
fn remote_fixture_radio_icy_and_hls_decode_unknown_duration() {
    for path in ["/radio", "/icy", "/index.m3u8", "/live.m3u8"] {
        let mut decoder = open_decoder(&key(path, true)).unwrap();
        let count = if path == "/live.m3u8" {
            1_152_000
        } else {
            480_000
        };
        let pcm: Vec<_> = decoder.by_ref().take(count).collect();
        assert_eq!(pcm.len(), count, "incomplete stream {path}");
        assert!(pcm.iter().any(|s| s.abs() > 0.005), "{path}");
        assert!(
            decoder.total_duration().is_none(),
            "invented live duration {path}"
        );
        assert!(decoder.try_seek(Duration::from_secs(1)).is_err());
        if path == "/icy" {
            assert_eq!(
                decoder.remote_state().unwrap().stream_title().as_deref(),
                Some("Fixture Radio")
            );
        }
        println!("verified {path}: playable PCM, no seek or invented duration");
    }
}

#[test]
#[ignore = "requires TLS fixture and CA; run tests/run-remote-tests.ps1"]
fn remote_fixture_https_rejects_untrusted_certificate() {
    if !base().starts_with("https://") {
        return;
    }
    let ca = std::env::var("CROSSAMP_CA_FILE").ok();
    std::env::remove_var("CROSSAMP_CA_FILE");
    let mut decoder = open_decoder(&key("/tone.wav", false)).unwrap();
    let state = decoder.remote_state().unwrap();
    assert!(decoder.next().is_none());
    assert!(state.error().is_some());
    if let Some(ca) = ca {
        std::env::set_var("CROSSAMP_CA_FILE", ca);
    }
}

#[test]
#[ignore = "requires loopback fixture server and qualified FFmpeg"]
fn remote_fixture_errors_timeout_disconnect_and_cancel() {
    for path in ["/missing", "/forbidden.m3u8", "/disconnect"] {
        let mut decoder = open_decoder(&key(path, true)).unwrap();
        let state = decoder.remote_state().unwrap();
        let _pcm: Vec<_> = decoder.by_ref().collect();
        assert!(state.error().is_some(), "missing failure {path}");
        println!("verified {path}: understandable terminal error");
    }
    let mut decoder = open_decoder(&key("/stall", true)).unwrap();
    let cancel = Arc::new(AtomicBool::new(false));
    decoder.cancel_on(cancel.clone());
    let thread = std::thread::spawn(move || decoder.next());
    std::thread::sleep(Duration::from_millis(150));
    let clock = Instant::now();
    cancel.store(true, Ordering::Release);
    assert!(thread.join().unwrap().is_none());
    assert!(clock.elapsed() < Duration::from_secs(1));
    let mut decoder = open_decoder(&key("/stall", true)).unwrap();
    let state = decoder.remote_state().unwrap();
    let clock = Instant::now();
    assert!(decoder.next().is_none());
    assert!(clock.elapsed() < Duration::from_secs(14));
    assert!(state.error().is_some());
}

#[test]
#[ignore = "requires loopback fixture server and qualified FFmpeg"]
fn remote_fixture_mixed_queue_and_finite_transitions() {
    let local = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/tone.wav")
        .to_string_lossy()
        .into_owned();
    for mode in ["original", "crossfade", "beatSync"] {
        let paths = vec![
            local.clone(),
            key("/tone.flac", false),
            key("/tone.mp3", false),
        ];
        let (stream, control) = Stream::prepare_with_transition(
            &paths[0],
            open_decoder(&paths[0]).unwrap(),
            Queue {
                paths: paths.clone(),
                ..Default::default()
            },
            0,
            TransitionConfig::validated(mode.into(), 1000).unwrap(),
            false,
        )
        .unwrap();
        let (pcm, seen, overlap) = drain(stream, &control, 15);
        assert!(pcm.iter().any(|s| s.abs() > 0.005));
        assert!(
            seen.contains(&paths[1]) && seen.contains(&paths[2]),
            "{mode}: {seen:?}"
        );
        assert!(control.view().error.is_none(), "{:?}", control.view().error);
        if mode != "original" {
            assert!(overlap, "missing finite transition {mode}");
        }
        println!("verified mixed finite queue {mode}");
    }
}

#[test]
#[ignore = "requires loopback fixture server and qualified FFmpeg"]
fn remote_fixture_live_boundary_fallback_and_nonblocking_prepare() {
    let paths = vec![key("/tone.flac", false), key("/radio", true)];
    let (stream, control) = Stream::prepare_with_transition(
        &paths[0],
        open_decoder(&paths[0]).unwrap(),
        Queue {
            paths: paths.clone(),
            ..Default::default()
        },
        0,
        TransitionConfig::validated("beatSync".into(), 1000).unwrap(),
        false,
    )
    .unwrap();
    let (_, seen, overlap) = drain(stream, &control, 8);
    assert!(seen.contains(&paths[1]), "{seen:?}");
    assert!(!overlap, "live boundary must not run beat/overlap analysis");
    assert!(control
        .view()
        .transition_notice
        .as_deref()
        .is_some_and(|s| s.contains("Original")));
    assert_eq!(control.view().duration_ms, 0);
    let path = key("/stall", true);
    let clock = Instant::now();
    let (stream, _) = Stream::prepare_with_transition(
        &path,
        open_decoder(&path).unwrap(),
        Queue::default(),
        0,
        TransitionConfig::default(),
        false,
    )
    .unwrap();
    assert!(clock.elapsed() < Duration::from_millis(500));
    drop(stream);
    let local = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/tone.wav")
        .to_string_lossy()
        .into_owned();
    for mode in ["original", "crossfade", "beatSync"] {
        let clock = Instant::now();
        let (stream, _) = Stream::prepare_with_transition(
            &local,
            open_decoder(&local).unwrap(),
            Queue {
                paths: vec![local.clone(), path.clone()],
                ..Default::default()
            },
            0,
            TransitionConfig::validated(mode.into(), 1000).unwrap(),
            false,
        )
        .unwrap();
        assert!(
            clock.elapsed() < Duration::from_millis(500),
            "local-to-stalled-remote blocks {mode}"
        );
        drop(stream);
    }
}

#[test]
#[ignore = "requires loopback fixture server and qualified FFmpeg"]
fn remote_fixture_failed_successor_identity_allows_next() {
    let local = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/tone.wav")
        .to_string_lossy()
        .into_owned();
    let bad = key("/missing", false);
    let good = key("/tone.flac", false);
    let queue = Queue {
        paths: vec![local.clone(), bad.clone(), good.clone()],
        ..Default::default()
    };
    for mode in ["original", "crossfade", "beatSync"] {
        let (stream, control) = Stream::prepare_with_transition(
            &local,
            open_decoder(&local).unwrap(),
            queue.clone(),
            0,
            TransitionConfig::validated(mode.into(), 1000).unwrap(),
            false,
        )
        .unwrap();
        drain(stream, &control, 15);
        let view = control.view();
        assert!(view.error.is_some());
        assert_eq!(view.path, bad, "failure belongs to actual successor {mode}");
        assert_eq!(
            view.input_format,
            Default::default(),
            "failed successor cannot retain the preceding input format"
        );
        assert_eq!(
            queue.select_manual(&view.path, false, &mut 1),
            Some(good.clone())
        );
    }
}

#[test]
#[ignore = "requires loopback fixture server and qualified FFmpeg"]
fn remote_fixture_unknown_length_boundary_preserves_authored_tail() {
    let path =
        std::env::temp_dir().join(format!("crossamp-remote-tail-{}.wav", std::process::id()));
    const FRAMES: u32 = 96000;
    let mut bytes = Vec::new();
    bytes.extend(b"RIFF");
    bytes.extend((36 + FRAMES * 4).to_le_bytes());
    bytes.extend(b"WAVEfmt ");
    bytes.extend(16u32.to_le_bytes());
    bytes.extend(1u16.to_le_bytes());
    bytes.extend(2u16.to_le_bytes());
    bytes.extend(48000u32.to_le_bytes());
    bytes.extend(192000u32.to_le_bytes());
    bytes.extend(4u16.to_le_bytes());
    bytes.extend(16u16.to_le_bytes());
    bytes.extend(b"data");
    bytes.extend((FRAMES * 4).to_le_bytes());
    for frame in 0..FRAMES {
        let sample = if frame < 48000 {
            ((frame as f32 * 440. * std::f32::consts::TAU / 48000.).sin() * 8000.) as i16
        } else {
            0
        };
        bytes.extend(sample.to_le_bytes());
        bytes.extend(sample.to_le_bytes());
    }
    std::fs::write(&path, bytes).unwrap();
    let local = path.to_string_lossy().into_owned();
    let remote = key("/radio", false); // Deliberately classified as HTTP media by the user.
    for mode in ["crossfade", "beatSync"] {
        let (mut stream, control) = Stream::prepare_with_transition(
            &local,
            open_decoder(&local).unwrap(),
            Queue {
                paths: vec![local.clone(), remote.clone()],
                ..Default::default()
            },
            0,
            TransitionConfig::validated(mode.into(), 1000).unwrap(),
            false,
        )
        .unwrap();
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut maximum = 0;
        let mut reached = false;
        while Instant::now() < deadline {
            let previous_position = control.view().position_ms;
            let pcm: Vec<_> = stream.by_ref().take(96).collect();
            let view = control.view();
            assert_ne!(
                view.transition_phase, "overlapping",
                "unknown-length stream must preserve Original"
            );
            if view.path == local {
                maximum = maximum.max(view.position_ms);
            } else if view.path == remote {
                reached = true;
                assert_eq!(view.duration_ms, 0);
                break;
            }
            if pcm.is_empty() {
                break;
            }
            // This is an accelerated PCM/identity check, not wall-clock output.
            // Sub-millisecond sleeps round up on Windows and can spend the
            // entire deadline on the local fixture before probing the stream.
            if view.position_ms == previous_position {
                std::thread::sleep(Duration::from_millis(1));
            } else {
                std::thread::yield_now();
            }
        }
        assert!(reached, "unknown-length successor did not play");
        assert!(
            maximum >= 1999,
            "authored quiet tail lost in {mode}: {maximum} ms"
        );
    }
    std::fs::remove_file(path).unwrap();
}

#[test]
#[ignore = "requires loopback fixture server, trusted/untrusted TLS servers"]
fn remote_fixture_redirect_and_nested_tls_validation() {
    if base().starts_with("https://") {
        let mut decoder = open_decoder(&key("/untrusted-nested.m3u8", true)).unwrap();
        assert!(
            decoder.next().is_none(),
            "HTTPS HLS segment must verify its own certificate"
        );
        return;
    }
    let ca = std::env::var("CROSSAMP_REDIRECT_CA").expect("TLS fixture CA");
    std::env::set_var("CROSSAMP_CA_FILE", &ca);
    for path in ["/upgrade", "/nested.m3u8"] {
        let mut decoder = open_decoder(&key(path, true)).unwrap();
        assert!(
            decoder.by_ref().take(48000).any(|v| v.abs() > 0.005),
            "verified TLS {path}"
        );
    }
    let mut decoder = open_decoder(&key("/untrusted-nested.m3u8", true)).unwrap();
    assert!(
        decoder.next().is_none(),
        "HLS segment must verify its own certificate"
    );
    std::env::remove_var("CROSSAMP_CA_FILE");
    let mut decoder = open_decoder(&key("/upgrade", true)).unwrap();
    assert!(decoder.next().is_none(), "redirect must verify certificate");
}
