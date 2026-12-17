import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:flutter/widgets.dart';
import 'media_library_smoke.dart' show requireLibrarySmokeProfile;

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
  final report = <String, dynamic>{};
  Future<void> until(bool Function() done) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 15)) {
      await player.pollNow();
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('System smoke condition timed out: ${player.toJson()}');
  }

  void require(bool value, String description) {
    if (!value) throw StateError(description);
  }

  Future<void> request(String stage) async {
    final target = File('${File(output).parent.path}/request.json');
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(jsonEncode({'stage': stage}), flush: true);
    await temp.rename(target.path);
  }

  Future<void> route(String op, String type) async {
    final opened = session.command(op);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    NavigatorState? navigator;
    bool found = false;
    void visit(Element element) {
      if (element is StatefulElement && element.state is NavigatorState) {
        navigator ??= element.state as NavigatorState;
      }
      if (element.widget.runtimeType.toString() == type) found = true;
      element.visitChildren(visit);
    }

    visit(WidgetsBinding.instance.rootElement!);
    require(found && navigator != null, '$type route did not open');
    navigator!.pop();
    await opened.timeout(const Duration(seconds: 5));
  }

  try {
    await until(
        () => session.data.isNotEmpty && session.systemControls != null);
    await player.setVolume(0);
    final library = await session.ensureMediaLibrary();
    await library.addSource(
        locator: fixtures, name: 'System fixture', android: false);
    final track = library.tracks.single;
    await session.queueLibraryTracks(
        [track.id, track.id, track.id], SourceAddMode.replaceAndPlay);
    await player.seek(const Duration(seconds: 2));
    await player.pause();
    final playingPath = player.playback.path;
    await session.queueLibraryTracks([track.id], SourceAddMode.playNext);
    require(
        player.tracks.length == 4 &&
            player.tracks.map((t) => t.queueId).toSet().length == 4,
        'Queue occurrence import failed');
    require(player.tracks.every((t) => t.libraryId == track.id),
        'Queue library identity lost');
    require(
        player.playback.path == playingPath &&
            player.playback.status == 'paused',
        'Play next changed transport');
    final moved = player.tracks.last;
    await session.command('moveNext', {'index': 3, 'path': moved.path});
    require(player.tracks[1].path == moved.path,
        'Existing occurrence did not move next');
    await session.command('jumpTo', {'path': player.tracks[0].path});
    final endpoints = await player.outputDevices();
    require(endpoints.isNotEmpty, 'No real Windows endpoint');
    await player.seek(const Duration(seconds: 2));
    await player.pause();
    final before = player.playback.positionMs;
    await session.command('selectOutput', {'id': endpoints.first.id});
    require(
        player.error == null &&
            player.playback.status == 'paused' &&
            (player.playback.positionMs - before).abs() < 100,
        'Paused output switch did not retain finite position');
    await session.command('playPause');
    await session.command('selectOutput', {'id': null});
    require(
        player.error == null &&
            player.playback.status == 'playing' &&
            player.playback.volume == 0,
        'Playing default output switch failed');
    var spectrum = 0.0;
    for (var i = 0; i < 30; i++) {
      for (final value in await native.visualizerGetBands()) {
        if (value > spectrum) spectrum = value;
      }
      if (spectrum > 0.0001) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    require(spectrum > 0.0001, 'Shared post-EQ PCM is missing');
    final controls = session.systemControls!;
    await controls.configureHotkeys(true);
    require(!controls.hotkeyErrors.any((e) => e.startsWith('Ctrl+Alt+Space')),
        'Native callback shortcut unavailable');
    await request('nativePause');
    await until(() => player.playback.status == 'paused');
    await request('nativeNext');
    await until(
        () => player.currentIndex == 1 && player.playback.status == 'playing');
    await session.command('hideToTray');
    require(session.hiddenToTray, 'Dart tray state missing');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await request('trayOpen');
    await until(() => !session.hiddenToTray);
    await controls.setSleepTimer(const Duration(milliseconds: 200));
    await until(() => player.playback.status == 'stopped');
    require(controls.sleepDeadline == null, 'Expired timer retained deadline');
    await session.command('play');
    await controls.setSleepTimer(const Duration(milliseconds: 150));
    await controls.cancelSleepTimer();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await player.pollNow();
    require(
        player.playback.status == 'playing', 'Canceled timer stopped playback');
    await route('queueTools', 'QueueToolsPage');
    await route('systemControls', 'SystemControlsPage');
    await player.stop();
    await player.flushListeningHistory();
    await library.flush();
    require(library.history.any((h) => h.outcome == 'skipped'),
        'Native Next did not record skip history');
    report.addAll({
      'passed': true,
      'queueOccurrencesAndLibraryId': true,
      'nativeCommandCallbacks': true,
      'trayHiddenAndRestore': true,
      'sleepExpireAndCancel': true,
      'routes': true,
      'outputDevices': [
        for (final item in endpoints) {'id': item.id, 'name': item.name}
      ],
      'spectrum': spectrum,
      'history': library.history.map((h) => h.toJson()).toList()
    });
  } catch (error, stack) {
    report.addAll({'passed': false, 'error': '$error', 'stack': '$stack'});
  }
  await File(output).writeAsString(jsonEncode(report), flush: true);
  await session.closeAll();
}
