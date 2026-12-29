// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

//! Device-free seek probes through the real local decoder and prepared PCM stream.
//! The expanded codec matrix intentionally requires ffmpeg; the WAV regression
//! generates its own fixture and runs with the ordinary native test suite.
use crate::player::open_decoder;
use crate::{gapless, media_source::AudioDecoder};
use rodio::{source::UniformSourceIterator, Source};
use std::{
    path::Path,
    sync::atomic::Ordering,
    time::{Duration, Instant},
};

const OUTPUT_RATE: u32 = 48_000;
const CHANNELS: usize = 2;
const DURATION_MS: u64 = 2400;
const PROBE_MS: u64 = 80;
const SEEK_MS: [u64; 8] = [0, 1, 19, 20, 21, 1000, 2399, DURATION_MS];
const MODES: [&str; 3] = ["original", "crossfade", "beatSync"];

#[test]
fn practice_reopen_at_exclusive_end_and_reject_invalid_settings() {
    use crate::api::player::PracticeSettings;
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("edge.wav");
    write_wav(&file, 44100);
    let path = file.to_str().unwrap();
    let settings = PracticeSettings {
        start_ms: 500,
        end_ms: 1200,
        tempo_percent: 103,
        semitones: 2,
    };
    for invalid in [
        PracticeSettings {
            end_ms: 0,
            ..settings
        },
        PracticeSettings {
            end_ms: 599,
            ..settings
        },
        PracticeSettings {
            end_ms: 2401,
            ..settings
        },
        PracticeSettings {
            tempo_percent: 0,
            ..settings
        },
        PracticeSettings {
            semitones: 7,
            ..settings
        },
    ] {
        assert!(invalid.validate(2400).is_err());
    }
    let (mut stream, control) = gapless::Stream::prepare_configured(
        path,
        open_decoder(path).unwrap(),
        Default::default(),
        1200,
        Default::default(),
        true,
        Some(settings),
    )
    .unwrap();
    assert_eq!(control.view().position_ms, 500);
    let inserted = stream.synthetic_samples();
    let mut consumed = 0;
    let deadline = Instant::now() + Duration::from_secs(10);
    while consumed < 48000 {
        let count = inserted.load(Ordering::Acquire);
        assert!(stream.next().is_some());
        if inserted.load(Ordering::Acquire) == count {
            consumed += 1;
        } else {
            assert!(Instant::now() < deadline);
            std::thread::sleep(Duration::from_micros(100));
        }
    }
    assert_eq!(control.view().position_ms, 1015);
}

#[test]
fn practice_loops_use_real_source_clocks_across_rates_pauses_and_queue_edits() {
    use crate::api::player::PracticeSettings;
    for (rate, tempo, key) in [(44100, 100, 0), (48000, 125, -6), (32000, 75, 6)] {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("practice.wav");
        write_wav(&file, rate);
        let path = file.to_str().unwrap();
        let settings = PracticeSettings {
            start_ms: 410,
            end_ms: 710,
            tempo_percent: tempo,
            semitones: key,
        };
        let queue = gapless::Queue {
            paths: vec![path.into()],
            ..Default::default()
        };
        let (mut stream, control) = gapless::Stream::prepare_configured(
            path,
            open_decoder(path).unwrap(),
            queue.clone(),
            410,
            Default::default(),
            true,
            Some(settings),
        )
        .unwrap();
        let mut generation = control.view().source_generation;
        let silence = stream.synthetic_samples();
        let count = 300 * 96 * 100 / tempo as usize;
        let mut reference = Vec::new();
        let deadline = Instant::now() + Duration::from_secs(12);
        for pass in 0..4 {
            let mut pcm = Vec::new();
            while pcm.len() < count {
                let before = silence.load(Ordering::Acquire);
                let pair = [stream.next().unwrap(), stream.next().unwrap()];
                if silence.load(Ordering::Acquire) != before {
                    assert!(Instant::now() < deadline);
                    std::thread::sleep(Duration::from_millis(1));
                    continue;
                }
                pcm.extend(pair);
                if pcm.len() == 2 {
                    let view = control.view();
                    if pass > 0 {
                        assert_ne!(generation, view.source_generation);
                    }
                    generation = view.source_generation;
                    assert_eq!(view.position_ms, 410);
                }
                if pcm.len() == count / 2 {
                    control.set_paused(true);
                    assert!(stream.by_ref().take(960).all(|s| s == 0.));
                    assert_eq!(control.view().position_ms, 560);
                    control.set_queue(gapless::Queue {
                        repeat: pass % 2 == 0,
                        ..queue.clone()
                    });
                    control.set_paused(false);
                }
            }
            assert_eq!(control.view().position_ms, 710);
            assert_eq!(control.view().source_generation, generation);
            if pass == 0 {
                reference = pcm;
            } else {
                assert!(max_delta(&reference, &pcm) < 0.0001, "rate={rate}");
            }
        }
        assert!(reference.iter().any(|s| s.abs() > 0.05));
        if tempo == 100 {
            let fresh = uniform_seek(path, 410);
            assert!(max_delta(&reference[192..fresh.len()], &fresh[192..]) < 0.0001);
        }
        control.set_queue(Default::default());
        assert!(control.view().stopped);
    }
}

