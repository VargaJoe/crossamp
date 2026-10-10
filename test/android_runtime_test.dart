import 'dart:io';
import 'package:cross_amp/services/android_runtime.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/playlist_codec.dart';
import 'package:cross_amp/services/visualization_library.dart';
import 'package:cross_amp/services/visualization_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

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
