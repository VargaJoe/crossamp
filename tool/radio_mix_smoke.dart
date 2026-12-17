import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:path/path.dart' as p;

/// Real bridge/output/window smoke. Native rendered-PCM tests separately prove
/// what was mixed; polling snapshots is not an audible beat-alignment test.
Future<void> verifyRadioMix(
    PlayerSession session, String output, Map<String, dynamic> report) async {
  final model = session.owner!;
  await model.clear();
  await model.setVolume(0);
  if (model.repeat) await model.toggleRepeat();
  if (model.shuffle) await model.toggleShuffle();
  final paths = <String>[];
  for (var i = 0; i < 2; i++) {
    final file = File('$output.beat-$i.wav');
    await file.writeAsBytes(_beatFixture(i == 0 ? 120 : 126, i));
    paths.add(p.normalize(file.absolute.path));
  }
  await _phase(output, 'transport');

  // Exercise the exact controller commands while the native overlap is audible.
  await model.clear();
  await model.setTransition(mode: TransitionMode.crossfade, durationMs: 3000);
  await model.setEqualizer(enabled: true, preampDb: -3, band: 4, gain: 2);
  await model.addFiles(paths);
  final overlapWait = Stopwatch()..start();
  while ((await native.playerSnapshot()).transitionPhase != 'overlapping') {
    if (overlapWait.elapsedMilliseconds > 15000) {
      throw StateError('No overlap for transport checks');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  await model.pause();
  final paused = await native.playerSnapshot();
  await Future<void>.delayed(const Duration(milliseconds: 150));
  final stillPaused = await native.playerSnapshot();
  if (paused.positionMs != stillPaused.positionMs ||
      paused.transitionProgress != stillPaused.transitionProgress) {
    throw StateError('Pause moved an overlap clock');
  }
  await model.seek(const Duration(milliseconds: 1200));
  final sought = await native.playerSnapshot();
  if (sought.transitionPhase == 'overlapping' ||
      sought.positionMs != BigInt.from(1200)) {
    throw StateError(
        'Seek did not reset overlap/source time: phase=${sought.transitionPhase}, position=${sought.positionMs}, status=${sought.status}');
  }
  await model.play();
  await model.stop();
  await Future<void>.delayed(const Duration(milliseconds: 600));
  if ((await native.playerSnapshot()).status != 'stopped') {
    throw StateError('Cancelled overlap restarted playback');
  }
  await session.panels['playlist']!.invokeMethod('command', {
    'op': 'transition',
    'args': {'mode': 'beatSync', 'durationMs': 8000}
  });
  if (model.transitionMode != TransitionMode.beatSync ||
      model.transitionDurationMs != 8000) {
    throw StateError('Auxiliary window did not route transition to owner');
  }
  await model.save();
  final saved = jsonDecode(await model.storage.readAsString()) as Map;
  if (saved['transitionMode'] != 'beatSync' ||
      saved['transitionDurationMs'] != 8000) {
    throw StateError('Transition preferences did not persist');
  }
  await model.setEqualizer(enabled: false, reset: true);
  await model.clear();

  // An unambiguous non-rhythmic source must explain its ordinary-crossfade
  // fallback through the real bridge and tooltip, including one-item repeat.
  final ambient = File('$output.ambient.wav');
  await ambient.writeAsBytes(_beatFixture(120, 2, percussion: false));
  await model.setTransition(mode: TransitionMode.beatSync, durationMs: 2000);
  await model.toggleRepeat();
  await model.addFiles([p.normalize(ambient.absolute.path)]);
  final fallbackWait = Stopwatch()..start();
  var fallbackObserved = false;
  while (fallbackWait.elapsedMilliseconds < 15000) {
    final state = await native.playerSnapshot();
    if (state.error != null) throw StateError(state.error!);
    if (state.transitionPhase == 'overlapping' &&
        state.transitionNotice != null) {
      await model.pollNow();
      if (!session.transitionStatus.contains('Beat sync unavailable')) {
        throw StateError('Fallback reason did not reach the track tooltip');
      }
      fallbackObserved = true;
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  if (!fallbackObserved) throw StateError('Ambient beat fallback not observed');
  await model.stop();
  await model.toggleRepeat();
  await model.clear();

  await _verifyAutomaticTiming(session, output, report);

  final modeReports = <Map<String, dynamic>>[];
  for (var run = 1; run <= 2; run++) {
    for (final mode in TransitionMode.values) {
      await model.clear();
      await session
          .command('transition', {'mode': mode.wire, 'durationMs': 3000});
      if (model.error != null) throw StateError(model.error!);
      final menu = session
          .buildMenu()
          .items!
          .singleWhere((item) => item.label == 'Transition between tracks')
          .submenu!;
      final checked = menu.items!
          .where((item) => item.type == 'checkbox' && item.checked == true);
      if (checked.length != 1 || checked.single.label != mode.label) {
        throw StateError('Menu did not select ${mode.label}');
      }
      await _phase(output, '${mode.wire}$run');
      await model.addFiles(paths);
      final clock = Stopwatch()..start();
      final seen = <String>[];
      var overlapSeen = false;
      var midpointSeen = false;
      var spectrumSeen = false;
      var ended = false;
      final phases = <String>{};
      final notices = <String>{};
      while (clock.elapsedMilliseconds < 30000) {
        final state = await native.playerSnapshot();
        if (state.error != null) throw StateError(state.error!);
        phases.add(state.transitionPhase);
        if (state.transitionNotice != null) {
          notices.add(state.transitionNotice!);
        }
        if (seen.isEmpty || seen.last != state.path) seen.add(state.path);
        if (state.transitionPhase == 'overlapping') {
          overlapSeen = true;
          if (state.transitionOutgoingPath != paths[0] ||
              state.transitionIncomingPath != paths[1]) {
            throw StateError('Wrong overlap participants');
          }
          if (state.path == paths[1]) {
            midpointSeen = true;
            if (state.positionMs == BigInt.zero) {
              throw StateError('Incoming overlap position incorrectly reset');
            }
          }
        }
        if (state.status == 'playing' && !spectrumSeen) {
          spectrumSeen =
              (await native.visualizerGetBands()).any((value) => value > 0.02);
        }
        if (state.status == 'ended') {
          ended = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      if (!ended || seen.join('|') != paths.join('|') || !spectrumSeen) {
        throw StateError('${mode.wire}: invalid sequence/end/spectrum: $seen');
      }
      if (mode == TransitionMode.original && overlapSeen) {
        throw StateError('Original mode unexpectedly mixed');
      }
      if (mode != TransitionMode.original && (!overlapSeen || !midpointSeen)) {
        throw StateError(
            '${mode.wire}: overlap or midpoint not observed: $phases');
      }
      if (mode == TransitionMode.beatSync && notices.isNotEmpty) {
        throw StateError(
            'Reliable beat fixture unexpectedly fell back: $notices');
      }
      await model.pollNow();
      if (model.currentIndex != 1 || model.playback.path != paths[1]) {
        throw StateError('Flutter did not adopt the native track');
      }
      modeReports.add({
        'run': run,
        'mode': mode.wire,
        'elapsedMs': clock.elapsedMilliseconds,
        'overlapSeen': overlapSeen,
        'midpointSeen': midpointSeen,
        'phases': phases.toList(),
        'notices': notices.toList(),
        'spectrumSeen': spectrumSeen,
      });
    }
  }
  await _phase(output, 'done');
  report['radioMixPassed'] = true;
  report['transitionModes'] = modeReports;
  report['overlapTransportPassed'] = true;
  report['transitionPersistencePassed'] = true;
  report['beatFallbackPassed'] = true;
  report['measurementScope'] =
      'Real bridge/device and UI state, muted; rendered PCM separately proves trim, overlap and beat alignment.';
}

// Identical manual settings must start at different source positions when the
// terminal quiet region moves. An earlier quiet passage must not end the song.
Future<void> _verifyAutomaticTiming(
    PlayerSession session, String output, Map<String, dynamic> report) async {
  final model = session.owner!;
  await session.panels['playlist']!.invokeMethod('command', {
    'op': 'transition',
    'args': {'mode': 'crossfade', 'durationMs': 0}
  });
  if (model.error != null || model.transitionDurationMs != 0) {
    throw StateError('Auto did not reach the native owner: ${model.error}');
  }
  await model.save();
  final saved = jsonDecode(await model.storage.readAsString()) as Map;
  if (saved['transitionDurationMs'] != 0) {
    throw StateError('Auto timing preference did not persist');
  }
  final durationMenu = session
      .buildMenu()
      .items!
      .singleWhere((item) => item.label == 'Transition between tracks')
      .submenu!
      .items!
      .singleWhere((item) => item.label == 'Transition length')
      .submenu!
      .items!;
  if (durationMenu.where((item) => item.checked == true).single.label !=
          'Auto' ||
      !session.transitionStatus.contains('Auto')) {
    throw StateError('Auto menu/tooltip selection is missing');
  }
  final starts = <int>[];
  for (final quietTailSeconds in [2, 1]) {
    await model.clear();
    final outgoing = File('$output.auto-$quietTailSeconds.wav');
    final incoming = File('$output.auto-incoming.wav');
    await outgoing.writeAsBytes(_autoFixture(quietTailSeconds));
    await incoming.writeAsBytes(_autoFixture(0));
    final outPath = p.normalize(outgoing.absolute.path);
    final inPath = p.normalize(incoming.absolute.path);
    await model.addFiles([outPath, inPath]);
    final clock = Stopwatch()..start();
    var observed = false;
    while (clock.elapsedMilliseconds < 12000) {
      final state = await native.playerSnapshot();
      if (state.error != null) throw StateError(state.error!);
      if (state.transitionPhase == 'overlapping') {
        final position = state.positionMs.toInt();
        final expected = (7 - quietTailSeconds) * 1000;
        if (state.path != outPath ||
            state.transitionIncomingPath != inPath ||
            position < expected - 100 ||
            position > expected + 300) {
          throw StateError(
              'Auto chose source $position ms, expected near $expected ms');
        }
        starts.add(position);
        observed = true;
        break;
      }
      if (state.status == 'ended') break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    if (!observed) throw StateError('Auto overlap was not observed');
    await model.stop();
  }
  if (starts[1] - starts[0] < 700) {
    throw StateError('Auto behaved like a fixed overlap duration: $starts');
  }
  await model.clear();
  report['autoTimingPassed'] = true;
  report['autoOverlapSourceStartsMs'] = starts;
}

Uint8List _autoFixture(int quietTailSeconds) {
  const rate = 48000, frames = rate * 8;
  final data = ByteData(44 + frames * 2);
  void text(int at, String value) {
    for (var i = 0; i < value.length; i++) {
      data.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + frames * 2, Endian.little);
  text(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < frames; i++) {
    final time = i / rate;
    final quiet = (time >= 2 && time < 3) || time >= 7 - quietTailSeconds;
    final amplitude = time < 0.3 || time >= 7 ? 0.0 : (quiet ? 0.015 : 0.6);
    data.setInt16(
        44 + i * 2,
        (amplitude * math.sin(2 * math.pi * 440 * time) * 32767).round(),
        Endian.little);
  }
  return data.buffer.asUint8List();
}

// The host must consume the final CPU interval before this short-lived app
// exits. A phase acknowledgment avoids a sleep-based exit/sampling race.
Future<void> _phase(String output, String value) async {
  final acknowledgment = File('$output.phase.ack.$value');
  if (await acknowledgment.exists()) {
    await acknowledgment.delete();
  }
  await File('$output.phase').writeAsString(value, flush: true);
  final wait = Stopwatch()..start();
  while (wait.elapsedMilliseconds < 3000) {
    if (await acknowledgment.exists()) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw StateError('Host did not acknowledge CPU phase $value');
}

Uint8List _beatFixture(double bpm, int voice, {bool percussion = true}) {
  const rate = 48000;
  const frames = rate * 10;
  final data = ByteData(44 + frames * 2);
  void text(int at, String value) {
    for (var i = 0; i < value.length; i++) {
      data.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + frames * 2, Endian.little);
  text(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < frames; i++) {
    final time = i / rate;
    var sample = 0.0;
    if (time >= 0.3 && time < 9.3) {
      final musicTime = time - 0.3;
      final beatTime = musicTime % (60 / bpm);
      final pulse = beatTime < 0.035
          ? math.exp(-beatTime * 100) * math.sin(2 * math.pi * 1200 * musicTime)
          : 0.0;
      final tone = math.sin(2 * math.pi * (220 + voice * 110) * musicTime);
      final fade = time > 7.3 ? (9.3 - time) / 2 : 1.0;
      sample = ((percussion ? pulse * 0.7 : 0) + tone * 0.06) * fade;
    }
    data.setInt16(44 + i * 2, (sample * 30000).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}
