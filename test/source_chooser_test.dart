import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

class SourceMenuSession extends PlayerSession {
  SourceMenuSession(PlayerController owner, {bool desktop = true})
      : super(
            kind: 'main',
            window: desktop ? WindowController.fromWindowId('main') : null,
            rootId: 'main',
            owner: owner);
  final selected = <String>[];
  @override
  Future<void> start() async => data = owner!.toJson();
  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    if (op == 'sources' || op == 'play') {
      await super.command(op, args);
    } else {
      selected.add(op);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('contextual_menu');
  const labels = [
    'Open audio files...  Ctrl+O',
    'Add music folder...',
    'Add stream...',
    'Open playlist (M3U / M3U8 / PLS)...',
    'Radio center...',
    'Media library...',
  ];

  testWidgets('full and shaded Open offer all sources before any file picker',
      (tester) async {
    final owner = PlayerController(
        backend: FakeAudioBackend(), storage: File('unused.json'), poll: false);
    final session = SourceMenuSession(owner);
    Map? opened;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'popUp');
      opened = call.arguments as Map;
      return null;
    });
    try {
      for (final shaded in [false, true]) {
        session.shaded = shaded;
        await tester.pumpWidget(MaterialApp(
            builder: (_, child) =>
                CrossAmpFeatureScope(mobile: false, child: child!),
            home: MainWindowPage(session: session)));
        await tester.pump();
        for (final choice in [0, 1, 2, 3, 4, 5]) {
          opened = null;
          await tester.tap(
              find.byTooltip('Open media: files, folder, stream or playlist'));
          await tester.pump();
          expect(session.selected, isEmpty);
          final items = (opened!['menu'] as Map)['items'] as List;
          expect(items.map((item) => (item as Map)['label']), labels);
          final selectedId = (items[choice] as Map)['id'];
          await messenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                  MethodCall('onMenuItemClick', {'id': selectedId})),
              (_) {});
          await tester.pump();
          expect(
              session.selected.single,
              [
                'files',
                'folder',
                'stream',
                'loadPlaylist',
                'radioCenter',
                'mediaLibrary'
              ][choice]);
          session.selected.clear();
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
      expect(
          session.buildMenu().items!.take(6).map((item) => item.label), labels);
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      session.dispose();
      owner.dispose();
    }
  });

  test('Play with an empty queue offers sources instead of picking files',
      () async {
    final owner = PlayerController(
        backend: FakeAudioBackend(), storage: File('unused.json'), poll: false);
    final session = SourceMenuSession(owner);
    var popups = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'popUp');
      popups++;
      return null;
    });
    try {
      await session.command('play');
      expect(popups, 1);
      expect(session.selected, isEmpty);
      expect(owner.error, isNull);
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      session.dispose();
      owner.dispose();
    }
  });

  testWidgets('without a native window Open still offers all sources',
      (tester) async {
    final owner = PlayerController(
        backend: FakeAudioBackend(), storage: File('unused.json'), poll: false);
    final session = SourceMenuSession(owner, desktop: false);
    try {
      await tester.pumpWidget(MaterialApp(
          builder: (_, child) =>
              CrossAmpFeatureScope(mobile: true, child: child!),
          home: MainWindowPage(session: session)));
      await tester.pump();
      await tester
          .tap(find.byTooltip('Open media: files, folder, stream or playlist'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CrossAmpSimpleDialog), findsOneWidget);
      for (final label in labels) {
        expect(
            find.descendant(
                of: find.byType(CrossAmpSimpleDialog),
                matching: find.text(label)),
            findsOneWidget);
      }
      expect(session.selected, isEmpty);
      await tester.tap(find.descendant(
          of: find.byType(CrossAmpSimpleDialog),
          matching: find.text(labels.last)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(session.selected, ['mediaLibrary']);
      await tester.pumpWidget(const SizedBox());
      expect(session.onChooseSource, isNull);
    } finally {
      session.dispose();
      owner.dispose();
    }
  });
}
