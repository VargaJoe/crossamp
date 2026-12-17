import 'dart:async';
import 'dart:io';
import 'package:cross_amp/services/android_runtime.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/playlist_codec.dart';
import 'package:cross_amp/services/visualization_library.dart';
import 'package:cross_amp/services/visualization_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledAndroidOwner extends NativeAudioBackend {
  Playback state = const Playback(
      path: '/managed/current.wav',
      title: 'Current',
      status: 'playing',
      positionMs: 1200,
      durationMs: 90000);
  final events = <String>[];
  String? failingCommand;
  bool snapshotFails = false, pauseFails = false;
  Completer<void>? nextEntered, nextGate;

  Playback _status(String status, {String? path}) => state = Playback(
      path: path ?? state.path,
      title: path == null ? state.title : 'Next',
      status: status,
      positionMs: state.positionMs,
      durationMs: state.durationMs);

  Future<Playback> _start(String command) async {
    events.add(command);
    if (command == 'next') {
      nextEntered?.complete();
      await nextGate?.future;
    }
    if (failingCommand == command) {
      throw StateError('Cannot decode selected track');
    }
    return _status('playing',
        path: command == 'play' ? null : '/managed/next.wav');
  }

  @override
  Future<Playback> play() => _start('play');
  @override
  Future<Playback> next() => _start('next');
  @override
  Future<Playback> previous() => _start('previous');
  @override
  Future<Playback> pause() async {
    events.add('pause');
    if (pauseFails) throw StateError('Owner pause unavailable');
    return state.status == 'playing' ? _status('paused') : state;
  }

  @override
  Future<Playback> stop() async => _status('stopped');
  @override
  Future<Playback> snapshot() async {
    if (snapshotFails) throw StateError('Owner snapshot unavailable');
    return state;
  }
}

/// A controllable platform peer: tests can revoke a granted start while the
/// actual backend/controller path is awaiting native source preparation.
class _AndroidFocusPeer {
  int permit = 0;
  bool focused = false;
  final revoked = <int>{};
  Playback state = const Playback();
  final published = <Playback>[];

  void _publish(Map arguments) {
    final actual = Playback.fromJson(Map<String, dynamic>.from(arguments));
    if (actual.status == 'playing' && !focused) return;
    state = actual;
    published.add(actual);
    if (actual.status != 'playing') focused = false;
  }

