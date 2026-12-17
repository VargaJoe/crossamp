import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/visualization_library.dart';
import 'package:cross_amp/services/visualization_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final labels = [
    'Equalizer',
    'Playlist',
    if (Platform.isWindows) ...['Visualisation', 'Visualization Settings'],
    'System Logs',
  ];

  test('window checkboxes form one separated group and reflect owner snapshots',
      () {
    for (final visible in [false, true]) {
      for (final kind in ['main', ...PlayerSession.auxiliaryKinds]) {
        final session = PlayerSession(
            kind: kind, window: null, rootId: 'main', owner: null);
        try {
          session.data = {
            'eqVisible': visible,
            'playlistVisible': visible,
            'auxVisible': {
              for (final panel in PlayerSession.auxiliaryKinds) panel: visible
            },
          };
          final items = session.buildMenu().items!;
          final start = items.indexWhere((item) => item.label == 'Equalizer');
          final group = items.sublist(start, start + labels.length);
          expect(group.map((item) => item.label), labels);
          expect(
              group.every(
                  (item) => item.type == 'checkbox' && item.checked == visible),
              isTrue);
          expect(items[start - 1].type, 'separator');
          expect(items[start + labels.length].type, 'separator');
          expect(items.where((item) => labels.contains(item.label)).length,
              labels.length);
        } finally {
          session.dispose();
        }
      }
    }
  });

  test(
      'auxiliary menu actions forward the corresponding toggle commands to owner',
      () async {
    const channel = MethodChannel('mixin.one/desktop_multi_window/channels');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    final session = PlayerSession(
        kind: 'playlist', window: null, rootId: 'main', owner: null);
    try {
      final items = session.buildMenu().items!;
      for (final label in labels) {
        final item = items.singleWhere((item) => item.label == label);
        item.onClick!(item);
        await Future<void>.delayed(Duration.zero);
      }
      expect(calls.map((call) => (call.arguments as Map)['arguments']['op']), [
        'equalizer',
        'playlist',
        if (Platform.isWindows) ...['visualization', 'visualizationSettings'],
        'systemLogs',
      ]);
    } finally {
      session.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  test(
      'settings and logs commands toggle independently and hide updates checkmarks',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-window-menu-');
    final owner = PlayerController(
        backend: FakeAudioBackend(),
        storage: File('${directory.path}/player.json'),
        poll: false);
    final session =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: owner);
    bool checked(String label) =>
        session
            .buildMenu()
            .items!
            .singleWhere((item) => item.label == label)
            .checked ==
        true;
    try {
      await session.start();
      final eqBefore = owner.eqVisible;
      final playlistBefore = owner.playlistVisible;
      for (final panel in ['visualizationSettings', 'systemLogs']) {
        await session.command(panel);
        expect(session.panelVisible(panel), isTrue);
        await session.command(panel);
        expect(session.panelVisible(panel), isFalse);
      }
      await session.command('systemLogs');
      await session.command('visualizationSettings');
      expect(checked('System Logs'), isTrue);
      if (Platform.isWindows) expect(checked('Visualization Settings'), isTrue);
      await session.command('hide', {'panel': 'systemLogs'});
      expect(checked('System Logs'), isFalse);
      expect(session.panelVisible('visualizationSettings'), isTrue);
      await session.showAuxiliary('systemLogs');
      await session.showAuxiliary('systemLogs');
      expect(checked('System Logs'), isTrue); // Explicit show stays idempotent.
      expect(owner.eqVisible, eqBefore);
      expect(owner.playlistVisible, playlistBefore);
    } finally {
      session.dispose();
      owner.dispose();
      await directory.delete(recursive: true);
    }
  });

  test('visualization toggle opens and closes renderer with its panel',
      () async {
    const channel = MethodChannel('crossamp/visualizations');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final directory =
        await Directory.systemTemp.createTemp('crossamp-window-renderer-');
    final owner = PlayerController(
        backend: FakeAudioBackend(),
        storage: File('${directory.path}/player.json'),
        poll: false);
    final session =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: owner);
    final service = VisualizationService(
        storage: File('${directory.path}/visualizations.json'),
        library: VisualizationLibrary(
            root: Directory('${directory.path}/imports'),
            bundledDirectory: Directory('${directory.path}/bundled')));
    try {
      await session.start();
      await service.initialize();
      session.visualizations = service;
      service.beforeOpen = () => session.showAuxiliary('visualization');
      await session.command('visualization');
      expect(session.panelVisible('visualization'), isTrue);
      expect(service.opened, isTrue);
      if (Platform.isWindows) {
        expect(
            session
                .buildMenu()
                .items!
                .singleWhere((item) => item.label == 'Visualisation')
                .checked,
            isTrue);
      }
      await session.command('visualizationSettings');
      await session.command('visualization');
      expect(session.panelVisible('visualization'), isFalse);
      expect(service.opened, isFalse);
      expect(session.panelVisible('visualizationSettings'), isTrue);
      if (Platform.isWindows) {
        expect(
            session
                .buildMenu()
                .items!
                .singleWhere((item) => item.label == 'Visualisation')
                .checked,
            isFalse);
      }
      expect(calls.where((call) => call.method == 'open'), hasLength(1));
      expect(calls.where((call) => call.method == 'close'), hasLength(1));
    } finally {
      session.dispose();
      owner.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    }
  });
}
