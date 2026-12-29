import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/device_catalog.dart';
import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'media_library_test.dart' show FixtureLibraryAccess;
import 'player_controller_test.dart' show FakeAudioBackend;

class _Access extends FixtureLibraryAccess {
  _Access(this.local);
  final File local;
  final started = Completer<void>();
  Completer<void>? gate;
  @override
  Future<String> resolve(LibraryTrack t) async {
    resolved.add(t.id);
    if (!started.isCompleted) started.complete();
    await gate?.future;
    return local.path;
  }
}

void main() {
  late Directory root;
  late File audio;
  late PlayerController player;
  late _Access access;
  late MediaLibrary library;
  late DeviceCatalog catalog;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('crossamp-catalog-');
    final path = root.path;
    audio = await File('$path/private.wav').writeAsBytes([1, 2, 3]);
    player = PlayerController(
        backend: FakeAudioBackend(),
        storage: File('$path/queue.json'),
        poll: false);
    access = _Access(audio);
    library = MediaLibrary(
        storage: File('$path/library.json'), access: access, watch: false);
    catalog = DeviceCatalog(player: player, library: () async => library);
  });
  tearDown(() async {
    player.dispose();
    library.dispose();
    await library.flush();
    await access.changesController.close();
    await root.delete(recursive: true);
  });

  Future<String> selected(String source) async {
    final result = await catalog.browse({'source': source});
    return (result['items'] as List).single['id'] as String;
  }

  Future<void> addSource() async {
    access.files = const [
      LibraryTrack(
          id: 'encoded-private-id',
          locator: 'content://private/doc',
          title: 'Moon',
          artist: 'Band',
          album: 'Sky',
          durationMs: 1200),
      LibraryTrack(
          id: 'missing',
          locator: 'content://private/missing',
          title: 'Unavailable',
          error: 'Missing file'),
      LibraryTrack(
          id: 'remote', locator: 'https://private/track.mp3', title: 'Remote'),
    ];
    await library.addSource(
        locator: 'content://private/tree', name: 'Audio', android: true);
  }

  test('queue works without a library and only searches visible metadata',
      () async {
    catalog = DeviceCatalog(player: player, library: null);
    player.tracks = [
      TrackItem.fromSource(
          MediaSource.remote('https://private/radio'), 'Radio'),
      const TrackItem('https://private/invalid.wav', 'Raw URL'),
      TrackItem(library.storage.path, 'Private data'),
      TrackItem(audio.path, audio.path, 10, 'https://private/', r'C:\private'),
    ];
    final page = await catalog.browse({'source': 'queue'});
    expect(page['total'], 1);
    expect(jsonEncode(page), isNot(contains('private')));
    final id = await selected('queue');
    expect(id, matches(r'^[a-f0-9]{32}$'));
    expect((await catalog.resolve(id)).locator, audio.path);
    expect(
        (await catalog
            .browse({'source': 'queue', 'query': 'private'}))['total'],
        0);
    expect((await catalog.browse({'source': 'library'}))['total'], 0);
    await expectLater(catalog.resolve(audio.path), throwsStateError);
    await audio.delete();
    await expectLater(catalog.resolve(id), throwsStateError);
  });

  test('pagination and case-insensitive terms preserve distinct occurrences',
      () async {
    player.tracks = [
      for (var i = 0; i < 41; ++i)
        TrackItem.occurrence(
            TrackItem(audio.path, 'Moon $i', 50, 'Band', 'Sky'), 'entry-$i'),
      TrackItem(audio.path, 'Moon', 50, 'Other', 'Sky'),
    ];
    const request = {'source': 'queue', 'query': ' sky  BAND moon '};
    final page = await catalog.browse(request);
    expect(page['total'], 41);
    final items = page['items'] as List;
    expect(items, hasLength(40));
    expect(items.map((e) => e['id']).toSet(), hasLength(40));
    final next = await catalog.browse({...request, 'offset': 40});
    expect((next['items'] as List).single['title'], 'Moon 40');
    expect(next['total'], 41);
    final id = items.first['id'] as String;
    expect((await catalog.resolve(id)).queueId, 'entry-0');
    final refreshing = catalog.resolve(id);
    player.tracks[0] = TrackItem.occurrence(
        TrackItem(audio.path, 'Updated metadata'), 'entry-0');
    expect((await refreshing).queueId, 'entry-0');
    final removed = catalog.resolve(id);
    player.tracks.removeAt(0);
    await expectLater(removed, throwsStateError);
    await expectLater(catalog.resolve(id), throwsStateError);
  });

  test('SAF selection uses local resolver only on demand and checks membership',
      () async {
    await addSource();
    final id = await selected('library');
    final page = await catalog.browse({'source': 'library', 'query': 'BAND'});
    expect(jsonEncode(page), isNot(contains('private')));
    expect((page['items'] as List).single, {
      'id': id,
      'title': 'Moon',
      'artist': 'Band',
      'album': 'Sky',
      'durationMs': 1200,
    });
    expect(access.resolved, isEmpty);
    await expectLater(catalog.resolve('encoded-private-id'), throwsStateError);
    expect((await catalog.resolve(id)).locator, audio.path);
    await library.removeSource(library.sources.single.id);
    expect((await catalog.browse({'source': 'library'}))['total'], 0);
    await expectLater(catalog.resolve(id), throwsStateError);
    expect(access.resolved, ['encoded-private-id']);
  });

  test('revocation invalidates IDs and pending SAF access', () async {
    await addSource();
    final id = await selected('library');
    access.gate = Completer<void>();
    final result = catalog.resolve(id);
    await access.started.future;
    catalog.clear();
    access.gate!.complete();
    await expectLater(result, throwsStateError);
    expect(await selected('library'), isNot(id));
    await expectLater(catalog.resolve(id), throwsStateError);
  });

  test('browsing cannot issue IDs across a grant change', () async {
    final pending = catalog.browse({'source': 'library'});
    catalog.clear();
    await expectLater(pending, throwsStateError);
    for (final request in [
      {'source': 'files'},
      {'source': 'library', 'query': 'x' * 257},
      {'source': 'queue', 'offset': -1},
      {'source': 'queue', 'offset': 1.5},
    ]) {
      await expectLater(catalog.browse(request), throwsFormatException);
    }
  });
}
