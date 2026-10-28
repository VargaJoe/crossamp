import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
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
    await audio.load(audio.queued[(current + 1) % audio.queued.length]);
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
  var grantFocus = true;
  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('crossamp-android-stream-');
    native = _NativeOwner();
    backend = AndroidAudioBackend(nativeBackend: native);
    controller = PlayerController(
        backend: backend,
        storage: File('${directory.path}/player.json'),
        poll: false);
    platformCalls.clear();
    grantFocus = true;
    messenger.setMockMethodCallHandler(AndroidRuntime.channel, (call) async {
      platformCalls.add(call.method);
      return switch (call.method) {
        'preparePlayback' => grantFocus ? 1 : null,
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

  test('restored mixed queue retains remote occurrence and starts only on Play',
      () async {
    final tracks = [
      const TrackItem('/managed/a.wav', 'A', 1000, '', '', true),
      TrackItem.occurrence(
          TrackItem.fromSource(
              MediaSource.remote('https://example.test/radio'), 'Saved radio'),
          'radio-row'),
      const TrackItem('/managed/b.wav', 'B', 1000, '', '', true),
    ];
    await controller.storage.writeAsString(jsonEncode({
      'tracks': tracks.map((t) => t.toJson()).toList(),
      'currentIndex': 1,
    }));
    await controller.initialize();
    expect(native.audio.queued, tracks.map((t) => t.path));
    expect(native.audio.calls.where((c) => c.startsWith('load:')), isEmpty);
    expect(native.audio.calls, isNot(contains('play')));
    expect(controller.error, isNull);
    await controller.play();
    expect(controller.currentIndex, 1);
    expect(controller.playback.path, tracks[1].path);
    expect(controller.playback.status, 'playing');
    await controller.next();
    expect(controller.currentIndex, 2);
    await controller.toggleRepeat();
    await controller.toggleShuffle();
    expect(native.audio.queued, tracks.map((t) => t.path));
    await controller.save();
    final saved = jsonDecode(await controller.storage.readAsString()) as Map;
    expect((saved['tracks'] as List)[1]['queueId'], 'radio-row');
  });

  for (final mode in SourceAddMode.values) {
    test('Android playlist $mode preserves and can start its remote first row',
        () async {
      final imported = const PlaylistCodec().decode(
          utf8.encode('#EXTM3U\n#EXTINF:-1,Radio\nhttps://example.test/radio\n'
              '#EXTINF:1,Local\nC:\\Music\\a.wav\n'),
          sourcePath: r'C:\Music\mixed.m3u8');
      await controller.importTracks(imported, mode: mode);
      expect(controller.tracks.length, 2);
      expect(native.audio.queued, controller.tracks.map((t) => t.path));
      if (mode == SourceAddMode.appendKeepState) {
        expect(native.audio.calls, isNot(contains('play')));
        await controller.playIndex(0);
      }
      expect(controller.currentIndex, 0);
      expect(controller.playback.status, 'playing');
      expect(controller.error, isNull);
    });
  }

  test('remote start honors focus denial; Stop releases the same owner permit',
      () async {
    final remote = MediaSource.remote('https://example.test/file.mp3',
            kind: SourceKind.httpMedia)
        .wire;
    await backend.load(remote);
    grantFocus = false;
    await expectLater(backend.play(), throwsA(isA<PlatformException>()));
    expect(native.audio.calls, isNot(contains('play')));
    grantFocus = true;
    await backend.play();
    await backend.stop();
    expect(native.audio.state.status, 'stopped');
    expect(
        platformCalls,
        containsAllInOrder([
          'preparePlayback',
          'preparePlayback',
          'finishPlayback',
          'cancelPlayback'
        ]));
  });

  test('stream action offers add mode and the working Android URL dialog',
      () async {
    final session = PlayerSession(
        kind: 'main', window: null, rootId: 'main', owner: controller);
    addTearDown(session.dispose);
    var dialogs = 0;
    session.onChooseAddMode = () async => SourceAddMode.appendKeepState;
    session.onAddStream = (mode) async {
      expect(mode, SourceAddMode.appendKeepState);
      dialogs++;
    };
    await session.command('stream');
    expect(dialogs, 1);
    expect(backend.supportsRemoteSources, isTrue);
  });

  test(
      'ICY title reaches playback and platform JSON without renaming the saved station',
      () async {
    await controller.importTracks([
      TrackItem.occurrence(
          TrackItem.fromSource(
              MediaSource.remote('https://example.test/radio'), 'My station'),
          'my-station')
    ], mode: SourceAddMode.appendKeepState);
    final path = controller.tracks.single.path;
    native.audio.state = Playback(
        path: path,
        title: 'example.test',
        streamTitle: 'Artist – Song',
        status: 'playing');
    await controller.pollNow();
    expect(controller.playback.title, 'My station • Artist – Song');
    expect(controller.tracks.single.title, 'My station');
    expect(Playback.fromJson(controller.playback.toJson()).streamTitle,
        'Artist – Song');
    await AndroidRuntime.update(controller.playback);
    expect(platformCalls.last, 'playback');
    native.audio.state =
        Playback(path: path, title: 'example.test', status: 'playing');
    await controller.pollNow();
    expect(controller.playback.streamTitle, isNull);
    expect(controller.playback.title, 'My station');
    expect(controller.tracks.single.title, 'My station');
  });
}
