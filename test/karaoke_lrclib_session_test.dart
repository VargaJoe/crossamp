import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/karaoke/lrclib_client.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'karaoke_session_test.dart' show KaraokeBackend;

class HeldImportRepository extends KaraokeRepository {
  HeldImportRepository(super.root);
  bool hold = false;
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<KaraokeSong> importLyrics(
      String recordingPath, List<int> bytes, String lyricName,
      {KaraokeCancellationToken? cancellation}) async {
    if (hold) {
      started.complete();
      await release.future;
    }
    return super.importLyrics(recordingPath, bytes, lyricName,
        cancellation: cancellation);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // These are real, isolated loopback integration requests, not widget-network mocks.
  HttpOverrides.global = null;
  late Directory directory;
  late HttpServer server;
  late LrclibClient client;
  late KaraokeBackend backend;
  late PlayerController player;
  late PlayerSession session;
  late HeldImportRepository repository;
  late String trackId;
  final requests = <Uri>[];
  Map<String, dynamic> record = {};
  Completer<void>? previewArrived, previewRelease;
  const original =
      '[00:01.00]An original test line\r\n[00:04.00]A second line\r\n';

  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('crossamp-lrclib-session-');
    for (final name in ['first.wav', 'second.wav']) {
      await File(p.join(directory.path, name)).writeAsBytes(name.codeUnits);
    }
    requests.clear();
    previewArrived = previewRelease = null;
    record = {
      'id': 42,
      'trackName': 'Original test',
      'artistName': 'Test artist',
      'albumName': 'Test album',
      'duration': 12.0,
      'instrumental': false,
      'syncedLyrics': original,
      'plainLyrics': 'An original test line\nA second line'
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add(request.uri);
      try {
        if (request.uri.path == '/api/search' && previewRelease != null) {
          previewArrived!.complete();
          await previewRelease!.future;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(
            jsonEncode(request.uri.path == '/api/search' ? [record] : record));
        await request.response.close();
      } on HttpException {
        /* Cancelled requests may have disconnected. */
      } on SocketException {/* Cancellation closes the socket. */}
    });
    client =
        LrclibClient(testBaseUri: Uri.parse('http://127.0.0.1:${server.port}'));
    backend = KaraokeBackend();
    player = PlayerController(
        backend: backend,
        storage: File(p.join(directory.path, 'player.json')),
        poll: false);
    repository =
        HeldImportRepository(Directory(p.join(directory.path, 'karaoke')));
    session = PlayerSession(
        kind: 'main',
        window: null,
        rootId: 'main',
        owner: player,
        karaokeRepository: repository,
        lrclibClient: client);
    await session.start();
    await player.addFiles([
      p.join(directory.path, 'first.wav'),
      p.join(directory.path, 'second.wav')
    ], autoplay: false);
    await session.showAuxiliary('karaoke');
    trackId = (session.karaokeSnapshot['track'] as Map)['id'] as String;
    backend.calls.clear();
  });
  tearDown(() async {
    if (previewRelease?.isCompleted == false) previewRelease!.complete();
    if (!repository.release.isCompleted) repository.release.complete();
    await session.closeAll();
    // closeAll bounds shutdown time. Join the player's serialized writes even
    // if a slow disk outlasted that deadline, before deleting the fixture.
    await player.save();
    session.dispose();
    player.dispose();
    await server.close(force: true);
    await directory.delete(recursive: true);
    expect(player.error, isNull, reason: 'The player must finish saving');
  });

  Future<Map<String, dynamic>> preview() async {
    await session.searchKaraokeLyrics(trackId, 'Test artist Original test');
    return session.previewKaraokeLyrics(trackId, 42);
  }

  test(
      'real HTTP search and preview require explicit save; exact lyrics survive offline restart',
      () async {
    expect(requests, isEmpty);
    final results =
        await session.searchKaraokeLyrics(trackId, 'Test artist Original test');
    expect(requests.single.queryParameters, {'q': 'Test artist Original test'});
    expect(results.single['hasSyncedLyrics'], true);
    expect(results.single.containsKey('syncedLyrics'), false);
    expect(results.toString(), isNot(contains(directory.path)));
    final selected = await session.previewKaraokeLyrics(trackId, 42);
    expect(selected['syncedLyrics'], original);
    expect(requests.length, 1,
        reason: 'Preview reuses the complete search response.');
    expect(session.karaokeSnapshot['song'], null);
    await session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int);
    final song = session.karaokeSnapshot['song'] as Map;
    expect(song['lyricName'], 'LRCLIB-42.lrc');
    expect((song['sheet'] as Map)['originalText'], original);
    expect(backend.calls.where((call) => call == 'play' || call == 'pause'),
        isEmpty);
    final count = requests.length;
    client.dispose();
    final offline =
        await KaraokeRepository(Directory(p.join(directory.path, 'karaoke')))
            .lookup(p.join(directory.path, 'first.wav'));
    expect(offline!.sheet.originalText, original);
    expect(requests.length, count);
  });

  test(
      'replacement preserves recording correction and requires the current preview ticket',
      () async {
    var selected = await preview();
    await session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int);
    await session.karaokeAction('delay', {'value': 350});
    final previous = selected['ticket'] as int;
    selected = await preview();
    await expectLater(
        session.saveKaraokeLyrics(trackId, 42, previous), throwsStateError);
    await session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int);
    expect((session.karaokeSnapshot['song'] as Map)['delayMs'], 350);
  });

  test('unsearched IDs and forged preview IDs cannot reach import', () async {
    await expectLater(
        session.previewKaraokeLyrics(trackId, 42), throwsStateError);
    await preview();
    await expectLater(
        session.previewKaraokeLyrics(trackId, 999), throwsStateError);
    await expectLater(
        session.saveKaraokeLyrics(trackId, 999, 1), throwsStateError);
    expect(requests.any((r) => r.path.contains('999')), false);
    expect(session.karaokeSnapshot['song'], null);
  });

  test(
      'cancel invalidates a preview but allows choosing an existing result again',
      () async {
    final first = await preview();
    await session.cancelKaraokeLyricsSearch(trackId);
    await expectLater(
        session.saveKaraokeLyrics(trackId, 42, first['ticket'] as int),
        throwsStateError);
    final second = await session.previewKaraokeLyrics(trackId, 42);
    await session.saveKaraokeLyrics(trackId, 42, second['ticket'] as int);
    expect(
        (session.karaokeSnapshot['song'] as Map)['lyricName'], 'LRCLIB-42.lrc');
  });

  test('plain-only result is an explicit untimed fallback', () async {
    record['syncedLyrics'] = null;
    final selected = await preview();
    await expectLater(
        session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int),
        throwsFormatException);
    await session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int,
        plain: true);
    final song = session.karaokeSnapshot['song'] as Map;
    expect(song['lyricName'], 'LRCLIB-42.txt');
    expect((song['sheet'] as Map)['cues'], isEmpty);
  });

  test('instrumental result never creates a blank accepted asset', () async {
    record.addAll(
        {'instrumental': true, 'syncedLyrics': null, 'plainLyrics': null});
    final selected = await preview();
    await expectLater(
        session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int),
        throwsFormatException);
    expect(session.karaokeSnapshot['song'], null);
  });

  test('malformed timed result preserves the previous accepted lyrics',
      () async {
    final first = await preview();
    await session.saveKaraokeLyrics(trackId, 42, first['ticket'] as int);
    record['syncedLyrics'] = '[not a timestamp]bad';
    final selected = await preview();
    await expectLater(
        session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int),
        throwsFormatException);
    expect(
        ((session.karaokeSnapshot['song'] as Map)['sheet']
            as Map)['originalText'],
        original);
  });

  test(
      'changing the selected occurrence aborts a late search and cannot attach to the next song',
      () async {
    previewArrived = Completer<void>();
    previewRelease = Completer<void>();
    final pending = session.searchKaraokeLyrics(trackId, 'Original test');
    final rejected = expectLater(pending, throwsA(anything));
    await previewArrived!.future;
    await session.karaokeAction('chooseTrack', {'id': player.tracks[1].path});
    await rejected;
    previewRelease!.complete();
    expect(session.karaokeSnapshot['selectedId'], player.tracks[1].path);
    expect(session.karaokeSnapshot['song'], null);
  });

  test(
      'cancel during a held recording import prevents a late persistent association',
      () async {
    final selected = await preview();
    repository.hold = true;
    final pending =
        session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int);
    final rejected =
        expectLater(pending, throwsA(isA<KaraokeCancelledException>()));
    await repository.started.future;
    await session.cancelKaraokeLyricsSearch(trackId);
    repository.release.complete();
    await rejected;
    expect(session.karaokeSnapshot['song'], null);
    expect(await repository.lookup(p.join(directory.path, 'first.wav')), null);
    expect(session.karaokeSnapshot['busy'], false);
  });

  test('new preview cannot invalidate an import already being saved', () async {
    final selected = await preview();
    repository.hold = true;
    final saving =
        session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int);
    await repository.started.future;
    await expectLater(
        session.previewKaraokeLyrics(trackId, 42), throwsStateError);
    repository.release.complete();
    await saving;
    expect(
        (session.karaokeSnapshot['song'] as Map)['lyricName'], 'LRCLIB-42.lrc');
  });

  test('hiding operator cancels import even when stage remains open', () async {
    await session.showAuxiliary('karaokeStage');
    final selected = await preview();
    repository.hold = true;
    final saving =
        session.saveKaraokeLyrics(trackId, 42, selected['ticket'] as int);
    final rejected =
        expectLater(saving, throwsA(isA<KaraokeCancelledException>()));
    await repository.started.future;
    await session.command('hide', {'panel': 'karaoke'});
    repository.release.complete();
    await rejected;
    expect(await repository.lookup(p.join(directory.path, 'first.wav')), null);
  });
}