fn write_wav(path: &Path, rate: u32) {
    let frames = rate * DURATION_MS as u32 / 1000;
    let data_len = frames * CHANNELS as u32 * 2;
    let mut wav = Vec::with_capacity(data_len as usize + 44);
    wav.extend(b"RIFF");
    wav.extend((36 + data_len).to_le_bytes());
    wav.extend(b"WAVEfmt ");
    wav.extend(16_u32.to_le_bytes());
    wav.extend(1_u16.to_le_bytes());
    wav.extend((CHANNELS as u16).to_le_bytes());
    wav.extend(rate.to_le_bytes());
    wav.extend((rate * CHANNELS as u32 * 2).to_le_bytes());
    wav.extend((CHANNELS as u16 * 2).to_le_bytes());
    wav.extend(16_u16.to_le_bytes());
    wav.extend(b"data");
    wav.extend(data_len.to_le_bytes());
    for frame in 0..frames {
        let time = frame as f64 / rate as f64;
        // A nonstationary, nonsilent stereo signal detects displaced/replayed
        // samples while avoiding intentional Radio Mix silence trimming.
        for channel in 0..CHANNELS {
            let phase = std::f64::consts::TAU
                * ((233.0 + channel as f64 * 107.0) * time + 23.0 * time * time);
            let sample = (0.16 + 0.11 * phase.sin() + 0.035 * (phase * 1.71).sin())
                * if channel == 0 { 1.0 } else { -1.0 };
            wav.extend(((sample * i16::MAX as f64) as i16).to_le_bytes());
        }
    }
    std::fs::write(path, wav).unwrap();
}

fn seek_decoder(path: &str, position_ms: u64) -> AudioDecoder {
    let mut decoder = open_decoder(path).unwrap();
    if position_ms != 0 {
        decoder
            .try_seek(Duration::from_millis(position_ms))
            .unwrap();
    }
    decoder
}

// Keep a constant span and prime before reading format, matching the production
// adapter's documented Vorbis empty-span handling. Conversion is independently
// applied to the same fresh-seek decoder, rather than comparing a Stream to itself.
struct Continuous {
    first: Option<f32>,
    decoder: AudioDecoder,
    channels: rodio::ChannelCount,
    rate: rodio::SampleRate,
}
impl Iterator for Continuous {
    type Item = f32;
    fn next(&mut self) -> Option<f32> {
        self.first.take().or_else(|| self.decoder.next())
    }
}
impl Source for Continuous {
    fn current_span_len(&self) -> Option<usize> {
        None
    }
    fn channels(&self) -> rodio::ChannelCount {
        self.channels
    }
    fn sample_rate(&self) -> rodio::SampleRate {
        self.rate
    }
    fn total_duration(&self) -> Option<Duration> {
        self.decoder.total_duration()
    }
}
fn uniform_seek(path: &str, position_ms: u64) -> Vec<f32> {
    let mut decoder = seek_decoder(path, position_ms);
    let first = decoder.next();
    let source = Continuous {
        first,
        channels: decoder.channels(),
        rate: decoder.sample_rate(),
        decoder,
    };
    UniformSourceIterator::new(
        source,
        (CHANNELS as u16).try_into().unwrap(),
        OUTPUT_RATE.try_into().unwrap(),
    )
    .take((PROBE_MS * OUTPUT_RATE as u64 * CHANNELS as u64 / 1000) as usize)
    .collect()
}

#[derive(Default)]
struct Measurements {
    cases: usize,
    max_raw_initial_delta: f32,
    max_raw_settled_delta: f32,
    max_stream_delta: f32,
    inserted: u64,
    max_inserted_run: u64,
}

fn max_delta(a: &[f32], b: &[f32]) -> f32 {
    a.iter()
        .zip(b)
        .map(|(a, b)| (a - b).abs())
        .fold(0.0, f32::max)
}

fn report_settled_alignment(full: &[f32], raw: &[f32], start: usize, settling: usize, label: &str) {
    let Some(window) = raw.get(settling..settling + 512) else {
        return;
    };
    let mut best = (f64::INFINITY, 0, 0.0_f32);
    for shift_frames in -4096_i64..=4096 {
        let index = start as i64 + settling as i64 + shift_frames * CHANNELS as i64;
        if index < 0 {
            continue;
        }
        let Some(candidate) = full.get(index as usize..index as usize + window.len()) else {
            continue;
        };
        let error = window
            .iter()
            .zip(candidate)
            .map(|(a, b)| f64::from(a - b).powi(2))
            .sum::<f64>();
        if error < best.0 {
            best = (error, shift_frames, max_delta(window, candidate));
        }
    }
    eprintln!(
        "seek-pcm {label}: settled best full-decode shift={} frames window-max-delta={:.8}",
        best.1, best.2
    );
}

