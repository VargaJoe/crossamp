import 'dart:async';
import 'dart:io';

import 'package:cross_amp/services/media_library.dart';
import 'package:flutter_test/flutter_test.dart';

class FixtureLibraryAccess extends MediaLibraryAccess {
  List<LibraryTrack> files = [];
  Object? failure;
  Completer<void>? pause;
  final changesController = StreamController<void>.broadcast();
  int scans = 0;
  final resolved = <String>[];
  @override
  Future<List<LibraryTrack>> scan(
      LibrarySource source, Map<String, LibraryTrack> previous,
      {required bool force}) async {
    scans++;
    await pause?.future;
    if (failure != null) throw failure!;
    return List.of(files);
  }

  @override
  Future<String> resolve(LibraryTrack t) async {
    resolved.add(t.id);
    return t.locator;
  }

  @override
  Stream<void> changes(LibrarySource s) => changesController.stream;
}

const song = LibraryTrack(
    id: 'a',
    locator: 'fixture/song.mp3',
    title: 'Blue',
    artist: 'Artist',
    album: 'Album',
    genre: 'Jazz',
    year: 2026,
    durationMs: 1000);
const second = LibraryTrack(
    id: 'b',
    locator: 'fixture/second.flac',
    title: 'Amber',
    artist: 'Other',
    album: 'Record',
    genre: 'Rock',
    year: 1998);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late FixtureLibraryAccess access;
  late MediaLibrary library;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('crossamp-library-');
    access = FixtureLibraryAccess()..files = [song, second];
    library = MediaLibrary(
        storage: File('${dir.path}/library.json'),
        access: access,
        watch: false);
    await library.initialize();
  });
  tearDown(() async {
    library.dispose();
    await library.flush();
    await access.changesController.close();
    await dir.delete(recursive: true);
  });
  Future<void> add() =>
      library.addSource(locator: 'fixture', name: 'Music', android: false);

  test(
      'index persists independently; search facets favorites and list order survive restart',
      () async {
    final queue = File('${dir.path}/player.json');
    await queue.writeAsString('queue sentinel');
    final radio = File('${dir.path}/radio.json');
    await radio.writeAsString('radio sentinel');
    await add();
    await library.toggleFavorite('a');
    final list = await library.savePlaylist('Evening', ['b', 'a', 'b']);
    expect(library.query(search: 'artist jazz 2026').map((t) => t.id), ['a']);
    expect(
        library.query(view: LibraryView.genres, group: 'Jazz').map((t) => t.id),
        ['a']);
    expect(
        library.query(view: LibraryView.years, group: '1998').map((t) => t.id),
        ['b']);
    expect(library.query(view: LibraryView.favorites).single.id, 'a');
    expect(library.query(sort: LibrarySort.title).map((t) => t.id), ['b', 'a']);
    final restored =
        MediaLibrary(storage: library.storage, access: access, watch: false);
    await restored.initialize();
    expect(
        restored
            .query(playlistId: list, sort: LibrarySort.recentlyAdded)
            .map((t) => t.id),
        ['b', 'a', 'b']);
    expect(restored.favorites, {'a'});
    expect(restored.sources.single.trackIds, {'a', 'b'});
    expect(await queue.readAsString(), 'queue sentinel');
    expect(await radio.readAsString(), 'radio sentinel');
    restored.dispose();
  });

  test(
      'successful removal retains metadata favorites/list refs; playback checks availability',
      () async {
    await add();
    await library.toggleFavorite('a');
    await library.savePlaylist('Keep', ['a']);
    access.files = [second];
    await library.rescan();
    expect(library.tracks.length, 2);
    expect(library.available(library.track('a')!), false);
    expect(library.favorites, {'a'});
    expect(library.playlists.single.trackIds, ['a']);
    await expectLater(library.prepareTracks(['a']), throwsStateError);
    expect(access.resolved, isEmpty);
    access.files = [song, second];
    await library.rescan();
    expect(library.available(library.track('a')!), true);
  });

  test(
      'incomplete or inaccessible scans keep the full last snapshot; recovery clears source error',
      () async {
    await add();
    final root = library.sources.single;
    access.failure = const FileSystemException('provider disconnected');
    await library.rescan();
    expect(library.sources.single.trackIds, root.trackIds);
    expect(library.sources.single.error, isNotNull);
    expect(library.tracks.length, 2);
    expect(library.available(song), false);
    access.failure = null;
    await library.rescan();
    expect(library.sources.single.error, isNull);
    expect(library.available(song), true);
  });

  test('rescan preserves identity and concurrent favorite/playlist writes',
      () async {
    await add();
    access.pause = Completer<void>();
    access.files = [
      const LibraryTrack(
          id: 'different', locator: 'fixture/song.mp3', title: 'Retagged'),
      second
    ];
    final scan = library.rescan();
    await Future<void>.delayed(Duration.zero);
    await library.toggleFavorite('a');
    await library.savePlaylist('During scan', ['a']);
    access.pause!.complete();
    await scan;
    expect(library.track('a')!.title, 'Retagged');
    expect(library.track('different'), isNull);
    expect(library.favorites, {'a'});
    expect(library.playlists.single.trackIds, ['a']);
    final decoded =
        MediaLibrary(storage: library.storage, access: access, watch: false);
    await decoded.initialize();
    expect(decoded.track('a')!.title, 'Retagged');
    expect(decoded.favorites, {'a'});
    decoded.dispose();
  });

  test(
      'overlapping roots share entries; removing one source does not orphan the other',
      () async {
    await add();
    await library.addSource(
        locator: 'other', name: 'Other root', android: false);
    expect(library.tracks.length, 2);
    expect(library.sources.length, 2);
    await library.removeSource(library.sources.first.id);
    expect(library.available(song), true);
    await library.removeSource(library.sources.first.id);
    expect(library.available(song), false);
    expect(library.tracks.length, 2);
  });

  test(
      'queue preparation keeps repeated occurrences and never changes the queue itself',
      () async {
    await add();
    final items = await library.prepareTracks(['a', 'b', 'a']);
    expect(items.map((t) => t.locator),
        [song.locator, second.locator, song.locator]);
    expect(items.every((t) => t.metadataProbed), true);
    expect(items.first.artist, 'Artist');
  });

  test(
      'corrupt and unknown-version storage is preserved without partial load or overwrite',
      () async {
    for (final text in ['{bad json', '{"version":99}']) {
      await library.storage.writeAsString(text);
      final broken =
          MediaLibrary(storage: library.storage, access: access, watch: false);
      await broken.initialize();
      expect(broken.storageError, isNotNull);
      expect(broken.tracks, isEmpty);
      await expectLater(
          broken.addSource(locator: 'x', name: 'x', android: false),
          throwsStateError);
      expect(await library.storage.readAsString(), text);
      broken.dispose();
    }
  });

  test('maintenance ticks do not perpetually requeue a slow provider scan',
      () async {
    final slow = FixtureLibraryAccess()
      ..files = [song]
      ..pause = Completer<void>();
    final watched = MediaLibrary(
        storage: File('${dir.path}/watched.json'),
        access: slow,
        maintenanceInterval: const Duration(milliseconds: 5),
        changeDebounce: const Duration(milliseconds: 10));
    Future<void>? adding;
    try {
      await watched.initialize();
      adding = watched.addSource(
          locator: 'slow', name: 'Slow provider', android: true);
      while (slow.scans == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // More than two full-maintenance cycles elapse while the provider waits.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      slow.pause!.complete();
      await adding;
      expect(slow.scans, 1);
      expect(watched.scanning, false);
    } finally {
      watched.dispose();
      if (!slow.pause!.isCompleted) slow.pause!.complete();
      await adding;
      await watched.flush();
      await slow.changesController.close();
    }
  });

  test('persistent write errors are visible and a later write can recover',
      () async {
    await add();
    await library.storage.delete();
    await Directory(library.storage.path).create();
    await expectLater(
        library.toggleFavorite('a'), throwsA(isA<FileSystemException>()));
    expect(library.storageError, isNotNull);
    await Directory(library.storage.path).delete();
    await library.toggleFavorite('b');
    expect(library.storageError, isNull);
    expect(await library.storage.exists(), true);
  });
}
