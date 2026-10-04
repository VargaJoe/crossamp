import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:path/path.dart' as p;
import 'package:flutter/services.dart';
import 'package:cross_amp/services/playlist_codec.dart';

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
    while (
        spectrumClock.elapsedMilliseconds < 1600 && model.currentIndex == 1) {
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
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final noticePanel = session.panels['playlist'];
    if (noticePanel == null ||
        await noticePanel.invokeMethod<bool>('testTapNotice') != true ||
        model.visibleTransitionNotice != null) {
      throw StateError(
          'Rendered live notice click did not dismiss owner state');
    }
    await model.pollNow();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final noticeState = await noticePanel.invokeMethod<Map>('testNoticeState');
    if (noticeState?['visible'] != null ||
        noticeState?['latest'] == null ||
        model.visibleTransitionNotice != null ||
        model.playback.transitionNotice == null) {
      throw StateError(
          'Dismissed notice reappeared or lost fallback telemetry');
    }
    report['transitionNotice'] =
        'actual live fallback, rendered playlist click, '
        'owner/child dismissal and repeated snapshot suppression';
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

    // Exercise the addition policy through the real native queue and device,
    // not just the controller's fake backend. Live HLS cannot finish mid-check.
    final stopped = model.playback;
    await model.addSource(
        MediaSource.remote('$base/tone.mp3', kind: SourceKind.httpMedia),
        mode: SourceAddMode.appendKeepState);
    if (model.playback.status != 'stopped' ||
        model.playback.path != stopped.path ||
        model.playback.positionMs != stopped.positionMs ||
        model.currentIndex != 5) {
      throw StateError('Append changed stopped playback');
    }
    await model.playIndex(5);
    await waitFor((s) => s.positionMs > 700);
    final playing = model.playback;
    await model.addSource(MediaSource.remote('$base/icy'),
        mode: SourceAddMode.appendKeepState);
    if (model.playback.status != 'playing' ||
        model.playback.path != playing.path ||
        model.playback.positionMs < playing.positionMs ||
        model.currentIndex != 5) {
      throw StateError('Append interrupted playing HLS');
    }
    await model.pause();
    final pausedHls = model.playback;
    final importFolder = Directory(p.join(
        Directory.current.path, 'build', 'remote-release-source-import'));
    await importFolder.create(recursive: true);
    await File(local).copy(p.join(importFolder.path, 'a.wav'));
    await File(local).copy(p.join(importFolder.path, 'b.wav'));
    await model.addFolder(importFolder.path,
        mode: SourceAddMode.appendKeepState);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await model.pollNow();
    if (model.playback.status != 'paused' ||
        model.playback.path != pausedHls.path ||
        model.playback.positionMs != pausedHls.positionMs ||
        model.currentIndex != 5) {
      throw StateError('Folder append changed paused HLS');
    }
    final oldCount = model.tracks.length;
    await model.addSource(
        MediaSource.remote('$base/tone.m4a', kind: SourceKind.httpMedia),
        mode: SourceAddMode.appendAndPlay);
    await waitFor((s) => model.currentIndex == oldCount && s.positionMs > 300);
    if (model.tracks.length != oldCount + 1) {
      throw StateError('Append-and-play replaced the queue');
    }
    await model.addFiles([local], mode: SourceAddMode.replaceAndPlay);
    await waitFor((s) => model.currentIndex == 0 && s.positionMs > 200);
    if (model.tracks.length != 1 || model.playback.path != local) {
      throw StateError('Replace-and-play retained old queue items');
    }
    report['localSourceInfo'] = {
      'sampleRate': model.playback.sampleRate,
      'channels': model.playback.channels
    };
    if (model.playback.sampleRate != 44100 || model.playback.channels != 2) {
      throw StateError('Local source information reports the mixer format');
    }
    await model.stop();
    await model.clear();
    await model.addSource(MediaSource.remote('$base/radio'),
        mode: SourceAddMode.appendKeepState);
    if (model.playback.status != 'stopped' || model.currentIndex != -1) {
      throw StateError('Appending to an empty queue started playback');
    }
    // Winamp documents contain locators; only our runtime queue wraps each
    // occurrence with a stable identity so repeated songs navigate separately.
    const codec = PlaylistCodec();
    final entries = [
      for (var i = 0; i < 2; i++)
        TrackItem.fromSource(
            MediaSource.remote('$base/tone.mp3', kind: SourceKind.httpMedia),
            'Árvíztűrő $i',
            6000),
      TrackItem.fromSource(MediaSource.remote('$base/radio'), 'Rádió'),
    ];
    for (final extension in ['m3u', 'm3u8', 'pls']) {
      final path = p.join(importFolder.path, 'winamp.$extension');
      await File(path)
          .writeAsBytes(codec.encode(entries, destinationPath: path));
      final read = await codec.read(File(path));
      if (read.length != 3 ||
          read[0].locator != read[1].locator ||
          !read[2].source.isLive ||
          read[0].title != entries[0].title) {
        throw StateError(
            'Winamp $extension roundtrip lost entries or metadata');
      }
    }
    await model.setTransition(mode: TransitionMode.original);
    await model.importTracks(entries, mode: SourceAddMode.replaceAndPlay);
    await waitFor((s) => s.positionMs > 300 && s.sampleRate != null);
    report['sourceInfo'] = {
      'sampleRate': model.playback.sampleRate,
      'channels': model.playback.channels,
      'bitrateKbps': model.playback.bitrateKbps
    };
    if (model.playback.sampleRate != 48000 ||
        model.playback.channels != 2 ||
        model.playback.bitrateKbps == null) {
      throw StateError(
          'Remote input source information missing or mixer format reported');
    }
    await model.setBalance(-1);
    await model.setEqualizer(enabled: true, preampDb: -3);
    if (model.playback.balance != -1) {
      throw StateError('Balance lost on EQ update');
    }
    await model.setBalance(1);
    if (model.playback.balance != 1) {
      throw StateError('Balance did not reach native bridge');
    }
    await model.setBalance(0);
    final firstOccurrence = model.playback.path;
    await model.next();
    await waitFor((s) => model.currentIndex == 1 && s.positionMs > 200);
    if (model.playback.path == firstOccurrence) {
      throw StateError('Duplicate occurrence did not navigate');
    }
    final retained = model.playback;
    await model.removeIndices([0, 2]);
    if (model.tracks.length != 1 ||
        model.playback.path != retained.path ||
        model.playback.status != 'playing') {
      throw StateError('Batch deletion interrupted retained source');
    }
    await model.stop();
    model.setPlaylistSize(420, 320);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final panel = session.panels['playlist'];
    final bounds = await panel?.invokeMethod<Map>('bounds');
    if (bounds == null || bounds['w'] != 420 || bounds['h'] != 320) {
      throw StateError('Playlist dimensions did not reach native window');
    }
    Future<void> dragPlaylist(double dx, double dy, double width, double height,
        double logicalWidth, double logicalHeight) async {
      final result = await panel!
          .invokeMethod<Map>('testResizeGesture', {'dx': dx, 'dy': dy});
      if (result?['width'] != width ||
          result?['height'] != height ||
          model.playlistWidth != logicalWidth ||
          model.playlistHeight != logicalHeight) {
        throw StateError('Rendered playlist drag failed: $result, '
            '${model.playlistWidth} x ${model.playlistHeight}');
      }
      await model.save();
      final saved = jsonDecode(await File(p.join(
              const String.fromEnvironment('CROSSAMP_TEST_SUPPORT'),
              'player.json'))
          .readAsString()) as Map;
      if (saved['playlistWidth'] != logicalWidth ||
          saved['playlistHeight'] != logicalHeight) {
        throw StateError('Dragged playlist geometry was not persisted');
      }
    }

    model.reportError(
        'Resize regression: an error banner must leave the grip usable');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await dragPlaylist(90, 60, 510, 380, 510, 380);
    model.dismissError();
    model.setScale(2);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await dragPlaylist(-100, -80, 920, 680, 460, 340);
    await dragPlaylist(-2000, -2000, 550, 232, 275, 116);
    report['playlistDrag'] = 'rendered mouse events, native size and saved '
        'geometry: 1x growth, 2x shrink and minimum clamp';
    model.setScale(1);
    model.setPlaylistSize(420, 320);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final ownership = await const MethodChannel('crossamp/lifecycle')
        .invokeMapMethod<String, dynamic>('ownedWindowInfo');
    if (ownership == null || (ownership['visible'] as int) < 1) {
      throw StateError('Auxiliary window is not owned by main');
    }
    report['ownedWindows'] = ownership;
    // Create EQ while a dialog is opening: late child startup must stay hidden
    // and use the retained main frame, rather than the expanded dialog bounds.
    model.setPanel('equalizer', true);
    await session.withReadableDialog(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
      final hidden = await const MethodChannel('crossamp/lifecycle')
          .invokeMapMethod<String, dynamic>('ownedWindowInfo');
      report['ownedWindowsDuringDialog'] = hidden;
      if (hidden?['visible'] != 0) {
        throw StateError('Owned panels cover readable dialog');
      }
    });
    final restored = await const MethodChannel('crossamp/lifecycle')
        .invokeMapMethod<String, dynamic>('ownedWindowInfo');
    report['ownedWindowsAfterDialog'] = restored;
    if (restored == null ||
        restored['visible'] != restored['total'] ||
        (restored['visible'] as int) < 2) {
      throw StateError('Readable dialog lost auxiliary windows');
    }
    model.setPanel('equalizer', false);
    report['passed'] = true;
    report['checks'] = [
      'mixed local/HTTP/live queue',
      'finite seek',
      'remote EQ/spectrum',
      'live pause/play/previous/next/stop',
      'stalled stop',
      '404 error then next HLS',
      'live Original fallback',
      'live transition notice rendered click and shared dismissal',
      'append preserves playing, paused, stopped and empty queue',
      'folder append preserves paused live playback',
      'append-and-play selects the new source',
      'replace-and-play replaces the queue',
      'Winamp M3U/M3U8/PLS Unicode roundtrip',
      'duplicate occurrence playback and next',
      'native balance and genuine input source information',
      'batch deletion preserves active source',
      'rendered playlist grip mouse drag, 1x/2x native size and persistence',
      'native playlist width/height and owned window group'
    ];
  } catch (error, stack) {
    report['error'] = '$error';
    report['stack'] = '$stack';
  }
  await File(output).writeAsString(jsonEncode(report), flush: true);
  await session.closeAll();
}