fn probe(path: &str, rate: u32, extension: &str) {
    let full: Vec<f32> = open_decoder(path).unwrap().collect();
    let mut measured = Measurements::default();
    for position_ms in SEEK_MS {
        let raw: Vec<f32> = seek_decoder(path, position_ms)
            .take((PROBE_MS * rate as u64 * CHANNELS as u64 / 1000) as usize)
            .collect();
        let start = (position_ms * rate as u64 / 1000) as usize * CHANNELS;
        let baseline = full.get(start..).unwrap_or_default();
        let settling = (rate as usize * 40 / 1000) * CHANNELS;
        if matches!(extension, "wav" | "flac") && position_ms < DURATION_MS {
            let reference_len = baseline
                .len()
                .min((PROBE_MS * rate as u64 * CHANNELS as u64 / 1000) as usize);
            assert_eq!(
                &raw,
                &baseline[..reference_len],
                "{extension}/{rate}/{position_ms}: lossless seek displaced PCM"
            );
        }
        if position_ms == DURATION_MS {
            eprintln!(
                "seek-pcm {extension}/{rate}/end: raw remaining samples={}",
                raw.len()
            );
        }
        measured.max_raw_initial_delta = measured.max_raw_initial_delta.max(max_delta(
            &raw[..raw.len().min(settling)],
            &baseline[..baseline.len().min(settling)],
        ));
        measured.max_raw_settled_delta = measured.max_raw_settled_delta.max(max_delta(
            raw.get(settling..).unwrap_or_default(),
            baseline.get(settling..).unwrap_or_default(),
        ));
        if extension == "ogg"
            && max_delta(
                raw.get(settling..).unwrap_or_default(),
                baseline.get(settling..).unwrap_or_default(),
            ) > 0.0001
        {
            report_settled_alignment(
                &full,
                &raw,
                start,
                settling,
                &format!("{extension}/{rate}/{position_ms}"),
            );
        }
        let expected = uniform_seek(path, position_ms);
        for mode in MODES {
            let (mut stream, control) = gapless::Stream::prepare_with_transition(
                path,
                open_decoder(path).unwrap(),
                gapless::Queue {
                    paths: vec![path.into()],
                    ..Default::default()
                },
                position_ms,
                gapless::TransitionConfig::validated(mode.into(), 1000).unwrap(),
                true,
            )
            .unwrap();
            let synthetic = stream.synthetic_samples();
            let mut pcm = Vec::with_capacity(expected.len());
            let started = Instant::now();
            let deadline = started + Duration::from_secs(3);
            let mut run = 0;
            // An empty decoder reference must still reach actual Stream EOF;
            // otherwise an end-boundary case could pass without polling PCM.
            while pcm.len() < expected.len().max(1) {
                assert!(
                    Instant::now() < deadline,
                    "{extension}/{rate}/{position_ms}/{mode}: stalled"
                );
                let before = synthetic.load(Ordering::Relaxed);
                match stream.next() {
                    Some(sample) if synthetic.load(Ordering::Relaxed) == before => {
                        assert!(sample.is_finite());
                        pcm.push(sample);
                        run = 0;
                    }
                    Some(sample) => {
                        assert_eq!(sample, 0.0);
                        measured.inserted += 1;
                        run += 1;
                        measured.max_inserted_run = measured.max_inserted_run.max(run);
                    }
                    None => break,
                }
                // Pace 5 ms blocks; a tight drain tests disk/decode throughput
                // rather than a real audio callback's bounded delivery rate.
                if pcm.len() % 480 == 0 && !pcm.is_empty() {
                    let elapsed = Duration::from_secs_f64(pcm.len() as f64 / 96_000.0);
                    if let Some(wait) = (started + elapsed).checked_duration_since(Instant::now()) {
                        std::thread::sleep(wait);
                    }
                }
            }
            assert_eq!(
                pcm.len(),
                expected.len(),
                "{extension}/{rate}/{position_ms}/{mode}: {:?}",
                control.view().error
            );
            if expected.is_empty() {
                assert!(
                    control.view().ended,
                    "{extension}/{rate}/{position_ms}/{mode}: empty reference did not reach EOF"
                );
            }
            let delta = max_delta(&pcm, &expected);
            measured.max_stream_delta = measured.max_stream_delta.max(delta);
            assert_eq!(
                delta, 0.0,
                "{extension}/{rate}/{position_ms}/{mode}: stream changed fresh-seek PCM"
            );
            measured.cases += 1;
        }
    }
    eprintln!(
        "seek-pcm {extension} {rate}Hz: cases={} raw-initial-max={:.8} raw-after40ms-max={:.8} stream-max={:.8} synthetic={} max-synthetic-run={}",
        measured.cases, measured.max_raw_initial_delta, measured.max_raw_settled_delta,
        measured.max_stream_delta, measured.inserted, measured.max_inserted_run,
    );
}

