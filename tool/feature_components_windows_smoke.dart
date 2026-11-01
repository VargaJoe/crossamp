import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/radio_catalog.dart';
import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import 'media_library_smoke.dart' show requireLibrarySmokeProfile;

/// Muted real native components and child -> owner service IPC, never a user profile.
Future<void> main(List<String> arguments) async {
  final child = arguments.isNotEmpty && arguments.first == 'multi_window';
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  const fixtures = String.fromEnvironment('CROSSAMP_LIBRARY_FIXTURE');
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  await requireLibrarySmokeProfile(support, fixtures,
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'), child: child);
  if (!Platform.isWindows) {
    throw StateError('Windows component probe required.');
  }
  await app.main(arguments);
  if (child) return;
  final s = app.activeSession!, player = s.owner!;
  final report = <String, dynamic>{
    'passed': false,
    'muted': true,
    'personalLibraryRead': false,
    'source': 'Windows AOT native components and real child-owner IPC',
  };
  void require(bool value, String message) {
    if (!value) throw StateError(message);
  }

  Future<void> until(bool Function() ready) async {
    final watch = Stopwatch()..start();
    while (!ready()) {
      if (watch.elapsed.inSeconds >= 25) {
        throw StateError('Component wait timed out.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
  }

  Future<WindowController> visible(String kind) async {
    await until(() => s.panels[kind] != null);
    final panel = s.panels[kind]!;
    final watch = Stopwatch()..start();
    while (true) {
      try {
        final bounds = await panel.invokeMethod<Map>('bounds');
        if (bounds?['visible'] == true) return panel;
      } catch (_) {
        if (watch.elapsed.inSeconds >= 25) rethrow;
      }
      if (watch.elapsed.inSeconds >= 25) {
        throw StateError('$kind did not become visible.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<WindowController> open(String kind) async {
    if ([
      'radioCenter',
      'mediaLibrary',
      'queueTools',
      'systemControls',
      'deviceLink',
      'about'
    ].contains(kind)) {
      await s.command(kind);
    } else {
      await s.showAuxiliary(kind);
    }
    return visible(kind);
  }

  Future<Map> request(WindowController panel, String operation,
          [Map<String, dynamic> args = const {}]) async =>
      (await panel.invokeMethod<Map>(
          'testFeatureRequest', {'operation': operation, 'arguments': args}))!;
  Future<void> capture(WindowController panel, String name) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final bytes = await panel.invokeMethod<List>('capture');
    await File(p.join(File(output).parent.path, '$name.png'))
        .writeAsBytes(bytes!.cast<int>(), flush: true);
  }

  try {
    await File(output).parent.create(recursive: true);
    await until(() => s.data.isNotEmpty);
    await player.setVolume(0);
    player.setPanel('equalizer', true);
    player.setPanel('playlist', true);
    await until(
        () => s.panels['equalizer'] != null && s.panels['playlist'] != null);
    await visible('equalizer');
    await visible('playlist');
    final recording = p.join(fixtures, 'reference.wav');
    await player.addFiles([recording], autoplay: false);
    await KaraokeRepository(Directory(p.join(support, 'karaoke'))).importLyrics(
        recording,
        await File(p.join(fixtures, 'reference.lrc')).readAsBytes(),
        'reference.lrc');
    final before = await windowManager.getBounds();
    final components = <String, Map>{};
    for (final kind in [
      'radioCenter',
      'mediaLibrary',
      'queueTools',
      'systemControls',
      'deviceLink',
      'about'
    ]) {
      report['phase'] = 'open-$kind';
      final panel = await open(kind);
      final current = await windowManager.getBounds();
      require(current == before && await windowManager.isVisible(),
          '$kind resized or hid the main player.');
      for (final classic in ['equalizer', 'playlist']) {
        final bounds = await s.panels[classic]!.invokeMethod<Map>('bounds');
        require(bounds?['visible'] == true, '$kind hid $classic.');
      }
      components[kind] = (await panel.invokeMethod<Map>('bounds'))!;
      await capture(panel, kind);
    }
    report['components'] = components;
    report['mainBoundsUnchangedForAllSix'] = true;
    report['classicPanelsStayVisible'] = true;

    final libraryPanel = s.panels['mediaLibrary']!;
    report['phase'] = 'library-owner-roundtrip';
    await request(libraryPanel, 'addSource',
        {'locator': fixtures, 'name': 'Owned fixture music', 'android': false});
    final library = await s.ensureMediaLibrary();
    require(library.tracks.isNotEmpty,
        'Native scan did not discover the owned WAV.');
    final track = library.tracks.first;
    await request(libraryPanel, 'toggleFavorite', {'id': track.id});
    await request(libraryPanel, 'setRating', {'id': track.id, 'rating': 4});
    await request(libraryPanel, 'savePlaylist', {
      'name': 'Component fixture list',
      'ids': [track.id, track.id]
    });
    require(library.isFavorite(track.id) && library.stats(track.id).rating == 4,
        'Child changes did not reach the owner library.');
    await request(libraryPanel, 'queue', {
      'ids': [track.id],
      'addMode': SourceAddMode.appendKeepState.name
    });
    require(player.tracks.length == 2 && player.playback.status != 'playing',
        'Owner append identity/autoplay changed.');
    final offline = jsonDecode(await library.storage.readAsString()) as Map;
    require((offline['playlists'] as List).isNotEmpty,
        'Owner library change was not persisted.');
    report['libraryOwnerIpcAndPersistence'] = true;
    report['openingDoesNotAutoplay'] = true;
    await s.panels['queueTools']!.invokeMethod('command', {
      'op': 'jumpTo',
      'args': {'path': player.tracks.last.path}
    });
    await until(() =>
        player.playback.status == 'playing' &&
        player.playback.positionMs > 150);
    var peak = 0.0;
    for (var attempt = 0; attempt < 20 && peak < .0001; attempt++) {
      for (final band in await native.visualizerGetBands()) {
        if (band > peak) peak = band;
      }
      if (peak < .0001) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    require(peak > .0001,
        'Child queue command did not decode PCM through the owner.');
    await s.panels['queueTools']!.invokeMethod('command', {'op': 'playPause'});
    await until(() => player.playback.status == 'paused');
    report['queueChildControlsRealOwner'] = true;
    report['decodedPcmPeak'] = peak;
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await capture(libraryPanel, 'library-after-owner-changes');

    final radioPanel = s.panels['radioCenter']!;
    await request(radioPanel, 'saveManual', {
      'station': RadioStation.manual(
              name: 'Component fixture radio',
              url: 'http://127.0.0.1:1/fixture')
          .toJson()
    });
    require(
        (await s.ensureRadioLibrary())
            .manualStations
            .any((r) => r.name == 'Component fixture radio'),
        'Child radio mutation did not reach owner.');
    report['radioOwnerIpcAndPersistence'] = true;

    final controls = s.panels['systemControls']!;
    final outputs = await request(controls, 'outputs');
    require(outputs['outputs'] is List,
        'Real audio output enumeration unavailable.');
    await request(controls, 'setSleepTimer', {'durationMs': 600000});
    require(s.systemControls!.sleepDeadline != null,
        'Child timer did not reach owner.');
    await request(controls, 'cancelSleepTimer');
    require(s.systemControls!.sleepDeadline == null,
        'Child timer cancellation failed.');
    report['systemOwnerIpc'] = true;
    await request(s.panels['deviceLink']!, 'snapshot');
    report['deviceLinkOwnerSnapshotIpc'] = true;

    report['phase'] = 'stage-detach';
    final operator = await open('karaoke');
    require(s.karaokeSnapshot['stageDetached'] != true,
        'Stage initially detached.');
    await s.karaokeAction('stage', {});
    await until(() =>
        s.panels['karaokeStage'] != null &&
        s.karaokeSnapshot['stageDetached'] == true);
    final stage = await open('karaokeStage');
    await capture(operator, 'karaoke-detached');
    await capture(stage, 'karaoke-stage');
    await s.karaokeAction('attachStage', {});
    require(s.karaokeSnapshot['stageDetached'] == false,
        'Reattach did not restore inline stage.');
    final hiddenStage = await stage.invokeMethod<Map>('bounds');
    require(hiddenStage?['visible'] == false,
        'Reattach left detached stage visible.');
    report['stageDetachReattach'] = true;

    report['phase'] = 'component-lifecycle';
    await s.panels['queueTools']!.invokeMethod('command', {
      'op': 'hide',
      'args': {'panel': 'queueTools'}
    });
    require(!s.panelVisible('queueTools') && await windowManager.isVisible(),
        'Child close affected main.');
    await open('queueTools');
    await s.attachPanels();
    final allVisible = <String>[];
    for (final kind in components.keys) {
      final bounds = await s.panels[kind]!.invokeMethod<Map>('bounds');
      require(
          bounds?['visible'] == true, '$kind disappeared during attachment.');
      allVisible.add(kind);
    }
    report['attachedComponents'] = allVisible;
    report['singleAudioOwnerNoAutoplay'] = player.playback.status != 'playing';
    require(report['singleAudioOwnerNoAutoplay'] == true,
        'Opening components started audio.');
    report.addAll({'passed': true, 'phase': 'complete'});
  } catch (error, stack) {
    report.addAll(
        {'phase': report['phase'], 'error': '$error', 'stack': '$stack'});
  }
  await File(output).writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
      flush: true);
  await s.closeAll();
}
