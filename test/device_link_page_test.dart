import 'dart:io';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/device_link_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

void main() {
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
