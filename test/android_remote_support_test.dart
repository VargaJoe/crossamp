import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/android_runtime.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/playlist_codec.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

class _NativeOwner extends NativeAudioBackend {
  final audio = FakeAudioBackend();
  @override
  Future<Playback> load(String path) => audio.load(path);
  @override
  Future<Playback> play() => audio.play();
  @override
  Future<Playback> pause() => audio.pause();
  @override
  Future<Playback> stop() => audio.stop();
  @override
  Future<Playback> snapshot() => audio.snapshot();
  @override
  Future<Playback> queue(List<String> paths, bool shuffle, bool repeat) =>
      audio.queue(paths, shuffle, repeat);
  @override
  Future<Playback> volume(double value) => audio.volume(value);
  @override
  Future<Playback> balance(double value) async => audio.state;
  @override
  Future<Playback> equalizer(bool enabled, double preamp, List<double> bands) =>
      audio.equalizer(enabled, preamp, bands);
  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) =>
      audio.transition(mode, durationMs);
  @override
  Future<List<TrackMetadataProbe>> probe(List<String> paths) =>
      audio.probe(paths);
  @override
  Future<Playback> next() async {
    final current = audio.queued.indexOf(audio.state.path);
    final index = (current + 1) % audio.queued.length;
    await audio.load(audio.queued[index]);
    return audio.play();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;
  late _NativeOwner native;
  late AndroidAudioBackend backend;
  late PlayerController controller;
  final platformCalls = <String>[];

  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('crossamp-android-remote-');
    native = _NativeOwner();
    backend = AndroidAudioBackend(nativeBackend: native);
    controller = PlayerController(
        backend: backend,
        storage: File('${directory.path}/player.json'),
        poll: false);
    platformCalls.clear();
    messenger.setMockMethodCallHandler(AndroidRuntime.channel, (call) async {
      platformCalls.add(call.method);
      return switch (call.method) {
        'preparePlayback' => 1,
        'finishPlayback' => true,
        _ => null,
      };
    });
  });
  tearDown(() async {
    controller.dispose();
    messenger.setMockMethodCallHandler(AndroidRuntime.channel, null);
    await directory.delete(recursive: true);
  });

  test('restored mixed queue stays intact and local Next skips remote entries',
      () async {
    final tracks = [
      const TrackItem('/managed/a.wav', 'A', 1000, '', '', true),
      TrackItem.occurrence(
          TrackItem.fromSource(
              MediaSource.remote('https://example.test/radio'), 'Saved radio'),
          'saved-remote'),
      const TrackItem('/managed/b.wav', 'B', 1000, '', '', true),
    ];
    await controller.storage.writeAsString(jsonEncode({
      'tracks': tracks.map((track) => track.toJson()).toList(),
      'currentIndex': 1,
    }));
    await controller.initialize();
    expect(controller.tracks.map((track) => track.path),
        tracks.map((track) => track.path));
    expect(native.audio.queued, ['/managed/a.wav', '/managed/b.wav']);
    expect(
        native.audio.calls.where((call) => call.startsWith('load:')), isEmpty);
    expect(native.audio.calls, isNot(contains('play')));
    expect(controller.error, contains('unavailable in this Android release'));
    expect(controller.currentIndex, 1);

    await controller.playIndex(1);
    expect(controller.currentIndex, 1);
    expect(
        native.audio.calls.where((call) => call.startsWith('load:')), isEmpty);
    expect(platformCalls, isEmpty);
    await controller.play();
    expect(controller.playback.path, '/managed/b.wav');
    expect(controller.currentIndex, 2);
    await controller.playIndex(0);
    await controller.next();
    expect(controller.playback.status, 'playing');
    expect(controller.playback.path, '/managed/b.wav');
    expect(controller.currentIndex, 2);
    await controller.toggleShuffle();
    await controller.toggleRepeat();
    expect(native.audio.queued, ['/managed/a.wav', '/managed/b.wav']);
    await controller.save();
    final saved = jsonDecode(await controller.storage.readAsString()) as Map;
    expect((saved['tracks'] as List)[1]['queueId'], 'saved-remote');
    expect((saved['tracks'] as List)[1]['source']['locator'],
        'https://example.test/radio');
  });

  test('playlist import retains remote rows without loading or starting them',
      () async {
    final imported = const PlaylistCodec().decode(
        utf8.encode('#EXTM3U\n#EXTINF:-1,Radio\nhttps://example.test/radio\n'
            '#EXTINF:1,Local\nC:\\Music\\a.wav\n'),
        sourcePath: r'C:\Music\mixed.m3u8');
    await controller.importTracks(imported,
        mode: SourceAddMode.appendKeepState);
    expect(controller.tracks.length, 2);
    expect(controller.tracks.first.source.isRemote, isTrue);
    expect(native.audio.queued.length, 1);
    expect(native.audio.queued.single, controller.tracks.last.path);
    expect(
        native.audio.calls.where((call) => call.startsWith('load:')), isEmpty);
    expect(native.audio.calls, isNot(contains('play')));
    expect(controller.error, contains('Remote playlist entries are kept'));
    final before = controller.tracks.map((track) => track.path).toList();
    await controller.addSource(MediaSource.remote('https://example.test/other'),
        mode: SourceAddMode.replaceAndPlay);
    expect(controller.tracks.map((track) => track.path), before);
    expect(native.audio.calls, isNot(contains('play')));
  });

  for (final mode in [
    SourceAddMode.replaceAndPlay,
    SourceAddMode.appendAndPlay
  ]) {
    test('$mode starts imported local media after preserved remote rows',
        () async {
      await controller.importTracks([
        TrackItem.fromSource(
            MediaSource.remote('https://example.test/radio'), 'Radio'),
        const TrackItem('/managed/a.wav', 'A', 1000, '', '', true),
      ], mode: mode);
      expect(controller.tracks.length, 2);
      expect(controller.tracks.first.source.isRemote, isTrue);
      expect(controller.playback.path, controller.tracks.last.path);
      expect(controller.playback.status, 'playing');
      expect(native.audio.queued, [controller.tracks.last.path]);
      expect(controller.error, contains('unavailable in this Android release'));
    });
  }

  for (final previous in [false, true]) {
    test(
        'idle remote selection ${previous ? 'Previous' : 'Next'} keeps row order',
        () async {
      controller.tracks = [
        const TrackItem('/managed/a.wav', 'A', 1000, '', '', true),
        TrackItem.fromSource(
            MediaSource.remote('https://example.test/radio'), 'Radio'),
        const TrackItem('/managed/b.wav', 'B', 1000, '', '', true),
      ];
      controller.currentIndex = 1;
      await controller.initialize();
      await (previous ? controller.previous() : controller.next());
      expect(controller.currentIndex, previous ? 0 : 2);
      expect(controller.playback.path,
          previous ? '/managed/a.wav' : '/managed/b.wav');
      expect(controller.tracks.length, 3);
    });
  }

  test('Android backend rejects remote loads and resume before decoding',
      () async {
    final remote = TrackItem.occurrence(
            TrackItem.fromSource(
                MediaSource.remote('https://example.test/file.mp3',
                    kind: SourceKind.httpMedia),
                'Remote'),
            'remote-row')
        .path;
    await expectLater(backend.load(remote), throwsUnsupportedError);
    expect(platformCalls, isEmpty);
    native.audio.state = Playback(path: remote, status: 'paused');
    await expectLater(backend.play(), throwsUnsupportedError);
    await backend.queue([remote, '/managed/a.wav'], true, true);
    expect(native.audio.queued, ['/managed/a.wav']);
    expect(
        native.audio.calls.where((call) => call.startsWith('load:')), isEmpty);
    expect(native.audio.calls, isNot(contains('play')));
    expect(platformCalls, containsAll(['preparePlayback', 'finishPlayback']));
  });

  test('a remote-only imported queue remains saved and cannot start or advance',
      () async {
    await controller.importTracks([
      TrackItem.fromSource(
          MediaSource.remote('https://example.test/radio'), 'Radio'),
    ], mode: SourceAddMode.appendKeepState);
    expect(controller.tracks.single.title, 'Radio');
    expect(native.audio.queued, isEmpty);
    for (final action in [
      controller.play,
      controller.next,
      controller.previous,
    ]) {
      await action();
      expect(controller.error, contains('unavailable in this Android release'));
    }
    expect(native.audio.calls, isNot(contains('play')));
    expect(platformCalls, isEmpty);
    await controller.save();
    final saved = jsonDecode(await controller.storage.readAsString()) as Map;
    expect((saved['tracks'] as List).length, 1);
  });

  test('Android stream action explains availability before offering add modes',
      () async {
    final session = PlayerSession(
        kind: 'main', window: null, rootId: 'main', owner: controller);
    addTearDown(session.dispose);
    final messages = <String>[];
    var modeOffers = 0, streamDialogs = 0;
    session.onShowMessage = (message) async => messages.add(message);
    session.onChooseAddMode = () async {
      modeOffers++;
      return SourceAddMode.appendKeepState;
    };
    session.onAddStream = (_) async => streamDialogs++;
    expect(session.buildSourceMenu().items![2].label,
        'Streams unavailable on Android…');
    await session.command('stream');
    expect(messages.single, contains('Open local audio files'));
    expect(modeOffers, 0);
    expect(streamDialogs, 0);
    expect(controller.tracks, isEmpty);
    expect(native.audio.calls, isEmpty);
  });
}
