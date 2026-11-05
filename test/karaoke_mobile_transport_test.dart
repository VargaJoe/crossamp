import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/karaoke/lrclib_client.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;
import 'karaoke_session_races_test.dart' show waitForSession;

class _MobileBackend extends FakeAudioBackend implements KaraokeAudioBackend {
  Completer<void>? transitionEntered, transitionRelease;

  @override
  Future<Playback> karaoke(bool active) async {
    calls.add('native-karaoke:$active');
    throw StateError('Mobile entry must not reopen the native source.');
  }

  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) async {
    final release = transitionRelease;
    if (release != null && mode == TransitionMode.original) {
      transitionRelease = null;
      transitionEntered!.complete();
      await release.future;
    }
    return super.transition(mode, durationMs);
  }
}

class _HeldRepository extends KaraokeRepository {
  _HeldRepository(super.root);
  String? heldPath;
  final lookups = <String>[];
  Completer<void>? entered, release;
  Completer<void>? importEntered, importRelease;

  void hold(String path) {
    heldPath = path;
    entered = Completer<void>();
    release = Completer<void>();
  }

  @override
  Future<KaraokeSong?> lookup(String recordingPath,
      {KaraokeCancellationToken? cancellation}) async {
    lookups.add(recordingPath);
    if (recordingPath == heldPath) {
      heldPath = null;
      entered!.complete();
      await release!.future;
    }
    return super.lookup(recordingPath, cancellation: cancellation);
  }

