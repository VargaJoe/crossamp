import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:cross_amp/ui/karaoke/karaoke_page.dart';
import 'package:flutter/material.dart';

import 'media_library_smoke.dart' show requireLibrarySmokeProfile;

/// Task-owned Android emulator smoke. A host runner sends real system Back
/// events only after observing the two explicit report checkpoints.
Future<void> main(List<String> arguments) async {
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  const fixtures = String.fromEnvironment('CROSSAMP_LIBRARY_FIXTURE');
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  const root = '/data/user/0/app.crossamp.player/files/karaoke-k1-smoke';
  if (!Platform.isAndroid ||
      support != '$root/profile' ||
      fixtures != '$root/fixtures' ||
      output != '$root/report.json') {
    throw StateError(
        'Android karaoke smoke requires its exact isolated paths.');
  }
  await requireLibrarySmokeProfile(support, fixtures,
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'), child: false);
  await app.main(arguments);
  final session = app.activeSession!, player = session.owner!;
  final report = <String, dynamic>{
    'platform': 'Android emulator, API 33, x86_64',
    'muted': true,
    'physicalDeviceQualified': false,
    'speakerLatencyQualified': false,
    'measurement': 'Flutter post-frame cue submission correlated with the '
        'same native consumed-source PCM owner; excludes raster, display, '
        'speaker and physical-device acceptance',
  };
  void require(bool value, String message) {
    if (!value) throw StateError(message);
  }

  Future<void> until(bool Function() done,
      {String label = 'runtime condition', int seconds = 20}) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed.inSeconds < seconds) {
      await player.pollNow();
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('$label timed out: ${player.playback.toJson()}');
  }

  Future<void> checkpoint(String phase) async {
    report['phase'] = phase;
    await File('$output.tmp').writeAsString(jsonEncode(report), flush: true);
    await File('$output.tmp').rename(output);
  }

  List<Element> elements() {
    final result = <Element>[];
    void visit(Element element) {
      result.add(element);
      element.visitChildren(visit);
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) visit(root);
    return result;
  }

  bool pageOpen() => elements().any((e) => e.widget is KaraokePage);
  bool fullscreenActive() => elements()
      .map((e) => e.widget)
      .whereType<KaraokeContent>()
      .any((surface) => surface.fullscreen);
  IconButton? fullscreenButton(String label) => elements()
      .map((e) => e.widget)
      .whereType<IconButton>()
      .where((w) => w.tooltip == label)
      .firstOrNull;
  String? currentLyric() => elements()
      .map((e) => e.widget)
      .whereType<Text>()
      .where((w) => w.key == const ValueKey('karaoke-current'))
      .firstOrNull
      ?.data;

  try {
    await until(
        () => session.data.isNotEmpty && session.onShowMobileAuxiliary != null);
    await player.setVolume(0);
    final recording = '$fixtures/reference.wav';
    await player.addFiles([recording], autoplay: false);
    require(player.tracks.length == 1, 'Fixture queue unavailable');
    final occurrence = player.tracks.single.path;
    final repository = KaraokeRepository(Directory('$support/karaoke'));
    final imported = await repository.importLyrics(recording,
        await File('$fixtures/reference.lrc').readAsBytes(), 'reference.lrc');
    require(player.playback.status != 'playing', 'Import started playback');
    await repository.setDelay(imported.recordingId, 150);
    require(
        (await KaraokeRepository(Directory('$support/karaoke'))
                    .lookup(recording))
                ?.delayMs ==
            150,
        'Offline repository restart lost per-song correction');
    await repository.setDelay(imported.recordingId, 0);
    report.addAll({'importNoAutoplay': true, 'offlineCorrectionRestart': true});

    // This future resolves only after the mobile route is popped.
    final pageLifetime = session.command('karaoke');
    await until(pageOpen, label: 'shared karaoke route');
    await session.karaokeAction('chooseTrack', {'id': occurrence});
    await until(() => session.karaokeSnapshot['song'] != null,
        label: 'imported song association');
    await player.setTransition(mode: TransitionMode.beatSync);
    await session.karaokeAction('start', {});
    await until(() => player.playback.positionMs > 300,
        label: 'explicit native start');
    require(
        player.karaokeActive &&
            player.playback.transitionMode == 'original' &&
            player.transitionMode == TransitionMode.beatSync,
        'Karaoke transition override lost normal preference');
    var peak = 0.0;
    for (var i = 0; i < 30 && peak <= .0001; i++) {
      for (final band in await native.visualizerGetBands()) {
        if (band > peak) peak = band;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    require(peak > .0001, 'Native consumed PCM spectrum unavailable');
    report['pcmPeak'] = peak;

    // Reach and invoke the actual rendered fullscreen button, without private
    // widget-state access or an alternate route implementation.
    for (var i = 0;
        fullscreenButton('Enter fullscreen') == null && i < 10;
        i++) {
      for (final element in elements()) {
        if (element is StatefulElement && element.state is ScrollableState) {
          final state = element.state as ScrollableState;
          if (state.position.hasContentDimensions) {
            state.position.jumpTo(state.position.maxScrollExtent);
          }
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final enter = fullscreenButton('Enter fullscreen');
    require(enter?.onPressed != null, 'Rendered fullscreen button unavailable');
    enter!.onPressed!();
    await until(() => fullscreenButton('Exit fullscreen') != null,
        label: 'landscape fullscreen');
    await until(
        () =>
            session.karaokePresentations.length >= 5 &&
            currentLyric()?.startsWith('Reference cue ') == true,
        label: 'native-correlated rendered cues');
    report['fullscreenRendered'] = true;

    await session.karaokeAction('playPause', {});
    await until(() => player.playback.status == 'paused', label: 'pause');
    final pausedPosition = player.playback.positionMs;
    final pausedLyric = currentLyric();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await player.pollNow();
    require(
        player.playback.positionMs == pausedPosition &&
            currentLyric() == pausedLyric,
        'Pause moved source clock or lyric');
    final beforeSeek = player.playback.sourceGeneration;
    await session.karaokeAction('seek', {'positionMs': 6000});
    await until(() => currentLyric() == 'Reference cue 12', label: 'seek cue');
    require(player.playback.sourceGeneration != beforeSeek,
        'Seek retained stale source generation');
    await session.karaokeAction('delay', {'value': 500});
    await until(() => currentLyric() == 'Reference cue 11',
        label: 'positive song delay');
    require(
        (await KaraokeRepository(Directory('$support/karaoke'))
                    .lookup(recording))
                ?.delayMs ==
            500,
        'Runtime song correction was not durable');
    await session.karaokeAction('displayDelay', {'value': 500});
    await until(() => currentLyric() == 'Reference cue 10',
        label: 'separate display calibration');
    await session.karaokeAction('delay', {'value': 0});
    await session.karaokeAction('displayDelay', {'value': 0});
    await until(() => currentLyric() == 'Reference cue 12');
    await session.karaokeAction('stop', {});
    require(player.playback.status == 'stopped', 'Stop did not stop owner');
    final stoppedGeneration = player.playback.sourceGeneration;
    await session.karaokeAction('start', {});
    await until(
        () =>
            player.playback.status == 'playing' &&
            player.playback.positionMs > 300 &&
            currentLyric()?.startsWith('Reference cue ') == true,
        label: 'explicit replay');
    require(player.playback.sourceGeneration != stoppedGeneration,
        'Replay retained stopped source generation');
    report.addAll({
      'pauseFreeze': true,
      'seekGeneration': true,
      'positiveSongDelay': true,
      'separateDisplayCalibration': true,
      'stopReplayGeneration': true,
      'presentations': session.karaokePresentations,
      'sourcePositionMs': player.playback.positionMs,
      'renderedLyric': currentLyric(),
    });
    await checkpoint('await-fullscreen-back');
    await until(() => !fullscreenActive(),
        label: 'first host Android system Back', seconds: 90);
    require(pageOpen() && player.karaokeActive,
        'First system Back closed route or exited karaoke');
    report['systemBackLeavesFullscreenOnly'] = true;
    await checkpoint('await-page-back');
    await until(() => !pageOpen() && !player.karaokeActive,
        label: 'second host Android system Back', seconds: 90);
    await pageLifetime;
    require(
        player.playback.status == 'paused' &&
            player.playback.transitionMode == 'beatSync',
        'Page Back did not pause and restore latest normal transition');
    report.addAll({
      'systemBackReturnsPlayer': true,
      'exitPaused': true,
      'normalTransitionRestored': true,
      'passed': true,
      'finalPlayback': player.playback.toJson(),
    });
    await checkpoint('complete');
  } catch (error, stack) {
    await player.pause();
    report.addAll({
      'passed': false,
      'error': '$error',
      'stack': '$stack',
      'playback': player.playback.toJson(),
      'systemLogs': session.systemLog.entries,
    });
    await checkpoint('failed');
  }
}