  Future<dynamic> handle(MethodCall call) async {
    switch (call.method) {
      case 'preparePlayback':
        focused = true;
        return ++permit;
      case 'finishPlayback':
        final args = call.arguments as Map;
        if (revoked.contains(args['permit']) || !focused) return false;
        _publish(args['playback'] as Map);
        return true;
      case 'playback':
      case 'cancelPlayback':
        _publish(call.arguments as Map);
        return null;
      case 'releaseFocus':
        focused = false;
        return null;
      default:
        throw MissingPluginException(call.method);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<PlayerController> controller(
      _ControlledAndroidOwner native, _AndroidFocusPeer platform) async {
    messenger.setMockMethodCallHandler(AndroidRuntime.channel, platform.handle);
    final directory =
        await Directory.systemTemp.createTemp('crossamp-android-focus-');
    final owner = PlayerController(
        backend: AndroidAudioBackend(nativeBackend: native),
        storage: File('${directory.path}/player.json'),
        poll: false)
      ..tracks = [
        TrackItem('/managed/current.wav', 'Current'),
        TrackItem('/managed/next.wav', 'Next')
      ]
      ..currentIndex = 0
      ..playback = native.state;
    owner.addListener(() => unawaited(AndroidRuntime.update(owner.playback)));
    addTearDown(() async {
      owner.dispose();
      messenger.setMockMethodCallHandler(AndroidRuntime.channel, null);
      await directory.delete(recursive: true);
    });
    return owner;
  }

  test('SAF-exported playlists keep managed locators across document copies',
      () {
    const locator = '/data/user/0/example/files/imports/package/song.mp3';
    const codec = PlaylistCodec();
    final bytes = codec.encode([TrackItem(locator, 'Song', 2000)],
        destinationPath: '/data/user/0/example/files/playlist.m3u8',
        relativeLocalPaths: false);
    final restored = codec.decode(bytes,
        sourcePath:
            '/data/user/0/example/files/imports/new-document/playlist.m3u8');
    expect(restored.single.locator, locator);
  });

  test('focus denial prevents reaching the native play bridge', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(AndroidRuntime.channel, (call) async {
      calls.add(call.method);
      throw PlatformException(code: 'audio_focus', message: 'Denied');
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(AndroidRuntime.channel, null));
    await expectLater(
        AndroidAudioBackend().play(), throwsA(isA<PlatformException>()));
    expect(calls, ['preparePlayback']);
  });

  for (final command in ['next', 'previous']) {
    test('failed $command keeps the current audible owner focused', () async {
      final native = _ControlledAndroidOwner()..failingCommand = command;
      final platform = _AndroidFocusPeer();
      final owner = await controller(native, platform);
      await (command == 'next' ? owner.next() : owner.previous());
      await Future<void>.delayed(Duration.zero);
      expect(owner.error, contains('Cannot decode selected track'));
      expect(native.state.path, '/managed/current.wav');
      expect(native.state.status, 'playing');
      expect(platform.focused, isTrue);
      expect(platform.state.status, 'playing');
      expect(platform.published.any((state) => state.status == 'stopped'),
          isFalse);
    });
  }

  test('unreadable failure snapshot pauses before surrendering focus',
      () async {
    final native = _ControlledAndroidOwner()
      ..failingCommand = 'next'
      ..snapshotFails = true;
    final platform = _AndroidFocusPeer();
    final owner = await controller(native, platform);
    await owner.next();
    await Future<void>.delayed(Duration.zero);
    expect(native.state.status, 'paused');
    expect(platform.focused, isFalse);
    expect(platform.state.status, 'paused');
    expect(platform.published.last.path, '/managed/current.wav');
    native.snapshotFails = false;
    await owner.pollNow();
    expect(owner.playback.status, 'paused');
  });

  test('unknown failed owner retains focus until a confirmed Pause', () async {
    final native = _ControlledAndroidOwner()
      ..failingCommand = 'next'
      ..snapshotFails = true
      ..pauseFails = true;
    final platform = _AndroidFocusPeer();
    final owner = await controller(native, platform);
    await owner.next();
    await Future<void>.delayed(Duration.zero);
    expect(native.state.status, 'playing');
    expect(platform.focused, isTrue);
    expect(platform.state.status, 'playing');
    native.pauseFails = false;
    await owner.pause();
    await Future<void>.delayed(Duration.zero);
    expect(native.state.status, 'paused');
    expect(platform.state.status, 'paused');
    expect(platform.focused, isFalse);
  });

  test('focus loss during a paused Next rolls back its later native Play',
      () async {
    final native = _ControlledAndroidOwner()
      ..state = const Playback(
          path: '/managed/current.wav', title: 'Current', status: 'paused')
      ..nextEntered = Completer<void>()
      ..nextGate = Completer<void>();
    final platform = _AndroidFocusPeer();
    final owner = await controller(native, platform);
    final pending = owner.next();
    await native.nextEntered!.future;
    platform.revoked.add(platform.permit);
    platform.focused = false;
    // The platform's immediate native pause can precede decoder completion.
    await native.pause();
    native.nextGate!.complete();
    await pending;
    await Future<void>.delayed(Duration.zero);
    expect(native.state.status, 'paused');
    expect(owner.playback.status, 'paused');
    expect(owner.playback.path, '/managed/next.wav');
    expect(platform.state.status, 'paused');
    expect(
        platform.published.any((state) => state.status == 'playing'), isFalse);
  });

  test('queued interruption precedes a later explicit Play', () async {
    final native = _ControlledAndroidOwner()
      ..nextEntered = Completer<void>()
      ..nextGate = Completer<void>();
    final platform = _AndroidFocusPeer();
    final owner = await controller(native, platform);
    final pending = owner.next();
    await native.nextEntered!.future;
    platform.revoked.add(platform.permit);
    platform.focused = false;
    await native.pause();
    // CrossAmpMediaService sends this at loss time, while Next is still queued.
    final interrupt = owner.pause();
    final explicitPlay = owner.play();
    native.nextGate!.complete();
    await Future.wait([pending, interrupt, explicitPlay]);
    await Future<void>.delayed(Duration.zero);
    expect(native.state.status, 'playing');
    expect(owner.playback.status, 'playing');
    expect(platform.focused, isTrue);
    expect(platform.state.status, 'playing');
    expect(native.events.last, 'play');
    expect(platform.published.any((state) => state.status == 'paused'), isTrue);
  });

  test('nested mobile dialogs retain hide requests while restoring visibility',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-mobile-dialog-');
    const channel = MethodChannel('crossamp/test-mobile-renderer');
    final visibility = <int>[];
    var sequence = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'command') {
        final args = call.arguments as Map;
        if (args['op'] == 4) visibility.add(args['a'] as int);
        return ++sequence;
      }
      return null;
    });
    final session =
        PlayerSession(kind: 'main', window: null, rootId: '', owner: null);
    final renderer = VisualizationService(
        storage: File('${directory.path}/settings.json'),
        library:
            VisualizationLibrary(root: directory, bundledDirectory: directory),
        channel: channel);
    session.visualizations = renderer;
    addTearDown(() async {
      session.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    });
    await renderer.suspend(true);
    await renderer.open();
    await session.setMobileVisualizationVisible(true);
    expect(visibility.last, 1);
    await session.withReadableDialog(() async {
      expect(visibility.last, 0);
      await session.withReadableDialog(() async {
        await session.setMobileVisualizationVisible(true);
        expect(visibility.last, 0);
      });
      expect(visibility.last, 0);
    });
    expect(visibility.last, 1);
    await session.withReadableDialog(() async {
      await session.setMobileVisualizationVisible(false);
    });
    expect(visibility.last, 0);
  });
}