  @override
  Future<KaraokeSong> importLyrics(
      String recordingPath, List<int> bytes, String lyricName,
      {KaraokeCancellationToken? cancellation}) async {
    if (importRelease != null) {
      importEntered!.complete();
      await importRelease!.future;
    }
    return super.importLyrics(recordingPath, bytes, lyricName,
        cancellation: cancellation);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late Directory directory;
  late _MobileBackend backend;
  late PlayerController player;
  late PlayerSession session;
  late _HeldRepository repository;
  late HttpServer lyricsServer;
  late List<Uri> requests;
  late bool serveLyrics;
  late List<String> recordings;
  const original = '[00:01.00]First original line\r\n[00:04.00]Next line\r\n';

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('crossamp-mobile-stage-');
    recordings = [
      for (final name in ['first.wav', 'second.wav', 'missing.wav'])
        '${directory.path}/$name'
    ];
    for (var index = 0; index < recordings.length; index++) {
      await File(recordings[index]).writeAsBytes([index + 1, 2, 3]);
    }
    repository = _HeldRepository(Directory('${directory.path}/lyrics'));
    final song = await repository.importLyrics(
        recordings.first, utf8.encode(original), 'original.lrc');
    await repository.setDelay(song.recordingId, 350);
    await repository.importLyrics(
        recordings[1], utf8.encode('[00:02.00]Second recording'), 'second.lrc');
    requests = [];
    serveLyrics = false;
    lyricsServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    lyricsServer.listen((request) async {
      requests.add(request.uri);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(serveLyrics
          ? [
              {
                'id': 42,
                'trackName': 'Imported original',
                'artistName': 'Test artist',
                'albumName': 'Test album',
                'duration': 120,
                'instrumental': false,
                'syncedLyrics': original,
                'plainLyrics': 'First original line'
              }
            ]
          : []));
      await request.response.close();
    });
    backend = _MobileBackend();
    player = PlayerController(
        backend: backend,
        storage: File('${directory.path}/player.json'),
        poll: false);
    session = PlayerSession(
        kind: 'main',
        window: null,
        rootId: 'main',
        owner: player,
        karaokeRepository: repository,
        lrclibClient: LrclibClient(
            testBaseUri: Uri.parse('http://127.0.0.1:${lyricsServer.port}')));
    await session.start();
    await player.addFiles(recordings, autoplay: false);
    backend.calls.clear();
  });

  tearDown(() async {
    if (repository.release?.isCompleted == false) {
      repository.release!.complete();
    }
    if (repository.importRelease?.isCompleted == false) {
      repository.importRelease!.complete();
    }
    if (backend.transitionRelease?.isCompleted == false) {
      backend.transitionRelease!.complete();
    }
    await session.closeAll();
    session.dispose();
    player.dispose();
    await lyricsServer.close(force: true);
    await directory.delete(recursive: true);
  });

  void expectNoTransport() {
    expect(
        backend.calls.where((call) =>
            call == 'play' ||
            call == 'pause' ||
            call == 'stop' ||
            call.startsWith('load:') ||
            call.startsWith('seek:') ||
            call.startsWith('native-karaoke:')),
        isEmpty);
  }

  Future<void> playFirst() async {
    await player.play();
    await waitForSession(
        session,
        () =>
            player.karaokeActive &&
            session.karaokeStageSnapshot['busy'] != true);
  }

  test(
      'settings preview alone follows main playback and survives missing lyrics',
      () async {
    await session.showAuxiliary('karaoke');
    expect(session.mobileKaraokeVisible, false);
    await playFirst();
    final prepared = session.karaokeSnapshot['selectedId'];
    backend.calls.clear();
    await session.command('playIndex', {'index': 2});
    await waitForSession(
        session, () => session.karaokeStageSnapshot['busy'] == false);
    expect(session.karaokeStageSnapshot['selectedId'], player.tracks[2].path);
    expect(session.karaokeStageSnapshot['song'], null);
    expect(session.karaokeStageSnapshot['error'], null);
    expect(session.karaokeStageSnapshot['fallback'], 'No lyrics for this song');
    expect(session.karaokeSnapshot['selectedId'], prepared);
    expect(player.playback.status, 'playing');
    await session.command('playIndex', {'index': 1});
    await waitForSession(
        session,
        () =>
            player.karaokeActive &&
            session.karaokeStageSnapshot['busy'] == false);
    expect(session.karaokeStageSnapshot['selectedId'], player.tracks[1].path);
    expect(session.karaokeStageSnapshot['song'], isNotNull);
    expect(session.karaokeSnapshot['selectedId'], prepared);
    expect(backend.calls.where((call) => call == 'pause'), isEmpty);
    backend.calls.clear();
    await session.command('hide', {'panel': 'karaoke'});
    expect(player.karaokeActive, false);
    expect(player.playback.status, 'playing');
    expectNoTransport();
  });

  test(
      'shared stage API activates an already-playing song without reopening it',
      () async {
    await session.command('play');
    await player.seek(const Duration(milliseconds: 4242));
    backend.calls.clear();
    await session.setKaraokeStageVisible(true);
    expect(player.karaokeActive, true);
    expect(
        session.karaokeStageSnapshot['selectedId'], player.tracks.first.path);
    expect(player.playback.positionMs, 4242);
    expectNoTransport();
    await session.setKaraokeStageVisible(false);
    expect(player.karaokeActive, false);
    expect(player.playback.status, 'playing');
    expectNoTransport();
  });

  for (final action in ['switch', 'close']) {
    test('cancelled prep lookup by $action cannot blank the live stage',
        () async {
      await session.setMobileKaraokeVisible(true);
      await playFirst();
      await session.showAuxiliary('karaoke');
      await waitForSession(
          session, () => session.karaokeStageSnapshot['busy'] == false);
      repository.hold(player.tracks.first.locator);
      final preparing = session
          .karaokeAction('chooseTrack', {'id': player.tracks.first.path});
      await repository.entered!.future;
      expect(session.karaokeStageSnapshot['song'], isNotNull);
      if (action == 'switch') {
        await session
            .karaokeAction('chooseTrack', {'id': player.tracks[1].path});
      } else {
        await session.command('hide', {'panel': 'karaoke'});
      }
      repository.release!.complete();
      await preparing;
      expect(
          session.karaokeStageSnapshot['selectedId'], player.tracks.first.path);
      expect(session.karaokeStageSnapshot['song'], isNotNull);
      expect(player.playback.status, 'playing');
      expect(player.karaokeActive, true);
    });
  }

  test('Pause retains the verified cue while late lookup is cancelled',
      () async {
    await session.setMobileKaraokeVisible(true);
    await playFirst();
    final asset = (session.karaokeStageSnapshot['song'] as Map)['assetId'];
    repository.hold(player.tracks.first.locator);
    final pausing = session.command('pause');
    await repository.entered!.future;
    await pausing;
    expect(player.playback.status, 'paused');
    expect((session.karaokeStageSnapshot['song'] as Map)['assetId'], asset);
    repository.release!.complete();
    await Future<void>.delayed(Duration.zero);
    expect((session.karaokeStageSnapshot['song'] as Map)['assetId'], asset);
    expect(player.karaokeActive, true);
    expect(player.playback.status, 'paused');
  });

  test('enabling/opening while stopped never starts audio or pushes settings',
      () async {
    var routes = 0;
    session.onShowMobileAuxiliary = (_) async {
      routes++;
    };
    await session.setMobileKaraokeVisible(true);
    expect(session.mobileKaraokeVisible, true);
    expect(routes, 0);
    expect(player.karaokeActive, false);
    await session.showAuxiliary('karaoke');
    expect(routes, 1);
    expect(session.mobileKaraokeVisible, true);
    expectNoTransport();
    expect(requests, isEmpty);
  });

  test('normal Play activates owned lyrics with exact original and delay',
      () async {
    await session.setMobileKaraokeVisible(true);
    await playFirst();
    expect(backend.calls.where((call) => call == 'play'), hasLength(1));
    expect(backend.calls.where((call) => call == 'pause'), isEmpty);
    expect(backend.calls.where((call) => call.startsWith('native-karaoke:')),
        isEmpty);
    expect(player.playback.status, 'playing');
    expect(player.playback.transitionMode, 'original');
    expect(player.transitionMode, TransitionMode.crossfade);
    final song = session.karaokeStageSnapshot['song'] as Map;
    expect(song['delayMs'], 350);
    expect((song['sheet'] as Map)['originalText'], original);
    expect(requests, isEmpty);
  });

  test(
      'toggle during playback activates in place and off restores latest preference',
      () async {
    await session.command('play');
    await player.seek(const Duration(milliseconds: 5432));
    backend.calls.clear();
    await session.setMobileKaraokeVisible(true);
    expect(player.karaokeActive, true);
    expect(player.playback.status, 'playing');
    expect(player.playback.positionMs, 5432);
    expectNoTransport();
    await player.setTransition(mode: TransitionMode.beatSync, durationMs: 3000);
    expect(player.transitionMode, TransitionMode.beatSync);
    expect(player.playback.transitionMode, 'original');
    await session.setMobileKaraokeVisible(false);
    expect(player.karaokeActive, false);
    expect(player.playback.status, 'playing');
    expect(player.playback.positionMs, 5432);
    expect(player.playback.transitionMode, 'beatSync');
    expectNoTransport();
  });

  test('settings selection and route close cannot replace the active stage',
      () async {
    await session.setMobileKaraokeVisible(true);
    await playFirst();
    final first = player.tracks[0].path;
    final second = player.tracks[1].path;
    final closed = Completer<void>();
    session.onShowMobileAuxiliary = (_) => closed.future;
    final route = session.showAuxiliary('karaoke');
    await waitForSession(
        session, () => (session.data['auxVisible'] as Map)['karaoke'] == true);
    await session.karaokeAction('chooseTrack', {'id': second});
    expect(session.karaokeSnapshot['selectedId'], second);
    expect(session.karaokeStageSnapshot['selectedId'], first);
    expect((session.karaokeStageSnapshot['song'] as Map)['delayMs'], 350);
    backend.calls.clear();
    closed.complete();
    await route;
    expect(session.mobileKaraokeVisible, true);
    expect(player.karaokeActive, true);
    expect(player.playback.status, 'playing');
    expectNoTransport();
  });

  test('Stop and off during held lyric verification never issue a late Play',
      () async {
    await session.command('play');
    repository.hold(player.tracks.first.locator);
    backend.calls.clear();
    final enabling = session.setMobileKaraokeVisible(true);
    await repository.entered!.future;
    await session.command('stop');
    await session.setMobileKaraokeVisible(false);
    repository.release!.complete();
    await enabling;
    expect(player.playback.status, 'stopped');
    expect(player.karaokeActive, false);
    expect(session.mobileKaraokeVisible, false);
    expect(backend.calls.where((call) => call == 'play'), isEmpty);
    expect(
        backend.calls.where((call) => call.startsWith('transition:')), isEmpty);
  });

  test('Next supersedes held verification and keeps the new recording on stage',
      () async {
    await session.command('play');
    repository.hold(player.tracks.first.locator);
    final enabling = session.setMobileKaraokeVisible(true);
    await repository.entered!.future;
    backend.nextReply = Playback(
        path: player.tracks[1].path,
        status: 'playing',
        positionMs: 900,
        durationMs: 120000);
    backend.calls.clear();
    await session.command('next');
    await waitForSession(
        session,
        () =>
            player.karaokeActive &&
            session.karaokeStageSnapshot['busy'] != true);
    repository.release!.complete();
    await enabling;
    expect(session.karaokeStageSnapshot['selectedId'], player.tracks[1].path);
    final song = session.karaokeStageSnapshot['song'] as Map;
    expect(
        (song['sheet'] as Map)['originalText'], '[00:02.00]Second recording');
    expect(player.playback.positionMs, 900);
    expect(backend.calls.where((call) => call == 'play' || call == 'pause'),
        isEmpty);
  });

  test(
      'Stop while transition entry is pending cannot pause or resume after Stop',
      () async {
    await session.command('play');
    final entered = backend.transitionEntered = Completer<void>();
    final release = backend.transitionRelease = Completer<void>();
    backend.calls.clear();
    final enabling = session.setMobileKaraokeVisible(true);
    await entered.future;
    final stopped = session.command('stop');
    final hidden = session.setMobileKaraokeVisible(false);
    release.complete();
    await Future.wait([enabling, stopped, hidden]);
    expect(player.playback.status, 'stopped');
    expect(player.karaokeActive, false);
    expect(player.playback.transitionMode, 'crossfade');
    expect(backend.calls.where((call) => call == 'play' || call == 'pause'),
        isEmpty);
  });

  test('missing and remote lyrics fall back passively while normal music plays',
      () async {
    await session.setMobileKaraokeVisible(true);
    await session.command('playIndex', {'index': 2});
    await waitForSession(
        session, () => session.karaokeStageSnapshot['busy'] != true);
    expect(player.playback.status, 'playing');
    expect(player.karaokeActive, false);
    expect(session.karaokeStageSnapshot['song'], null);
    expect(session.karaokeStageSnapshot['fallback'], 'No lyrics for this song');
    await player.addSource(
        MediaSource.remote('https://example.invalid/music.mp3'),
        mode: SourceAddMode.appendAndPlay);
    await waitForSession(
        session,
        () =>
            session.karaokeStageSnapshot['fallback'] ==
            'No lyrics for this song');
    expect(player.playback.status, 'playing');
    expect(player.karaokeActive, false);
    expect(session.karaokeStageSnapshot['song'], null);
    expect(requests, isEmpty);
    expect(backend.calls.where((call) => call == 'pause'), isEmpty);
  });

  test('saving another settings recording leaves the active stage intact',
      () async {
    await session.setMobileKaraokeVisible(true);
    await playFirst();
    await session.showAuxiliary('karaoke');
    final selected = player.tracks[2].path;
    final active = player.tracks.first.path;
    await session.karaokeAction('chooseTrack', {'id': selected});
    serveLyrics = true;
    await session.searchKaraokeLyrics(selected, 'Imported original');
    final preview = await session.previewKaraokeLyrics(selected, 42);
    repository.lookups.clear();
    backend.calls.clear();
    await session.saveKaraokeLyrics(selected, 42, preview['ticket'] as int);
    expect(session.karaokeSnapshot['selectedId'], selected);
    expect(session.karaokeSnapshot['song'], isNotNull);
    expect(session.karaokeStageSnapshot['selectedId'], active);
    expect(session.karaokeStageSnapshot['busy'], false);
    final song = session.karaokeStageSnapshot['song'] as Map;
    expect(song['delayMs'], 350);
    expect((song['sheet'] as Map)['originalText'], original);
    expect(repository.lookups, isEmpty,
        reason: 'Saving another recording cannot reverify the playing source.');
    expect(player.karaokeActive, true);
    expect(player.playback.status, 'playing');
    expectNoTransport();
  });

  for (final interrupt in ['stop', 'off']) {
    test('$interrupt during held explicit import cannot start or resume music',
        () async {
      await session.setMobileKaraokeVisible(true);
      await session.command('playIndex', {'index': 2});
      await waitForSession(
          session, () => session.karaokeStageSnapshot['busy'] != true);
      await session.showAuxiliary('karaoke');
      final trackId = player.tracks[2].path;
      await session.karaokeAction('chooseTrack', {'id': trackId});
      serveLyrics = true;
      await session.searchKaraokeLyrics(trackId, 'Imported original');
      final preview = await session.previewKaraokeLyrics(trackId, 42);
      repository.importEntered = Completer<void>();
      repository.importRelease = Completer<void>();
      backend.calls.clear();
      final saving =
          session.saveKaraokeLyrics(trackId, 42, preview['ticket'] as int);
      final result =
          expectLater(saving, throwsA(isA<KaraokeCancelledException>()));
      await repository.importEntered!.future;
      if (interrupt == 'stop') {
        await session.command('stop');
      } else {
        await session.setMobileKaraokeVisible(false);
        // Settings itself contains a stage. Close its last remaining consumer.
        await session.command('hide', {'panel': 'karaoke'});
      }
      repository.importRelease!.complete();
      await result;
      expect(player.karaokeActive, false);
      expect(
          player.playback.status, interrupt == 'stop' ? 'stopped' : 'playing');
      expect(backend.calls.where((call) => call == 'play' || call == 'pause'),
          isEmpty);
      expect(requests, hasLength(1),
          reason: 'Only the user-requested search may contact LRCLIB.');
    });
  }
}
