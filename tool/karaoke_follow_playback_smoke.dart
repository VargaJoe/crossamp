import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;

import 'media_library_smoke.dart' show requireLibrarySmokeProfile;

/// Muted real-owner/independent-window integration. Creates only owned fixtures
/// in the explicitly isolated directory; refuses existing profile/fixture data.
Future<void> main(List<String> arguments) async {
  final child = arguments.isNotEmpty && arguments.first == 'multi_window';
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  const fixtures = String.fromEnvironment('CROSSAMP_LIBRARY_FIXTURE');
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  await requireLibrarySmokeProfile(support, fixtures,
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'), child: child);
  await app.main(arguments);
  if (child) return;
  final session = app.activeSession!, player = session.owner!;
  final report = <String, dynamic>{
    'muted': true,
    'realNativeAudioOwner': true,
    'physicalListeningQualified': false,
  };
  void require(bool value, String message) {
    if (!value) throw StateError(message);
  }

  Future<void> until(bool Function() done, {int seconds = 20}) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < Duration(seconds: seconds)) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('Stage condition timed out: ${player.playback.path}; '
        '${session.karaokeStageSnapshot}');
  }

  Future<void> capture(String panel, String name) async {
    final window = session.panels[panel];
    require(window != null, '$panel window unavailable');
    final bytes = await window!.invokeMethod<List>('capture');
    await File('${File(output).parent.path}/$name.png')
        .writeAsBytes(bytes!.cast<int>(), flush: true);
  }

  try {
    await File(output).parent.create(recursive: true);
    await Directory(fixtures).create(recursive: true);
    await player.setVolume(0);
    final paths = [for (var i = 0; i < 3; i++) '$fixtures/song-$i.wav'];
    for (var i = 0; i < paths.length; i++) {
      require(!await File(paths[i]).exists(), 'Refusing existing fixture');
      await File(paths[i]).writeAsBytes(_wave(220 + i * 110));
    }
    await player.addFiles(paths, autoplay: false);
    final repository = KaraokeRepository(Directory('$support/karaoke'));
    for (var i = 0; i < 2; i++) {
      await repository.importLyrics(
          paths[i],
          utf8.encode([
            '[ti:Generated song ${i + 1}]',
            for (var second = 0; second < 30; second++)
              '[00:${second.toString().padLeft(2, '0')}.00]'
                  'Song ${i + 1} · lyric ${second + 1}',
          ].join('\n')),
          'owned-$i.lrc');
    }
    await player.setTransition(mode: TransitionMode.beatSync);
    await session.showAuxiliary('karaokeStage');
    require(player.playback.status != 'playing', 'Opening stage started music');
    await session.command('play');
    await until(() =>
        player.karaokeActive &&
        session.karaokeStageSnapshot['song'] != null &&
        session.karaokeStageSnapshot['busy'] == false);
    require(session.karaokeStageSnapshot['selectedId'] == player.tracks[0].path,
        'Ordinary main Play did not choose the active song');
    report['mainPlayAutoLyrics'] = true;
    var peak = 0.0;
    for (var attempt = 0; attempt < 10 && peak < .0001; attempt++) {
      for (final band in await native.visualizerGetBands()) {
        peak = math.max(peak, band);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    require(peak > .0001, 'No actual decoded PCM');
    report['decodedPcmPeak'] = peak;

    await session.showAuxiliary('karaoke');
    await session.karaokeAction('chooseTrack', {'id': player.tracks[1].path});
    require(
        session.karaokeSnapshot['selectedId'] == player.tracks[1].path &&
            session.karaokeStageSnapshot['selectedId'] == player.tracks[0].path,
        'Preparation selection replaced live stage');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await session.panels['karaoke']!
        .invokeMethod('testAuxiliaryBounds', {'width': 900, 'height': 620});
    await session.panels['karaokeStage']!
        .invokeMethod('testAuxiliaryBounds', {'width': 760, 'height': 500});
    await capture('karaoke', 'settings-detached');
    await capture('karaokeStage', 'stage-song-one');
    report['independentPreparation'] = true;

    await session.command('seek', {'ms': player.playback.durationMs - 800});
    await until(() =>
        player.playback.path == player.tracks[1].path &&
        session.karaokeStageSnapshot['song'] != null &&
        session.karaokeStageSnapshot['busy'] == false);
    report['naturalEofFollowsNext'] = true;
    await session.karaokeAction('chooseTrack', {'id': player.tracks[0].path});
    require(session.karaokeStageSnapshot['selectedId'] == player.tracks[1].path,
        'Preparing previous song changed stage after natural Next');
    await session.command('pause');
    final paused = player.playback.positionMs;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await player.pollNow();
    require(player.playback.positionMs == paused, 'Pause advanced the source');
    await session.command('play');
    await until(() => player.playback.positionMs > paused + 100);
    report['mainPauseResume'] = true;

    await session.command('next');
    await until(() =>
        player.playback.path == player.tracks[2].path &&
        session.karaokeStageSnapshot['busy'] == false);
    require(
        player.playback.status == 'playing' &&
            !player.karaokeActive &&
            session.karaokeStageSnapshot['song'] == null &&
            session.karaokeStageSnapshot['error'] == null &&
            session.karaokeStageSnapshot['fallback'] ==
                'No lyrics for this song',
        'Missing lyric did not keep ordinary music with a calm stage');
    await capture('karaokeStage', 'stage-no-lyrics');
    report['missingLyricsKeepsMusic'] = true;

    await session.command('playIndex', {'index': 0});
    await until(() =>
        player.karaokeActive && session.karaokeStageSnapshot['song'] != null);
    await session.karaokeAction('attachStage', {});
    require(player.playback.status == 'playing' && player.karaokeActive,
        'Reattaching stage disturbed music');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await capture('karaoke', 'settings-live-preview');
    await session.command('hide', {'panel': 'karaoke'});
    require(
        !player.karaokeActive &&
            player.playback.status == 'playing' &&
            player.playback.transitionMode == 'beatSync',
        'Closing last stage did not preserve ordinary playback');
    final generation = player.playback.sourceGeneration;
    await session.showAuxiliary('karaokeStage');
    await until(() => player.karaokeActive);
    require(
        player.playback.sourceGeneration == generation &&
            player.playback.status == 'playing',
        'Reopen reloaded or paused music');
    report['closeReattachReopenPreservesPlayback'] = true;
    final stage = session.panels['karaokeStage']!;
    final fullscreen = await stage.invokeMethod<Map>('testKaraokeFullscreen');
    require(fullscreen?['fullscreen'] == true, 'Stage fullscreen failed');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await capture('karaokeStage', 'stage-fullscreen');
    if (const bool.fromEnvironment('CROSSAMP_STAGE_UI_PROOF')) {
      // The external Windows UI driver operates the actual stage buttons.
      // No synthetic transport callback or additional production RPC is used.
      final sourceGeneration = player.playback.sourceGeneration;
      report['phase'] = 'waiting-for-stage-pause';
      await File(output).writeAsString(jsonEncode(report), flush: true);
      await until(() => player.playback.status == 'paused', seconds: 60);
      report['phase'] = 'waiting-for-stage-resume';
      await File(output).writeAsString(jsonEncode(report), flush: true);
      await until(() => player.playback.status == 'playing', seconds: 60);
      require(player.playback.sourceGeneration == sourceGeneration,
          'Stage UI controls replaced the native audio source');
      report['stageUiPauseResume'] = true;
      await capture('karaokeStage', 'stage-fullscreen-controls');
      report['phase'] = 'waiting-for-stage-next';
      await File(output).writeAsString(jsonEncode(report), flush: true);
      await until(
          () =>
              player.playback.path == player.tracks[1].path &&
              player.playback.status == 'playing' &&
              session.karaokeStageSnapshot['song'] != null &&
              session.karaokeStageSnapshot['busy'] == false,
          seconds: 60);
      report['stageUiNext'] = true;
      report['phase'] = 'waiting-for-stage-previous';
      await File(output).writeAsString(jsonEncode(report), flush: true);
      await until(
          () =>
              player.playback.path == player.tracks[0].path &&
              player.playback.status == 'playing' &&
              session.karaokeStageSnapshot['song'] != null &&
              session.karaokeStageSnapshot['busy'] == false,
          seconds: 60);
      report['stageUiPrevious'] = true;
      report.remove('phase');
    }
    final windowed = await stage.invokeMethod<Map>('testKaraokeFullscreen');
    require(windowed?['fullscreen'] == false, 'Fullscreen exit failed');
    report['fullscreenEnterExit'] = true;
    report['paintedCueCount'] = session.karaokePresentations.length;
    require(session.karaokePresentations.isNotEmpty,
        'Independent stage did not report any actual painted lyric group');
    report['passed'] = true;
  } catch (error, stack) {
    report.addAll({'passed': false, 'error': '$error', 'stack': '$stack'});
  }
  await File(output).writeAsString(jsonEncode(report), flush: true);
  await session.closeAll();
}

Uint8List _wave(int frequency) {
  const rate = 8000, frames = rate * 120;
  final data = ByteData(44 + frames * 2);
  void tag(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      data.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, data.lengthInBytes - 8, Endian.little);
  tag(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < frames; i++) {
    data.setInt16(
        44 + i * 2,
        (2500 * math.sin(2 * math.pi * frequency * i / rate)).round(),
        Endian.little);
  }
  return data.buffer.asUint8List();
}
