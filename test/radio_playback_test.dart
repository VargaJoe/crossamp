import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

class OfflinePlayBackend extends FakeAudioBackend {
  bool offline = false;
  Completer<void>? playGate, playStarted;
  @override
  Future<Playback> play() async {
    playStarted?.complete();
    await playGate?.future;
    if (offline) throw StateError('Radio offline');
    return super.play();
  }
}

void main() {
  late Directory dir;
  late FakeAudioBackend backend;
  late PlayerController player;
  final radio = MediaSource.remote('https://example.test/radio');
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('crossamp-radio-play-');
    backend = FakeAudioBackend();
    player = PlayerController(
        backend: backend,
        storage: File('${dir.path}/player.json'),
        poll: false,
        radioRetryDelays: const [
          Duration(milliseconds: 20),
          Duration(milliseconds: 30)
        ]);
    await player.initialize();
  });
  tearDown(() async {
    player.dispose();
    await dir.delete(recursive: true);
  });
  Future<void> disconnected() async {
    backend.state =
        Playback(path: radio.wire, status: 'ended', error: 'Connection lost');
    await player.pollNow();
  }

  Future<void> until(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (!done() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue);
  }

  test(
      'named direct station survives ICY updates, duplicates and idle restoration',
      () async {
    await player.addSource(radio, title: 'My station');
    final identity = player.tracks.single.path;
    backend.state = Playback(
        path: identity,
        title: 'Network name',
        streamTitle: 'Artist – Song',
        status: 'playing');
    await player.pollNow();
    expect(player.tracks.single.title, 'My station');
    expect(player.playback.title, 'My station • Artist – Song');
    expect(player.playback.durationMs, 0);
    await player.addSource(radio,
        title: 'Other name', mode: SourceAddMode.appendKeepState);
    expect(player.tracks.single.path, identity);
    expect(player.tracks.single.title, 'My station');
    await player.save();
    final data = jsonDecode(await player.storage.readAsString()) as Map;
    expect(data.containsKey('radioConnectionState'), isFalse);
    expect(jsonEncode(data).contains('Artist – Song'), isFalse);
    final fresh = PlayerController(
        backend: FakeAudioBackend(), storage: player.storage, poll: false);
    await fresh.initialize();
    expect(fresh.tracks.single.title, 'My station');
    expect(fresh.playback.status, 'stopped');
    expect(fresh.radioConnectionState, isNull);
    fresh.dispose();
  });

  test(
      'live failure reconnects through same backend and stops at bounded budget',
      () async {
    await player.addSource(radio, title: 'Station');
    backend.calls.clear();
    backend.failingPath = radio.wire;
    await disconnected();
    expect(player.radioConnectionState, startsWith('Reconnecting'));
    await until(
        () => player.radioConnectionState?.startsWith('Disconnected') == true);
    expect(backend.calls.where((c) => c == 'load:${radio.wire}'), hasLength(2));
    await player.pollNow();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(backend.calls.where((c) => c == 'load:${radio.wire}'), hasLength(2));
    backend.failingPath = null;
    await player.play();
    expect(player.radioConnectionState, 'Connected');
  });

  for (final command in [
    'stop',
    'pause',
    'next',
    'previous',
    'clear',
    'load'
  ]) {
    test('$command cancels a waiting reconnect', () async {
      await player.addSource(radio);
      await disconnected();
      backend.calls.clear();
      switch (command) {
        case 'stop':
          await player.stop();
        case 'pause':
          await player.pause();
        case 'next':
          await player.next();
        case 'previous':
          await player.previous();
        case 'clear':
          await player.clear();
        case 'load':
          await player.addSource(MediaSource.remote(
              'https://example.test/finite',
              kind: SourceKind.httpMedia));
      }
      final afterCommand =
          backend.calls.where((c) => c == 'load:${radio.wire}').length;
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(backend.calls.where((c) => c == 'load:${radio.wire}'),
          hasLength(afterCommand));
    });
  }

  test('Stop invalidates in-flight retry before its Play continuation',
      () async {
    await player.addSource(radio);
    backend.calls.clear();
    backend.loadGate = Completer<void>();
    backend.loadStarted = Completer<void>();
    await disconnected();
    await backend.loadStarted!.future.timeout(const Duration(seconds: 3));
    final stopping = player.stop();
    backend.loadGate!.complete();
    await stopping;
    expect(backend.calls.where((c) => c == 'play'), isEmpty);
    expect(player.playback.status, 'stopped');
    expect(player.radioConnectionState, isNull);
  });

  test('initial failed radio retains retry while previous finite source plays',
      () async {
    await player.addSource(MediaSource.remote('https://example.test/file',
        kind: SourceKind.httpMedia));
    backend.failingPath = radio.wire;
    await player.addSource(radio, title: 'Requested radio');
    expect(player.radioConnectionState, startsWith('Reconnecting'));
    await player.pollNow();
    expect(player.radioConnectionState, startsWith('Reconnecting'));
    backend.failingPath = null;
    await until(() =>
        player.playback.path == radio.wire &&
        player.playback.status == 'playing');
    expect(player.tracks.last.title, 'Requested radio');
  });

  test('explicit Play failure restarts a bounded retry budget', () async {
    final offline = OfflinePlayBackend();
    player.dispose();
    player = PlayerController(
        backend: offline,
        storage: File('${dir.path}/other.json'),
        poll: false,
        radioRetryDelays: const [Duration(milliseconds: 20)]);
    await player.addSource(radio);
    offline.state =
        Playback(path: radio.wire, status: 'ended', error: 'Offline');
    offline.offline = true;
    await player.play();
    expect(player.radioConnectionState, startsWith('Reconnecting'));
    await until(
        () => player.radioConnectionState?.startsWith('Disconnected') == true);
    expect(offline.calls.where((c) => c == 'load:${radio.wire}'), hasLength(2));
  });

  test('Stop during explicit live Play cannot rearm stale connection state',
      () async {
    final delayed = OfflinePlayBackend();
    player.dispose();
    player = PlayerController(
        backend: delayed,
        storage: File('${dir.path}/delayed.json'),
        poll: false);
    await player.addSource(radio);
    await player.stop();
    delayed.playGate = Completer<void>();
    delayed.playStarted = Completer<void>();
    final playing = player.play();
    await delayed.playStarted!.future;
    final stopping = player.stop();
    delayed.playGate!.complete();
    await playing;
    await stopping;
    expect(player.playback.status, 'stopped');
    expect(player.radioConnectionState, isNull);
  });

  test('finite HTTP ending retains seek and never triggers radio reconnect',
      () async {
    final finite = MediaSource.remote('https://example.test/file',
        kind: SourceKind.httpMedia);
    await player.addSource(finite);
    backend.state = Playback(
        path: finite.wire, status: 'ended', durationMs: 120000, error: 'Ended');
    await player.pollNow();
    backend.calls.clear();
    await player.seek(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(backend.calls, ['seek:2000']);
    expect(player.radioConnectionState, isNull);
  });
}
