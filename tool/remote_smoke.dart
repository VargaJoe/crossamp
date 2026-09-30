import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:path/path.dart' as p;

/// Muted production Windows AOT/bridge/device smoke, with a fixture server.
Future<void> main(List<String> arguments) async {
  await app.main(arguments);
  if (arguments.isNotEmpty && arguments.first == 'multi_window') return;
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  const base = String.fromEnvironment('CROSSAMP_FIXTURE_URL',
      defaultValue: 'http://127.0.0.1:18765');
  final report = <String, dynamic>{};
  final session = app.activeSession!;
  final model = session.owner!;
  Future<void> waitFor(bool Function(Playback) predicate) async {
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < 16000) {
      await model.pollNow();
      if (predicate(model.playback)) return;
      if (model.playback.error != null) throw StateError(model.playback.error!);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    throw StateError('Remote playback timed out: ${model.playback.toJson()}');
  }

  try {
    for (var i = 0; i < 100 && session.data.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await model.clear();
    await model.setVolume(0);
    await model.setEqualizer(enabled: true, preampDb: -3, band: 4, gain: 2);
    await model.setTransition(mode: TransitionMode.beatSync, durationMs: 1000);
    if (model.repeat) await model.toggleRepeat();
    if (model.shuffle) await model.toggleShuffle();
    final local = p.join(Directory.current.path, 'native', 'audio_engine',
        'tests', 'fixtures', 'tone.wav');
    await model.addFiles([local], autoplay: false);
    await model.addSource(
        MediaSource.remote('$base/extensionless', kind: SourceKind.httpMedia),
        autoplay: false);
    await model.addSource(MediaSource.remote('$base/radio'), autoplay: false);
    await model.playIndex(0);
    await waitFor((s) => model.currentIndex == 1 && s.positionMs > 300);
    if (model.playback.durationMs < 5500) {
      throw StateError('Finite duration missing');
    }
    await model.seek(const Duration(seconds: 3));
    await waitFor((s) => s.positionMs > 3200);
    report['finiteSeekMs'] = model.playback.positionMs;
    // The visible analyzer also consumes the single-frame FFT mailbox. Wait
    // for a real frame instead of requiring our first poll to win that race.
    final spectrumClock = Stopwatch()..start();
    var heardFinitePcm = false;
    while (spectrumClock.elapsedMilliseconds < 1600 && model.currentIndex == 1) {
      final bands = await native.visualizerGetBands();
      if (bands.any((v) => v > 0.01)) {
        heardFinitePcm = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 17));
      await model.pollNow();
    }
    report['spectrumWaitMs'] = spectrumClock.elapsedMilliseconds;
    if (!heardFinitePcm) {
      throw StateError('Remote PCM did not reach EQ/spectrum');
    }
    await model.next();
    await waitFor((s) => model.currentIndex == 2 && s.positionMs > 500);
    if (model.playback.durationMs != 0 ||
        model.playback.transitionNotice?.contains('Original') != true) {
      throw StateError('Live duration/transition fallback wrong');
    }
    await model.pause();
    final paused = model.playback.positionMs;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await model.pollNow();
    if (model.playback.status != 'paused' ||
        model.playback.positionMs != paused) {
      throw StateError('Live pause clock moved');
    }
    await model.play();
    await model.previous();
    await waitFor((s) => model.currentIndex == 1 && s.positionMs > 200);
    await model.stop();
    if (model.playback.status != 'stopped') throw StateError('Stop failed');
    await model.addSource(MediaSource.remote('$base/stall'));
    final clock = Stopwatch()..start();
    await model.stop();
    report['stalledStopMs'] = clock.elapsedMilliseconds;
    if (clock.elapsedMilliseconds > 1000) throw StateError('Stall blocks Stop');
    await model.addSource(MediaSource.remote('$base/missing'));
    await waitFor((s) => s.error != null);
    report['networkError'] = model.playback.error;
    await model.addSource(MediaSource.remote('$base/live.m3u8'),
        autoplay: false);
    await model.next();
    await waitFor((s) => model.currentIndex == 5 && s.positionMs > 1200);
    await model.stop();
    report['passed'] = true;
    report['checks'] = [
      'mixed local/HTTP/live queue',
      'finite seek',
      'remote EQ/spectrum',
      'live pause/play/previous/next/stop',
      'stalled stop',
      '404 error then next HLS',
      'live Original fallback'
    ];
  } catch (error, stack) {
    report['error'] = '$error';
    report['stack'] = '$stack';
  }
  await File(output).writeAsString(jsonEncode(report), flush: true);
  await session.closeAll();
}
