import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/services/collection_file_editor.dart';
import 'package:cross_amp/services/media_library_access.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/radio_catalog.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

Future<void> requireLibrarySmokeProfile(String support, String fixtures,
    {required bool testMode, required bool child}) async {
  if (!testMode ||
      !p.isAbsolute(support) ||
      !p.isAbsolute(fixtures) ||
      !p.equals(p.normalize(fixtures),
          p.join(p.dirname(p.normalize(support)), 'fixtures')) ||
      p.equals(support, p.dirname(support))) {
    throw StateError(
        'Media library smoke requires an isolated absolute profile and sibling fixtures directory.');
  }
  if (!child) {
    for (final file in ['player.json', 'radio.json', 'library.json']) {
      if (await File(p.join(support, file)).exists()) {
        throw StateError('Media library smoke refuses existing user data.');
      }
    }
  }
}

Future<void> main(List<String> arguments) async {
  final child = arguments.isNotEmpty && arguments.first == 'multi_window';
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  const fixtures = String.fromEnvironment('CROSSAMP_LIBRARY_FIXTURE');
  await requireLibrarySmokeProfile(support, fixtures,
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'), child: child);
  await app.main(arguments);
  if (child) return;
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  final report = <String, dynamic>{};
  final session = app.activeSession!, player = session.owner!;
  Future<void> until(bool Function() done, {int seconds = 15}) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed.inSeconds < seconds) {
      await player.pollNow();
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('Smoke condition timed out.');
  }

  try {
    await until(() => session.data.isNotEmpty);
    await player.setVolume(0);
    final radio = await session.ensureRadioLibrary();
    await radio.toggleFavorite(RadioStation.manual(
        name: 'Preserved fixture radio', url: 'http://127.0.0.1:1/fixture'));
    await radio.flush();
    final radioBefore = await radio.storage.readAsString();
    final library = await session.ensureMediaLibrary();
    await library.addSource(
        locator: fixtures, name: 'Fixture music', android: false);
    final track = library.tracks.single;
    if (track.artist != 'CrossAmp fixture' ||
        track.genre != 'Test' ||
        track.year != 2026 ||
        track.durationMs <= 1000 ||
        track.artworkPath == null) {
      throw StateError(
          'Real native library metadata failed: ${track.toJson()}');
    }
    await library.toggleFavorite(track.id);
    final list = await library
        .savePlaylist('Persistent fixture list', [track.id, track.id]);
    await session.queueLibraryTracks([track.id], SourceAddMode.replaceAndPlay);
    await until(() =>
        player.playback.status == 'playing' &&
        player.playback.positionMs > 150);
    var pcm = false;
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < 2000) {
      if ((await native.visualizerGetBands()).any((v) => v > .01)) {
        pcm = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 17));
    }
    if (!pcm) {
      throw StateError('Library PCM did not reach existing spectrum owner.');
    }
    await player.pause();
    await until(() => player.playback.status == 'paused');
    report['beforeScanPlayback'] = player.playback.toJson();
    final pathBefore = player.playback.path;
    final extra = File(p.join(fixtures, 'added.mp3'));
    await File(track.locator).copy(extra.path);
    await until(() => library.tracks.length == 2);
    await extra.delete();
    await until(() => !library
        .available(library.tracks.firstWhere((t) => t.locator == extra.path)));
    if (player.playback.path != pathBefore ||
        player.playback.status != 'paused' ||
        player.tracks.length != 1) {
      report['afterScanPlayback'] = player.playback.toJson();
      report['afterScanQueue'] = player.tracks.map((t) => t.toJson()).toList();
      throw StateError('Scan changed queue or playback.');
    }
    if (await radio.storage.readAsString() != radioBefore) {
      throw StateError('Library changed radio preferences.');
    }
    await library.flush();
    final restored = MediaLibrary(
        storage: library.storage,
        access: WindowsMediaLibraryAccess(
            Directory(p.join(support, 'library-artwork'))),
        watch: false);
    await restored.initialize();
    if (!restored.favorites.contains(track.id) ||
        restored
                .query(playlistId: list, sort: LibrarySort.recentlyAdded)
                .length !=
            2) {
      throw StateError('Library restart persistence failed.');
    }
    restored.dispose();
    await player.stop();
    await library.setRating(track.id, 5);
    final smart = await library.saveSmartList('Rated fixture', [
      const SmartRule(SmartField.rating, SmartOperator.atLeast, '4'),
      const SmartRule(SmartField.available, SmartOperator.equals, 'true')
    ]);
    await CollectionFileEditor().writeTags(track,
        title: 'Edited fixture',
        artist: 'CrossAmp fixture',
        album: 'Edited album',
        genre: 'Collection',
        year: 2004,
        artworkPath: p.join(fixtures, 'cover.png'));
    await library.rescan(force: true);
    final edited = library.track(track.id)!;
    if (edited.title != 'Edited fixture' ||
        edited.genre != 'Collection' ||
        edited.year != 2004 ||
        edited.artworkPath == null ||
        library.stats(track.id).rating != 5 ||
        library.smartTracks(smart).single.id != track.id) {
      throw StateError(
          'Actual bridge tag edit/rescan/smart list failed: ${edited.toJson()}');
    }
    await session.queueLibraryTracks(
        [track.id, track.id, track.id], SourceAddMode.replaceAndPlay);
    await until(() =>
        library.history.any((r) => r.outcome == 'completed') &&
        player.currentIndex == 1);
    await player.next();
    await player.stop();
    if (library.stats(track.id).skipCount < 1 ||
        library.stats(track.id).playCount < 1) {
      throw StateError(
          'Actual completed/skip playback history failed: ${library.history.map((h) => h.toJson()).toList()}');
    }
    final moved =
        await File(track.locator).copy(p.join(fixtures, 'relocated.mp3'));
    await library.rescan(force: true);
    if (library.duplicateGroups().isEmpty) {
      throw StateError('Duplicate suggestion missing.');
    }
    await File(track.locator).delete();
    await library.rescan(force: true);
    final target = library.tracks.firstWhere((t) => t.locator == moved.path);
    await library.relink(track.id, target.id);
    await library.rescan(force: true);
    if (library.track(track.id)!.locator != moved.path ||
        !library.available(library.track(track.id)!) ||
        library.stats(track.id).rating != 5 ||
        library.query(playlistId: list).any((t) => t.id != track.id)) {
      throw StateError(
          'Actual filesystem relink lost stable collection references.');
    }
    await library.flush();
    final collectionRestored = MediaLibrary(
        storage: library.storage,
        access: WindowsMediaLibraryAccess(
            Directory(p.join(support, 'library-artwork'))),
        watch: false);
    await collectionRestored.initialize();
    if (collectionRestored.stats(track.id).playCount < 1 ||
        collectionRestored.stats(track.id).skipCount < 1 ||
        collectionRestored.smartTracks(smart).single.id != track.id) {
      throw StateError('Collection persistence failed.');
    }
    collectionRestored.dispose();
    if (await radio.storage.readAsString() != radioBefore) {
      throw StateError('Collection changed radio preferences.');
    }
    report['collection'] = {
      'fileEdit': edited.toJson(),
      'stats': library.stats(track.id).toJson(),
      'history': library.history.map((h) => h.toJson()).toList(),
      'smartList': smart,
      'relink': library.track(track.id)!.toJson(),
      'restored': true
    };
    report['metadata'] = track.toJson();
    report['watcherAddRemove'] = true;
    report['queueAndRadioPreserved'] = true;
    report['pcm'] = pcm;
    final route = session.command('mediaLibrary');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    NavigatorState? navigator;
    bool page = false;
    void visit(Element element) {
      if (element is StatefulElement && element.state is NavigatorState) {
        navigator ??= element.state as NavigatorState;
      }
      if (element.widget.runtimeType.toString() == 'MediaLibraryPage') {
        page = true;
      }
      element.visitChildren(visit);
    }

    visit(WidgetsBinding.instance.rootElement!);
    if (navigator == null || !page) {
      throw StateError('Real library route did not open.');
    }
    navigator!.pop();
    await route.timeout(const Duration(seconds: 3));
    report['route'] = true;
    await player.stop();
    report['passed'] = true;
  } catch (error, stack) {
    report['error'] = '$error';
    report['stack'] = '$stack';
  }
  await File(output).writeAsString(jsonEncode(report), flush: true);
  await session.closeAll();
}
