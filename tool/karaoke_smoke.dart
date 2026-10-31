import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'media_library_smoke.dart' show requireLibrarySmokeProfile;

/// Early submission is bounded by the mapped source interval. Late submission
/// is also bounded by the separate native snapshot taken after post-frame IPC.
/// The latter prevents slow current-frame paint from creating false acceptance.
double presentationErrorUpper(Map<String, dynamic> event) {
  final cue = (event['cueTimeMs'] as num).toDouble();
  final position = ((event['submissionSourcePositionMs'] ??
          event['sourcePositionMs']) as num)
      .toDouble();
  final mapped = math.max((position - cue).abs(),
          ((event['sourcePositionMs'] as num).toDouble() - cue).abs()) +
      (event['anchorUncertaintyMs'] as num).toDouble() +
      (event['frameClockUncertaintyMs'] as num).toDouble();
  final receiptLate =
      math.max(0.0, (event['nativePositionMs'] as num).toDouble() - cue);
  return math.max(mapped, receiptLate);
}

/// Test-only muted real-output/real-stage soak. Refuses existing user profiles.
Future<void> main(List<String> arguments) async {
  final child = arguments.isNotEmpty && arguments.first == 'multi_window';
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  const fixtures = String.fromEnvironment('CROSSAMP_LIBRARY_FIXTURE');
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  const short = bool.fromEnvironment('CROSSAMP_KARAOKE_SHORT');
  await requireLibrarySmokeProfile(support, fixtures,
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'), child: child);
  await app.main(arguments);
  if (child) return;
  final session = app.activeSession!, player = session.owner!;
  final report = <String, dynamic>{
    'source': 'native consumed original-source PCM',
    'muted': true,
    'speakerLatencyQualified': false,
    'measurement':
        'Actual Flutter frame cue submission versus mapped native source; absolute estimate plus native/RPC/IPC/frame uncertainty. Post-frame native receipt offsets retained separately. Excludes raster/photons/speaker latency.'
  };
  void require(bool value, String message) {
    if (!value) throw StateError(message);
  }

  Future<void> until(bool Function() done, [int seconds = 20]) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed.inSeconds < seconds) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('Karaoke runtime condition timed out: ${player.toJson()}');
  }

  Future<void> checkpoint() async {
    final rolling = session.karaokePresentations
        .where((event) =>
            event['anchorUncertaintyMs'] is num &&
            event['frameClockUncertaintyMs'] is num &&
            (event['cueTimeMs'] as num) > 1000)
        .toList();
    if (rolling.length >= 5) {
      final upper = rolling.map(presentationErrorUpper).toList()..sort();
      final receipt = rolling
          .map((event) =>
              ((event['nativePositionMs'] as num) - (event['cueTimeMs'] as num))
                  .abs())
          .toList()
        ..sort();
      report.addAll({
        'rollingP95UpperMs': upper[(upper.length * .95).floor()],
        'rollingP95NativeReceiptOffsetMs':
            receipt[(receipt.length * .95).floor()],
        'rollingSampleCount': rolling.length,
        'rollingDuplicateCuePaints':
            rolling.length - rolling.map((e) => e['cueTimeMs']).toSet().length
      });
    }
    await File(output).parent.create(recursive: true);
    await File('$output.tmp').writeAsString(jsonEncode(report), flush: true);
    await File('$output.tmp').rename(output);
  }

  try {
    await until(() => session.data.isNotEmpty);
    await player.setVolume(0);
    final recording = '$fixtures/reference.wav';
    await player.addFiles([recording], autoplay: false);
    require(player.tracks.length == 1, 'Fixture queue unavailable');
    final repository = KaraokeRepository(Directory('$support/karaoke'));
    final song = await repository.importLyrics(recording,
        await File('$fixtures/reference.lrc').readAsBytes(), 'reference.lrc');
    require(player.playback.status != 'playing', 'Import started audio');
    await repository.setDelay(song.recordingId, 150);
    require(
        (await KaraokeRepository(Directory('$support/karaoke'))
                    .lookup(recording))
                ?.delayMs ==
            150,
        'Offline correction restart failed');
    await repository.setDelay(song.recordingId, 0);
    await session.showAuxiliary('karaoke');
    await session.showAuxiliary('karaokeStage');
    // Keep the measured current/adjacent lines inside a known visible viewport.
    await Future<void>.delayed(const Duration(seconds: 2));
    await session.panels['karaokeStage']!
        .invokeMethod('testAuxiliaryBounds', {'width': 1000, 'height': 620});
    await player.setTransition(mode: TransitionMode.beatSync);
    await session.karaokeAction('start', {});
    await until(() => player.playback.positionMs > 400);
    require(
        player.playback.transitionMode == 'original' &&
            player.transitionMode == TransitionMode.beatSync,
        'Session override lost');
    var pcmPeak = 0.0;
    for (var i = 0; i < 10; i++) {
      for (final band in await native.visualizerGetBands()) {
        if (band > pcmPeak) pcmPeak = band;
      }
      if (pcmPeak > .0001) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    require(pcmPeak > .0001, 'Real decoded PCM unavailable');
    await player.pause();
    final paused = player.playback.positionMs;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await player.pollNow();
    require(player.playback.positionMs == paused, 'Pause source clock moved');
    await player.seek(const Duration(seconds: 2));
    await player.play();
    await until(() => session.karaokePresentations.length > 3);
    await player.stop();
    session.karaokePresentations.clear();
    await session.karaokeAction('start', {});
    final generation = player.playback.sourceGeneration;
    final watch = Stopwatch()..start();
    report.addAll({
      'phase': short ? 'short-window-smoke' : '20-minute-soak',
      'pcmPeak': pcmPeak,
      'pauseSeekStopPassed': true,
      'importNoAutoplay': true,
      'offlineCorrectionRestart': true,
      'generation': generation
    });
    await checkpoint();
    while (player.playback.positionMs < (short ? 6000 : 1201000)) {
      await Future<void>.delayed(const Duration(seconds: 5));
      require(
          watch.elapsed < const Duration(minutes: 23), 'Source soak stalled');
      require(player.playback.status == 'playing' && player.error == null,
          'Playback ended or failed during soak: ${player.error}');
      report.addAll({
        'sourcePositionMs': player.playback.positionMs,
        'elapsedMs': watch.elapsedMilliseconds,
        'presentationCount': session.karaokePresentations.length
      });
      await checkpoint();
    }
    final samples = session.karaokePresentations
        .where((event) =>
            event['generation'] == generation &&
            event['nativeGeneration'] == generation &&
            event['nativeStatus'] == 'playing' &&
            event['nativeAdvancing'] == true &&
            (event['cueTimeMs'] as num) > 1000)
        .toList();
    final errors = samples.map(presentationErrorUpper).toList()..sort();
    require(errors.length >= (short ? 5 : 2000),
        'Insufficient actual painted cue samples');
    final p95 = errors[(errors.length * .95).floor()];
    final receiptOffsets = samples
        .map((event) =>
            ((event['nativePositionMs'] as num) - (event['cueTimeMs'] as num))
                .abs()
                .toDouble())
        .toList()
      ..sort();
    final expectedCues = (player.playback.positionMs ~/ 500) - 2;
    final uniqueCues =
        samples.map((event) => event['cueTimeMs']).toSet().length;
    final coverage = uniqueCues / expectedCues;
    double mean(List<Map<String, dynamic>> part) =>
        part
            .map((event) =>
                (event['sourcePositionMs'] as num) -
                (event['cueTimeMs'] as num))
            .reduce((a, b) => a + b) /
        part.length;
    final batch = samples.length < 200 ? samples.length : 200;
    final firstMean = mean(samples.take(batch).toList());
    final lastMean = mean(samples.skip(samples.length - batch).toList());
    report.addAll({
      'p95PresentationErrorMs': p95,
      'presentationMetric':
          'Conservative mapped-source/frame error upper bound',
      'p95PostFrameNativeReceiptOffsetMs':
          receiptOffsets[(receiptOffsets.length * .95).floor()],
      'cueCoverage': coverage,
      'uniqueCues': uniqueCues,
      'expectedCues': expectedCues,
      'duplicateCuePaints': samples.length - uniqueCues,
      'maxPresentationErrorMs': errors.last,
      'sampleCount': samples.length,
      'first200MeanErrorMs': firstMean,
      'last200MeanErrorMs': lastMean,
      'meanDriftMs': lastMean - firstMean,
      'samples': samples
    });
    require(coverage >= .95, 'Insufficient rendered cue coverage');
    if (!short) {
      require(p95 <= 100, 'Mapped source/frame presentation p95 exceeds100ms');
    }
    require(
        (lastMean - firstMean).abs() <= 50, 'Accumulating presentation drift');
    final stage = session.panels['karaokeStage'];
    require(stage != null, 'Independent stage engine unavailable');
    await stage!
        .invokeMethod('testAuxiliaryBounds', {'width': 1000, 'height': 620});
    final info = await stage.invokeMethod('surfaceInfo');
    report['stageSurface'] = info;
    final displays = await session.karaokeDisplays();
    require(displays.isNotEmpty, 'Native monitor enumeration unavailable');
    await session.moveKaraokeStage(displays.first['id'] as String);
    report['displays'] = displays;
    final fullscreen = await stage.invokeMethod<Map>('testKaraokeFullscreen');
    require(
        fullscreen?['fullscreen'] == true, 'Native stage fullscreen failed');
    require(
        fullscreen?['width'] == fullscreen?['monitorWidth'] &&
            fullscreen?['height'] == fullscreen?['monitorHeight'],
        'Stage window does not cover the selected monitor');
    report['fullscreenBounds'] = fullscreen;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final image = await stage.invokeMethod('capture');
    await File('${File(output).parent.path}/stage-fullscreen.png')
        .writeAsBytes((image as List).cast<int>(), flush: true);
    final windowed = await stage.invokeMethod<Map>('testKaraokeFullscreen');
    report['windowedBounds'] = windowed;
    require(windowed?['fullscreen'] == false, 'Stage fullscreen exit failed');
    report['fullscreenEnterExit'] = true;
    await player.exitKaraoke();
    require(
        player.playback.status == 'paused' &&
            player.playback.transitionMode == 'beatSync',
        'Exit preference restore failed');
    report.addAll({'passed': true, 'phase': 'complete'});
  } catch (error, stack) {
    report.addAll({
      'passed': false,
      'phase': 'failed',
      'error': '$error',
      'stack': '$stack'
    });
    report['systemLogs'] = session.systemLog.entries;
  }
  await checkpoint();
  await session.closeAll();
}
