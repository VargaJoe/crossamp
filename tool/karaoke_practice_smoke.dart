// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/karaoke/lyric_draft.dart';
import 'package:cross_amp/services/karaoke/lyrics.dart';
import 'package:cross_amp/services/karaoke/practice.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;

/// Test-only generated stereo sweep. Never reads the operator's music.
Uint8List _sweep() {
  const rate = 44100, frames = rate * 12;
  final wav = ByteData(44 + frames * 4);
  void tag(int at, String text) =>
      wav.buffer.asUint8List().setAll(at, text.codeUnits);
  void u32(int at, int n) => wav.setUint32(at, n, Endian.little);
  void i16(int at, int n) => wav.setInt16(at, n, Endian.little);
  tag(0, 'RIFF');
  u32(4, wav.lengthInBytes - 8);
  tag(8, 'WAVEfmt ');
  u32(16, 16);
  i16(20, 1);
  i16(22, 2);
  u32(24, rate);
  u32(28, rate * 4);
  i16(32, 4);
  i16(34, 16);
  tag(36, 'data');
  u32(40, frames * 4);
  for (int i = 0; i < frames; i++) {
    final t = i / rate;
    final value = (6000 * math.sin(2 * math.pi * t * (340 + 7 * t))).round();
    i16(44 + 4 * i, value);
    i16(46 + 4 * i, value ~/ 2);
  }
  return wav.buffer.asUint8List();
}

Future<void> main(List<String> args) async {
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  final child = args.isNotEmpty && args.first == 'multi_window';
  if (!const bool.fromEnvironment('CROSSAMP_TEST') ||
      support.isEmpty ||
      !Directory(support).isAbsolute ||
      (!child && await Directory(support).exists())) {
    throw StateError(
        'Requires a fresh absolute CROSSAMP_TEST_SUPPORT and CROSSAMP_TEST=true.');
  }
  if (child) return app.main(args);
  await Directory(support).create(recursive: true);
  final report = <String, dynamic>{
    'platform': Platform.operatingSystem,
    'passed': false
  };
  void check(bool valid, String step) {
    if (!valid) throw StateError(step);
  }

  Future<void> waitFor(String step, bool Function() ready) async {
    final watch = Stopwatch()..start();
    while (!ready()) {
      if (watch.elapsed.inSeconds > 16) throw StateError(step);
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  try {
    await app.main(args);
    final s = app.activeSession!, p = s.owner!;
    await waitFor('startup', () => s.data.isNotEmpty);
    await p.setVolume(0);
    check(p.playback.volume == 0, 'muting');
    final file = await File('$support/sweep.wav').writeAsBytes(_sweep());
    await p.addFiles([file.path], autoplay: false);
    check(p.tracks.length == 1, 'load');
    final id = p.tracks.single.path;
    // On Android the route future completes only after dismissing the page.
    // Keep it open for the editor and practice actions.
    if (Platform.isAndroid) {
      unawaited(s.showAuxiliary('karaoke'));
    } else {
      await s.showAuxiliary('karaoke');
    }
    await waitFor(
        'operator',
        () =>
            s.panelVisible('karaoke') &&
            s.karaokeSnapshot['selectedId'] == id &&
            s.karaokeSnapshot['busy'] != true);
    await s.karaokeAction('editorPlayPause', {'trackId': id});
    await waitFor('play', () => p.playback.positionMs > 150);
    final stamp = await s.lyricStamp(id);
    report['stampMs'] = stamp;
    await p.pause();
    final draft = LyricDraft(null)
      ..lines.addAll([
        DraftLine('First marker', stamp),
        const DraftLine('Second marker', 4000)
      ]);
    final text = draft.encode(export: true);
    await s.saveLyricDraft(id, text, recordingId: null, assetId: null);
    await writeNewLrc('$support/result.lrc', text);
    check(
        LyricSheet.parse(await File('$support/result.lrc').readAsBytes())
                .cues
                .first
                .timeMs ==
            stamp,
        'LRC round trip');
    report['editor'] = true;
    Future<void> configure(Practice v) async {
      await s.karaokeAction('practice', {'id': id, ...v.toJson()});
      check(p.error == null, 'practice ${p.error}');
    }

    const settings =
        Practice(startMs: 900, endMs: 1700, tempoPercent: 75, semitones: 6);
    await configure(settings);
    check(p.playback.status == 'paused' && p.playback.positionMs == 900,
        'paused start');
    await p.play();
    await waitFor(
        'practice clock', () => p.karaokeActive && p.playback.sourceAdvancing);
    final generation = p.playback.sourceGeneration;
    await waitFor('wrap', () => p.playback.sourceGeneration != generation);
    check(p.playback.positionMs >= 900 && p.playback.positionMs <= 1700,
        'loop bounds');
    report['wrapped'] = true;
    await configure(settings.withTempo(125).withPitch(-6));
    await p.seek(const Duration(milliseconds: 1300));
    check(
        p.playback.practice?.semitones == -6 &&
            p.playback.practice?.tempoPercent == 125,
        'seek retains settings');
    await waitFor(
        'fast source',
        () =>
            p.sourceTimeline.toJson()['rate'] == 1.25 &&
            p.playback.sourceAdvancing);
    // A seek clears the analysis window. The first consumed frame can precede
    // the first complete window, especially during a cold device start.
    var peak = 0.0;
    for (var i = 0; i < 40 && peak == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      peak = (await native.visualizerGetBands()).fold<double>(0, math.max);
    }
    check(peak > 0, 'muted PCM');
    report['peak'] = peak;
    await p.pause();
    final paused = p.playback.positionMs;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await p.pollNow();
    check(p.playback.positionMs == paused, 'stable pause');
    await configure(const Practice());
    check(
        p.playback.practice == null && p.playback.status == 'paused', 'reset');
    await p.stop();
    report['passed'] = true;
  } catch (e, stack) {
    report['error'] = '$e';
    report['stack'] = stack.toString().split('\n').take(5).toList();
    report['playerError'] = app.activeSession?.owner?.error;
  } finally {
    await File('$support/report.json')
        .writeAsString(jsonEncode(report), flush: true);
    await app.activeSession?.closeAll();
  }
}
