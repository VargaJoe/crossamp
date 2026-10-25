import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:path/path.dart' as p;

/// Real Windows Release/bridge/device verification. PCM gap measurement is a
/// separate native test: UI polling cannot measure an audio boundary accurately.
Future<void> verifyGapless(
    PlayerSession session, String output, Map<String, dynamic> report) async {
  final model = session.owner!;
  await model.clear();
  await model.setTransition(mode: TransitionMode.original);
  await model.setVolume(0);
  if (model.repeat) await model.toggleRepeat();
  if (model.shuffle) await model.toggleShuffle();
  final paths = <String>[];
  for (var track = 0; track < 3; track++) {
    const rate = 48000, frames = 24000;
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
      data.setInt16(
          44 + i * 2,
          (math.sin(2 * math.pi * (500 + track * 500) * i / rate) * 8000)
              .round(),
          Endian.little);
    }
    final file = File('$output.track-$track.wav');
    await file.writeAsBytes(data.buffer.asUint8List());
    paths.add(p.normalize(file.absolute.path));
  }
  await model.setEqualizer(enabled: true, preampDb: -3, band: 4, gain: 2);
  await model.addFiles(paths);
  final seen = <String>[];
  final positions = <int>[];
  var spectrumSeen = false;
  final clock = Stopwatch()..start();
  while (clock.elapsedMilliseconds < 5000) {
    final state = await native.playerSnapshot();
    if (state.error != null) throw StateError(state.error!);
    if (seen.isEmpty || seen.last != state.path) {
      seen.add(state.path);
      positions.add(state.positionMs.toInt());
    }
    if (state.status == 'playing') {
      spectrumSeen |= (await native.visualizerGetBands()).any((v) => v > 0.1);
    }
    if (state.status == 'ended') break;
    await Future<void>.delayed(const Duration(milliseconds: 8));
  }
  if (seen.join('|') != paths.join('|')) {
    throw StateError('Native sequence differs: $seen');
  }
  final ended = await native.playerSnapshot();
  if (ended.status != 'ended' || !spectrumSeen) {
    throw StateError('Sequence did not end or PCM analyzer remained blank');
  }
  await model.pollNow();
  if (model.currentIndex != 2 || model.playback.path != paths[2]) {
    throw StateError('UI did not reconcile native current track');
  }
  // Play only one remaining track with repeat. Its native timeline must wrap.
  await model.clear();
  await model.toggleRepeat();
  await model.addFiles([paths[0]]);
  await Future<void>.delayed(const Duration(milliseconds: 1150));
  var state = await native.playerSnapshot();
  if (state.status != 'playing' || state.positionMs.toInt() >= 500) {
    throw StateError('Single-track repeat did not wrap');
  }
  await model.pause();
  final paused = (await native.playerSnapshot()).positionMs;
  await Future<void>.delayed(const Duration(milliseconds: 80));
  if ((await native.playerSnapshot()).positionMs != paused) {
    throw StateError('Pause did not freeze position');
  }
  await model.seek(const Duration(milliseconds: 100));
  await model.play();
  await model.stop();
  await Future<void>.delayed(const Duration(milliseconds: 600));
  state = await native.playerSnapshot();
  if (state.status != 'stopped' || state.positionMs != BigInt.zero) {
    throw StateError('Stale prepared audio restarted after stop');
  }
  await model.toggleRepeat();
  await model.clear();
  await model.addFiles(paths);
  await model.pause();
  await model.reorder(1, 3); // Replace the prepared next track: 0, 2, 1.
  await model.next();
  if (model.playback.path != paths[2]) {
    throw StateError('Manual next ignored the edited native queue');
  }
  await model.previous();
  if (model.playback.path != paths[0]) {
    throw StateError('Manual previous ignored native order');
  }
  await model.remove(0);
  if (model.playback.status != 'stopped' || model.currentIndex != -1) {
    throw StateError('Removing the current native track did not stop');
  }
  await model.toggleShuffle();
  await model.play();
  final beforeShuffle = model.playback.path;
  await model.next();
  if (model.playback.path == beforeShuffle || model.currentIndex < 0) {
    throw StateError('Shuffle repeated the current track');
  }
  await model.stop();
  await model.toggleShuffle();
  await model.clear();
  await model.setEqualizer(enabled: false, reset: true);
  report['gaplessPassed'] = true;
  report['queueNavigationPassed'] = true;
  report['nativeSequence'] = seen;
  report['firstObservedPositionsMs'] = positions;
  report['postEqSpectrumObserved'] = spectrumSeen;
  report['measurementScope'] =
      'Real device transport and UI; see native PCM boundary measurement for added silence.';
}
