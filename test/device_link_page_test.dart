import 'dart:io';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/device_link_feature.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/device_link_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

void main() {
  testWidgets('phone edits the linked queue and streams selected tracks',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final edits = <Map<String, dynamic>>[];
    final streams = <List>[];
    final feature = DeviceLinkFeature(request: (operation, args) async {
      if (operation == 'editQueue') edits.add(args);
      if (operation == 'listenSelection') streams.add(args['ids'] as List);
      if (operation == 'queuePage' || operation == 'browse') {
        return {
          'revision': 'ordered',
          'offset': 0,
          'total': 2,
          'current': 0,
          'items': [
            for (final name in ['One', 'Two'])
              {'title': name, 'artist': 'Artist', 'album': 'Album', 'id': name}
          ]
        };
      }
      return {
        'snapshot': {
          'isListening': true,
          'listeningAddress': '127.0.0.1',
          'listeningPort': 42,
          'peers': [
            {
              'id': 'player',
              'deviceName': 'Desktop',
              'fingerprint': '0123456789abcdef',
              'permissions': ['control', 'share'],
              'localController': true
            }
          ],
        }
      };
    });
    await tester.pumpWidget(MaterialApp(
        home: CrossAmpFeatureScope(
            mobile: true, child: DeviceLinkPage(feature: feature))));
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Edit remote queue'));
    await tap(find.byTooltip('Edit queue item 2'));
    await tap(find.text('Move up'));
    expect(edits.single,
        {'peerId': 'player', 'revision': 'ordered', 'index': 1, 'to': 0});
    await tap(find.byTooltip('Edit queue item 1'));
    await tap(find.text('Remove from queue'));
    expect(edits.last.containsKey('to'), isFalse);
    await tap(find.text('Browse shared music'));
    await tap(find.text('Select page'));
    await tap(find.text('Stream here (2)'));
    expect(streams.single, ['One', 'Two']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    feature.dispose();
  });

  testWidgets('paired phone keeps control, stream and offline actions distinct',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var controller = true;
    var active = false;
    final actions = <String>[];
    final feature = DeviceLinkFeature(request: (operation, args) async {
      actions.add(operation);
      if (operation == 'remote') active = true;
      if (operation == 'local') active = false;
      return {
        'snapshot': {
          'isListening': true,
          'listeningAddress': '127.0.0.1',
          'listeningPort': 42,
          'controllerTarget': active ? 'one' : null,
          'peers': [
            {
              'id': 'one',
              'deviceName': 'Test desktop',
              'fingerprint': '0123456789abcdef',
              'permissions': ['control', 'receive', 'share'],
              'localController': controller
            }
          ],
          'queueLength': 2,
          'currentIndex': 0,
        }
      };
    });
    await tester.pumpWidget(MaterialApp(
        home: CrossAmpFeatureScope(
            mobile: true, child: DeviceLinkPage(feature: feature))));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('Control from main player'), findsOneWidget);
    expect(find.text('Sync queue'), findsNothing);
    await tester.ensureVisible(find.text('Control from main player'));
    await tester.tap(find.text('Control from main player'));
    await tester.pumpAndSettle();
    expect(actions, contains('remote'));
    expect(find.text('Return to local player'), findsOneWidget);
    await tester.tap(find.text('Return to local player'));
    await tester.pumpAndSettle();
    expect(actions, contains('local'));
    controller = false;
    await feature.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Share music for this session'), findsOneWidget);
    expect(find.text('Sync track'), findsOneWidget);
    expect(find.text('Hand off track'), findsOneWidget);
    expect(find.text('Control from main player'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    feature.dispose();
  });

  testWidgets('device link starts off and scrolls at phone and desktop widths',
      (tester) async {
    final dir = await tester
        .runAsync(() => Directory.systemTemp.createTemp('crossamp-device-ui-'));
    final owner = PlayerController(
        backend: FakeAudioBackend(),
        storage: File('${dir!.path}/queue.json'),
        poll: false);
    final session =
        PlayerSession(kind: 'main', rootId: '', window: null, owner: owner);
    for (final (size, textScale) in [
      (const Size(320, 600), 1.0),
      (const Size(780, 660), 1.0),
      (const Size(320, 640), 1.6),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => CrossAmpFeatureScope(
              mobile: size.width < 400,
              child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(textScale)),
                  child: child!)),
          home: DeviceLinkPage(session: session)));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
      expect(find.byType(CrossAmpPage), findsOneWidget);
      expect(
          size.width < 400
              ? find.text('Device link')
              : find.bySemanticsLabel('Move Device link'),
          findsOneWidget);
      await tester.scrollUntilVisible(find.text('Enable on this network'), 120,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Enable on this network'), findsOneWidget);
      expect(session.deviceLink!.link.isListening, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    await tester.runAsync(() async {
      await session.deviceLink!.close();
    });
    session.dispose();
    owner.dispose();
    await tester.runAsync(() => dir.delete(recursive: true));
  });
}