#[test]
fn generated_wav_seek_pcm_matches_fresh_decoder_at_both_rates_and_all_modes() {
    let temp = tempfile::tempdir().unwrap();
    for rate in [44_100, 48_000] {
        let path = temp.path().join(format!("seek-{rate}.wav"));
        write_wav(&path, rate);
        probe(path.to_str().unwrap(), rate, "wav");
    }
}

#[test]
fn replacement_streams_keep_distinct_pcm_and_drop_cancels_the_old_worker() {
    let temp = tempfile::tempdir().unwrap();
    let path = temp.path().join("source-lifetime.wav");
    write_wav(&path, OUTPUT_RATE);
    let path = path.to_str().unwrap();
    let original_pcm = uniform_seek(path, 0);
    let replacement_pcm = uniform_seek(path, 1000);
    assert_ne!(original_pcm[0], replacement_pcm[0]);
    for mode in MODES {
        let prepare = |position| {
            gapless::Stream::prepare_with_transition(
                path,
                open_decoder(path).unwrap(),
                gapless::Queue {
                    paths: vec![path.into()],
                    ..Default::default()
                },
                position,
                gapless::TransitionConfig::validated(mode.into(), 1000).unwrap(),
                true,
            )
            .unwrap()
        };
        let pull = |source: &mut gapless::Stream| {
            let deadline = Instant::now() + Duration::from_secs(2);
            let synthetic = source.synthetic_samples();
            loop {
                assert!(Instant::now() < deadline, "{mode}: source PCM stalled");
                let before = synthetic.load(Ordering::Relaxed);
                let sample = source.next().expect("source ended before first frame");
                if synthetic.load(Ordering::Relaxed) == before {
                    break sample;
                }
                assert_eq!(sample, 0.0);
                std::thread::sleep(Duration::from_millis(1));
            }
        };
        let (mut original, old_control) = prepare(0);
        assert_eq!(pull(&mut original), original_pcm[0]);
        let (mut replacement, new_control) = prepare(1000);
        assert_eq!(old_control.view().position_ms, 0);
        assert_eq!(new_control.view().position_ms, 1000);
        assert!(!std::sync::Arc::ptr_eq(
            &original.shared,
            &replacement.shared
        ));
        // Preparing a new Stream does not itself retire a separately owned old
        // Stream. This tests source lifetimes, not the audio backend's swap order.
        assert_eq!(pull(&mut original), original_pcm[1]);
        assert_eq!(pull(&mut replacement), replacement_pcm[0]);
        assert_eq!(pull(&mut replacement), replacement_pcm[1]);
        assert_eq!(new_control.view().position_ms, 1000);
        drop(original);
        assert!(old_control.shared.shutdown.load(Ordering::Acquire));
        let deadline = Instant::now() + Duration::from_secs(2);
        while std::sync::Arc::strong_count(&old_control.shared) > 1 {
            assert!(
                Instant::now() < deadline,
                "{mode}: dropped source worker did not exit"
            );
            std::thread::sleep(Duration::from_millis(1));
        }
        assert!(!new_control.shared.shutdown.load(Ordering::Acquire));
        assert_eq!(pull(&mut replacement), replacement_pcm[2]);
        eprintln!("seek-pcm lifetime {mode}: old-position={} new-position={} old-shutdown=true old-shared-refs=1 new-source-still-delivers=true", old_control.view().position_ms, new_control.view().position_ms);
    }
}

#[test]
#[ignore = "expanded offline codec/rate/seek/mode PCM probe; requires ffmpeg"]
fn generated_codec_seek_pcm_matrix() {
    let temp = tempfile::tempdir().unwrap();
    for rate in [44_100, 48_000] {
        let wav = temp.path().join(format!("seek-{rate}.wav"));
        write_wav(&wav, rate);
        for extension in ["wav", "flac", "mp3", "ogg"] {
            let path = temp.path().join(format!("seek-{rate}.{extension}"));
            if extension != "wav" {
                let status = std::process::Command::new("ffmpeg")
                    .args(["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i"])
                    .arg(&wav)
                    .arg(&path)
                    .status()
                    .expect("ffmpeg must be installed for the expanded probe");
                assert!(status.success(), "cannot encode {extension}/{rate}");
            }
            probe(path.to_str().unwrap(), rate, extension);
        }
    }
}
