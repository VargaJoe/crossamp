import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:cross_amp/services/media_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'media_library_test.dart' show FixtureLibraryAccess;

const original = LibraryTrack(
    id: 'old',
    locator: 'old.mp3',
    title: 'Blue',
    artist: 'Artist',
    genre: 'Jazz',
    year: 2026,
    durationMs: 10000);
const replacement = LibraryTrack(
    id: 'new',
    locator: 'moved.mp3',
    title: 'Blue',
    artist: 'Artist',
    genre: 'Jazz',
    year: 2026,
    durationMs: 10001);

class RootCollectionAccess extends MediaLibraryAccess {
  final Map<String, List<LibraryTrack>> files = {};
  @override
  Future<List<LibraryTrack>> scan(
          LibrarySource source, Map<String, LibraryTrack> previous,
          {required bool force}) async =>
      files[source.locator] ?? [];
  @override
  Future<String> resolve(LibraryTrack track) async => track.locator;
}

void main() {
  late Directory root;
  late FixtureLibraryAccess access;
  late MediaLibrary library;
  final now = DateTime.utc(2026, 10, 28, 12);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('crossamp-collection-');
    access = FixtureLibraryAccess()..files = [original, replacement];
    library = MediaLibrary(
        storage: File('${root.path}/library.json'),
        access: access,
        watch: false);
    await library.initialize();
    await library.addSource(
        locator: 'fixture', name: 'Fixture', android: false);
  });
  tearDown(() async {
    await library.flush();
    library.dispose();
    await access.changesController.close();
    await root.delete(recursive: true);
  });
  Future<void> record(String id, String outcome, int ms, {DateTime? at}) =>
      library.recordListening(
          trackId: id,
          occurrenceId: 'queue-occurrence',
          outcome: outcome,
          startedAt: at ?? now,
          endedAt: (at ?? now).add(Duration(milliseconds: ms)),
          listenedMs: ms);

  test(
      'rating and actual listened statistics survive refreshed tags and restart',
      () async {
    await library.setRating('old', 5);
    await record('old', 'started', 0);
    await record('old', 'skipped', 500);
    expect(library.stats('old').playCount, 0);
    await record('old', 'completed', 6000);
    expect(library.stats('old').playCount, 1);
    expect(library.stats('old').skipCount, 1);
    expect(library.stats('old').listenedMs, 6500);
    access.files = [
      LibraryTrack.fromJson({...original.toJson(), 'genre': 'Edited'})
    ];
    await library.rescan(force: true);
    expect(library.track('old')!.genre, 'Edited');
    final restored =
        MediaLibrary(storage: library.storage, access: access, watch: false);
    await restored.initialize();
    expect(restored.stats('old').rating, 5);
    expect(restored.stats('old').playCount, 1);
    expect(restored.history.length, 3);
    restored.dispose();
  });

  test(
      'smart rules combine tags ratings listening dates and availability dynamically',
      () async {
    final id = await library.saveSmartList('Rated jazz', [
      const SmartRule(SmartField.rating, SmartOperator.atLeast, '4'),
      const SmartRule(SmartField.genre, SmartOperator.contains, 'jaZZ'),
      const SmartRule(SmartField.available, SmartOperator.equals, 'true')
    ]);
    expect(library.smartTracks(id), isEmpty);
    await library.setRating('new', 4);
    expect(library.smartTracks(id).single.id, 'new');
    final never = await library.saveSmartList('Never played',
        [const SmartRule(SmartField.lastPlayedDays, SmartOperator.never, '')]);
    expect(library.smartTracks(never).length, 2);
    await record('new', 'started', 0,
        at: now.subtract(const Duration(days: 3)));
    expect(library.smartTracks(never).single.id, 'old');
    final recent = await library.saveSmartList(
        'Recent or favorite',
        [
          const SmartRule(SmartField.lastPlayedDays, SmartOperator.atMost, '3'),
          const SmartRule(SmartField.favorite, SmartOperator.equals, 'true')
        ],
        matchAll: false,
        order: SmartOrder.lastPlayed,
        limit: 1);
    expect(library.smartTracks(recent, now: now).single.id, 'new');
    access.files = [original];
    await library.rescan();
    expect(library.smartTracks(id), isEmpty);
    expect(library.query(view: LibraryView.unavailable).single.id, 'new');
    await expectLater(
        library.saveSmartList('bad',
            [const SmartRule(SmartField.rating, SmartOperator.atLeast, '6')]),
        throwsFormatException);
    await expectLater(
        library.saveSmartList('empty', []), throwsFormatException);
  });

  test(
      'explicit relink retains references merges statistics and keeps queued IDs valid',
      () async {
    final list = await library.savePlaylist('Repeats', ['old', 'new', 'old']);
    await library.toggleFavorite('new');
    await library.setRating('old', 5);
    await record('new', 'completed', 6000);
    access.files = [replacement];
    await library.rescan();
    await library.relink('old', 'new');
    expect(library.tracks.single.id, 'old');
    expect(library.track('old')!.locator, 'moved.mp3');
    expect(library.available(library.track('old')!), isTrue);
    expect(library.query(playlistId: list).map((t) => t.id),
        ['old', 'old', 'old']);
    expect(library.favorites, {'old'});
    expect(library.stats('old').rating, 5);
    await record('new', 'skipped', 400);
    expect(library.stats('old').skipCount, 1);
    await library.rescan(force: true);
    expect(library.tracks.single.id, 'old');
    final restored =
        MediaLibrary(storage: library.storage, access: access, watch: false);
    await restored.initialize();
    await restored.recordListening(
        trackId: 'new',
        occurrenceId: 'persisted-queue',
        outcome: 'stopped',
        startedAt: now,
        endedAt: now.add(const Duration(seconds: 6)),
        listenedMs: 6000);
    expect(restored.stats('old').playCount, 2);
    expect(restored.history.every((h) => h.trackId == 'old'), isTrue);
    await restored.flush();
    restored.dispose();
  });

  test(
      'reappearing original identity cannot hijack a relinked collection entry',
      () async {
    await library.setRating('old', 5);
    access.files = [replacement];
    await library.rescan();
    await library.relink('old', 'new');
    access.files = [original, replacement];
    await library.rescan(force: true);
    expect(library.tracks.length, 2);
    expect(library.track('old')!.locator, replacement.locator);
    expect(library.stats('old').rating, 5);
    final resurrected =
        library.tracks.singleWhere((t) => t.locator == original.locator);
    expect(resurrected.id, isNot('old'));
    expect(library.stats(resurrected.id).rating, 0);
    access.files = [replacement, original];
    await library.rescan(force: true);
    expect(library.track('old')!.locator, replacement.locator);
    expect(library.tracks.singleWhere((t) => t.locator == original.locator).id,
        resurrected.id);
  });

  test(
      'canonical Android identity survives alternate tree locators after relink',
      () async {
    access.files = [replacement];
    await library.rescan();
    await library.relink('old', 'new');
    access.files = [
      LibraryTrack.fromJson({
        ...replacement.toJson(),
        'locator': 'content://provider/tree/overlap/document/new'
      })
    ];
    await library.rescan(force: true);
    expect(library.tracks.single.id, 'old');
    expect(library.track('old')!.nativeId, 'new');
  });

  test('duplicates are suggestions from tags duration and never remove tracks',
      () async {
    expect(library.duplicateGroups().single.map((t) => t.id).toSet(),
        {'old', 'new'});
    expect(library.query(view: LibraryView.duplicates).length, 2);
    access.files = [
      original,
      LibraryTrack.fromJson({...replacement.toJson(), 'durationMs': 50000})
    ];
    await library.rescan();
    expect(library.duplicateGroups(), isEmpty);
    expect(library.tracks.length, 2);
  });

  test('unknown collection schema protects the complete original', () async {
    final saved = jsonDecode(await library.storage.readAsString())
        as Map<String, dynamic>;
    saved['collection'] = {'version': 9};
    final text = jsonEncode(saved);
    await library.storage.writeAsString(text);
    final bad =
        MediaLibrary(storage: library.storage, access: access, watch: false);
    await bad.initialize();
    expect(bad.storageError, isNotNull);
    await expectLater(bad.setRating('old', 3), throwsStateError);
    expect(await library.storage.readAsString(), text);
    bad.dispose();
  });

  test('relink drops old errored-file source membership', () async {
    final roots = RootCollectionAccess()
      ..files['first'] = [
        LibraryTrack.fromJson({...original.toJson(), 'error': 'unreadable'})
      ]
      ..files['second'] = [replacement];
    final isolated = MediaLibrary(
        storage: File('${root.path}/roots.json'), access: roots, watch: false);
    try {
      await isolated.initialize();
      await isolated.addSource(locator: 'first', name: 'First', android: false);
      await isolated.addSource(
          locator: 'second', name: 'Second', android: false);
      await isolated.relink('old', 'new');
      expect(isolated.sources.firstWhere((s) => s.locator == 'first').trackIds,
          isEmpty);
      await isolated.removeSource(
          isolated.sources.firstWhere((s) => s.locator == 'second').id);
      expect(isolated.available(isolated.track('old')!), isFalse);
    } finally {
      await isolated.flush();
      isolated.dispose();
    }
  });

  test('failed in-flight scan cannot restore deleted relink references',
      () async {
    access.files = [replacement];
    await library.rescan();
    access.pause = Completer<void>();
    final scanning = library.rescan();
    await Future<void>.delayed(Duration.zero);
    await library.relink('old', 'new');
    access.failure = StateError('Provider disconnected');
    access.pause!.complete();
    await scanning;
    expect(library.sources.single.trackIds, {'old'});
    final restored =
        MediaLibrary(storage: library.storage, access: access, watch: false);
    await restored.initialize();
    expect(restored.storageError, isNull);
    expect(restored.tracks.single.id, 'old');
    restored.dispose();
  });

  test('failed history persistence can be retried without double counting',
      () async {
    final blocker = Directory('${library.storage.path}.tmp');
    await blocker.create();
    await expectLater(
        record('old', 'completed', 6000), throwsA(isA<FileSystemException>()));
    await blocker.delete();
    await record('old', 'completed', 6000);
    expect(library.stats('old').playCount, 1);
    expect(library.stats('old').listenedMs, 6000);
    expect(library.history.length, 1);
    expect(library.storageError, isNull);
  });
}
