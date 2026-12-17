import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/radio_catalog.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

Future<void> requireRadioSmokeProfile(String support,
    {required bool testMode, required bool child}) async {
  if (!testMode || support.isEmpty || !p.isAbsolute(support)) {
    throw StateError('Radio smoke requires CROSSAMP_TEST=true and an absolute '
        'CROSSAMP_TEST_SUPPORT path to a fresh isolated profile.');
  }
  if (!child &&
      (await File(p.join(support, 'player.json')).exists() ||
          await File(p.join(support, 'radio.json')).exists() ||
          await File(p.join(support, 'library.json')).exists())) {
    throw StateError(
        'Radio smoke refuses an existing player/radio/library profile.');
  }
}

/// Muted AOT owner/decoder smoke. Always launch with isolated test support.
Future<void> main(List<String> arguments) async {
  final child = arguments.isNotEmpty && arguments.first == 'multi_window';
  await requireRadioSmokeProfile(
      const String.fromEnvironment('CROSSAMP_TEST_SUPPORT'),
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'),
      child: child);
  await app.main(arguments);
  if (child) return;
  const base = String.fromEnvironment('CROSSAMP_FIXTURE_URL',
      defaultValue: 'http://127.0.0.1:18835');
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  final report = <String, dynamic>{};
  final session = app.activeSession!;
  final player = session.owner!;
  Future<void> until(bool Function() done, {int seconds = 18}) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed.inSeconds < seconds) {
      await player.pollNow();
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    throw StateError('Timed out: ${player.toJson()}');
  }

  try {
    await until(() => session.data.isNotEmpty);
    await player.clear();
    await player.setVolume(0);
    final catalog = RadioCatalog();
    try {
      final found =
          await catalog.search(const RadioSearch(name: 'BBC', limit: 3));
      if (found.isEmpty) {
        throw StateError('Public catalog probe returned no stations');
      }
      report['publicCatalog'] = found
          .map((station) => {'id': station.id, 'name': station.name})
          .toList();
    } finally {
      catalog.dispose();
    }
    final library = await session.ensureRadioLibrary();
    final station = RadioStation.manual(
        name: 'Persistent fixture station', url: '$base/icy');
    await library.toggleFavorite(station);
    await session.command('addRadio', {
      'station': station.toJson(),
      'addMode': SourceAddMode.replaceAndPlay.name
    });
    await until(() =>
        player.playback.streamTitle == 'Fixture Radio' &&
        player.playback.positionMs > 300);
    if (player.tracks.single.title != station.name ||
        player.playback.durationMs != 0) {
      throw StateError('Station identity or live duration was overwritten');
    }
    var pcm = false;
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < 2000) {
      if ((await native.visualizerGetBands()).any((value) => value > .01)) {
        pcm = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 17));
    }
    if (!pcm) throw StateError('Radio PCM did not reach shared spectrum');
    await library.flush();
    final restored = RadioLibrary(library.storage);
    await restored.initialize();
    if (restored.favorites.single.name != station.name ||
        restored.history.first.name != station.name) {
      throw StateError('Favorites/history did not persist');
    }
    restored.dispose();
    report['icyAndPcm'] = player.playback.toJson();
    final original = player.tracks.single.path;
    await player.addSource(
        MediaSource.remote('$base/extensionless', kind: SourceKind.httpMedia),
        mode: SourceAddMode.appendKeepState);
    if (player.playback.path != original ||
        player.playback.status != 'playing') {
      throw StateError('Keep-state changed playback');
    }
    await player.playIndex(1);
    await until(() => player.playback.durationMs > 5000);
    await player.seek(const Duration(seconds: 3));
    await until(() => player.playback.positionMs >= 3000);
    report['finiteSeekMs'] = player.playback.positionMs;
    await player.addSource(MediaSource.remote('$base/disconnect'),
        title: 'Disconnect fixture', mode: SourceAddMode.replaceAndPlay);
    await until(
        () => player.radioConnectionState?.startsWith('Reconnecting') == true);
    report['firstReconnect'] = player.radioConnectionState;
    await until(() =>
        player.radioConnectionState == 'Connected' &&
        player.playback.positionMs > 30);
    report['retryOpenedSameOwner'] = player.playback.path;
    await until(
        () => player.radioConnectionState?.startsWith('Reconnecting') == true);
    await player.stop();
    await Future<void>.delayed(const Duration(seconds: 6));
    await player.pollNow();
    if (player.playback.status != 'stopped' ||
        player.radioConnectionState != null) {
      throw StateError('Cancelled reconnect restarted');
    }
    // Exercise the real route and desktop geometry lifecycle, then close it.
    final radioRoute = session.command('radioCenter');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    NavigatorState? navigator;
    void visit(Element element) {
      if (element is StatefulElement && element.state is NavigatorState) {
        navigator ??= element.state as NavigatorState;
      }
      element.visitChildren(visit);
    }

    visit(WidgetsBinding.instance.rootElement!);
    if (navigator == null) throw StateError('Radio route navigator missing');
    navigator!.pop();
    await radioRoute.timeout(const Duration(seconds: 3));
    report['passed'] = true;
  } catch (error, stack) {
    report['error'] = '$error';
    report['stack'] = '$stack';
  }
  final reportFile = File(output.isEmpty
      ? '${player.storage.parent.path}/radio-smoke.json'
      : output);
  await reportFile.writeAsString(jsonEncode(report), flush: true);
  await session.closeAll();
}
