import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:flutter/material.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'player_controller_test.dart' show FakeAudioBackend;
import 'skin_panels_test.dart' show mainPanel;

class DialogResizeSession extends PlayerSession {
  DialogResizeSession(PlayerController owner, this.resizeView)
      : super(kind: 'main', window: null, rootId: 'main', owner: owner);
  final void Function(bool shaded) resizeView;
  @override
  Future<void> resize() async => resizeView(shaded);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('remote URL types validate and preserve explicit native identities', () {
    final media = MediaSource.remote('https://example.test/music?id=1',
        kind: SourceKind.httpMedia);
    expect(media.wire, 'crossamp-http:https://example.test/music?id=1');
    final radio = MediaSource.remote('icy://example.test:8000/radio');
    expect(radio.locator, 'http://example.test:8000/radio');
    expect(radio.wire, 'crossamp-live:http://example.test:8000/radio');
    expect(MediaSource.fromWire(media.wire).kind, SourceKind.httpMedia);
    for (final input in [
      '',
      'file:///audio.mp3',
      'ftp://example.test/audio.mp3',
      'https:///audio.mp3',
      'https://user:pass@example.test/audio',
      'https://@example.test/audio',
      'https://example.test/audio#part',
      'https://example.test/a b',
      'https://example.test/a\n',
      'https://example.test/%0d%0aInjected',
      'https://example.test:70000/a',
      r'https://example.test\audio',
      'https://example.test/${'a' * 4096}',
    ]) {
      expect(() => MediaSource.remote(input), throwsFormatException,
          reason: input);
    }
  });

  test('typed items round trip and legacy JSON restores as a local source', () {
    final legacy = TrackItem.fromJson({
      'path': r'C:\Music\old.mp3',
      'title': 'Old',
      'durationMs': 43000,
    });
    expect(legacy.source.kind, SourceKind.localFile);
    expect(legacy.path, r'C:\Music\old.mp3');
    for (final kind in [SourceKind.httpMedia, SourceKind.liveStream]) {
      final item = TrackItem.fromSource(
          MediaSource.remote('https://example.test/audio', kind: kind),
          'Radio');
      final restored = TrackItem.fromJson(
          jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>);
      expect(restored.source.kind, kind);
      expect(restored.path, item.path);
      expect(restored.locator, 'https://example.test/audio');
    }
  });

  test('mixed queue skips remote probes and restores wire identities idle',
      () async {
    final directory = await Directory.systemTemp.createTemp('crossamp-remote-');
    final storage = File('${directory.path}/state.json');
    final file = await File('${directory.path}/local.mp3').writeAsBytes([0]);
    final backend = FakeAudioBackend();
    final player =
        PlayerController(backend: backend, storage: storage, poll: false);
    PlayerController? restored;
    try {
      await player.initialize();
      await player.addFiles([file.path], autoplay: false);
      await player.addSource(
          MediaSource.remote('https://example.test/file.mp3',
              kind: SourceKind.httpMedia),
          autoplay: false);
      await player.addSource(MediaSource.remote('https://example.test/radio'),
          autoplay: false);
      expect(backend.probeCalls, 1);
      expect(backend.queued, [
        p.normalize(file.path),
        'crossamp-http:https://example.test/file.mp3',
        'crossamp-live:https://example.test/radio'
      ]);
      await player.save();
      final fresh = FakeAudioBackend();
      restored =
          PlayerController(backend: fresh, storage: storage, poll: false);
      await restored.initialize();
      expect(fresh.probeCalls, 0);
      expect(fresh.queued, backend.queued);
      expect(fresh.calls.any((call) => call.startsWith('load:')), isFalse);
      expect(
          restored.tracks.map((item) => item.source.kind), SourceKind.values);
    } finally {
      player.dispose();
      restored?.dispose();
      await directory.delete(recursive: true);
    }
  });

  test(
      'unknown remote duration clears stale metadata and guards seek; transport stays usable',
      () async {
    final directory = await Directory.systemTemp.createTemp('crossamp-remote-');
    final backend = FakeAudioBackend();
    final player = PlayerController(
        backend: backend,
        storage: File('${directory.path}/state.json'),
        poll: false);
    try {
      await player.initialize();
      await player.addSource(MediaSource.remote('https://example.test/file.mp3',
          kind: SourceKind.httpMedia));
      expect(player.playback.durationMs, 120000);
      expect(player.playback.title.contains('crossamp-http:'), isFalse);
      backend.update(
          durationMs: 0, status: 'opening', title: player.tracks.single.path);
      await player.pollNow();
      expect(player.tracks.single.durationMs, 0);
      expect(player.playback.durationMs, 0);
      expect(player.playback.title, 'https://example.test/file.mp3');
      backend.calls.clear();
      await player.seek(const Duration(seconds: 10));
      expect(backend.calls, isEmpty);
      await player.stop();
      await player.next();
      await player.previous();
      expect(backend.calls, ['stop', 'next', 'previous']);
      backend.update(durationMs: 30000);
      await player.pollNow();
      await player.seek(const Duration(seconds: 5));
      expect(backend.calls.last, 'seek:5000');
      await player.addSource(MediaSource.remote('https://example.test/live'));
      expect(player.playback.durationMs,
          0); // Even if a backend reports a duration.
      backend.calls.clear();
      await player.seek(const Duration(seconds: 10));
      expect(backend.calls, isEmpty);
    } finally {
      player.dispose();
      await directory.delete(recursive: true);
    }
  });

  test(
      'session menu opens a UI callback; auxiliary submits typed command to owner',
      () async {
    final session = PlayerSession(
        kind: 'playlist', window: null, rootId: 'main', owner: null);
    final main =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: null);
    var opened = false;
    main.onAddStream = (mode) async {
      opened = mode == SourceAddMode.appendKeepState;
    };
    expect(
        session.buildMenu().items!.any((item) => item.label == 'Add stream...'),
        isTrue);
    await main.command('stream', {'autoplay': false});
    expect(opened, isTrue);
    const channel = MethodChannel('mixin.one/desktop_multi_window/channels');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return true;
    });
    try {
      await session.command('stream', {'autoplay': false});
      expect((received!.arguments as Map)['arguments'], {
        'op': 'stream',
        'args': {'autoplay': false},
      });
      await session.command('addStream', {
        'url': 'https://example.test/radio',
        'kind': 'liveStream',
        'autoplay': false
      });
      expect((received!.arguments as Map)['arguments'], {
        'op': 'addStream',
        'args': {
          'url': 'https://example.test/radio',
          'kind': 'liveStream',
          'autoplay': false
        },
      });
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      main.dispose();
      session.dispose();
    }
  });

  testWidgets('dialog validates input and returns a chosen finite HTTP source',
      (tester) async {
    tester.view.physicalSize = const Size(275, 116);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    MediaSource? result;
    await tester.pumpWidget(MaterialApp(
        builder: (_, child) =>
            CrossAmpFeatureScope(mobile: false, child: child!),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async {
                      result = await showDialog<MediaSource>(
                          context: context,
                          builder: (_) => const AddStreamDialog());
                    },
                    child: const Text('Open dialog'))))));
    await tester.tap(find.text('Open dialog'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'file:///bad.mp3');
    await tester.pump();
    await tester.ensureVisible(find.text('Add stream'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add stream'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter an HTTP(S)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(result, isNull);
    await tester.enterText(
        find.byType(TextField), 'https://example.test/song.mp3');
    await tester.pump();
    await tester.ensureVisible(find.text('HTTP media file').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('HTTP media file').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add stream'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add stream'));
    await tester.pumpAndSettle();
    expect(result!.kind, SourceKind.httpMedia);
    expect(result!.locator, 'https://example.test/song.mp3');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'shaded main expands for the stream dialog and restores after adding',
      (tester) async {
    tester.view.physicalSize = const Size(275, 14);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = (await tester
        .runAsync(() => Directory.systemTemp.createTemp('crossamp-dialog-')))!;
    final backend = FakeAudioBackend();
    final owner = PlayerController(
        backend: backend,
        storage: File('${directory.path}/state.json'),
        poll: false);
    final session = DialogResizeSession(owner, (shaded) {
      tester.view.physicalSize = Size(275, shaded ? 14 : 116);
    });
    session.shaded = true;
    try {
      await tester.pumpWidget(MaterialApp(
          builder: (_, child) =>
              CrossAmpFeatureScope(mobile: false, child: child!),
          home: MainWindowPage(session: session)));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump();
      final dialog = session.command('stream', {'autoplay': false});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AddStreamDialog), findsOneWidget);
      expect(session.shaded, isFalse);
      expect(tester.takeException(), isNull);
      await tester.enterText(
          find.byType(TextField), 'icy://example.test/radio');
      await tester.pump();
      await tester.ensureVisible(find.text('Add stream'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Add stream'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => dialog);
      expect(session.shaded, isTrue);
      expect(owner.tracks.single.source.kind, SourceKind.liveStream);
      expect(backend.queued, ['crossamp-live:http://example.test/radio']);
      expect(backend.calls.where((call) => call.startsWith('load:')), isEmpty);
      await tester.pumpWidget(const SizedBox());
      expect(session.onAddStream, isNull);
    } finally {
      session.dispose();
      owner.dispose();
      await tester.runAsync(() => directory.delete(recursive: true));
    }
  });

  testWidgets(
      'live and unknown duration disable seeking in full and shaded panels',
      (tester) async {
    var seeks = 0;
    for (final live in [false, true]) {
      for (final shaded in [false, true]) {
        await tester.pumpWidget(MaterialApp(
            builder: (_, child) =>
                CrossAmpFeatureScope(mobile: false, child: child!),
            home: Center(
                child: SizedBox(
                    width: 275,
                    height: shaded ? 14 : 116,
                    child: mainPanel(
                        live: live,
                        shaded: shaded,
                        duration:
                            live ? const Duration(minutes: 1) : Duration.zero,
                        remaining: true,
                        seek: (_) => seeks++)))));
        final seek = find.byWidgetPredicate((widget) =>
            widget is Semantics && widget.properties.label == 'Seek');
        await tester.tap(seek);
        await tester.pump();
        expect(seeks, 0);
        expect(tester.takeException(), isNull);
        expect(
            find.byTooltip(live
                ? 'Seek: Live stream; seeking unavailable'
                : 'Seek: Duration unknown; seeking unavailable'),
            findsOneWidget);
        if (live && !shaded) {
          expect(find.byTooltip('Live stream'), findsOneWidget);
        }
      }
    }
  });
}
