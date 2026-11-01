import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/karaoke/karaoke_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'karaoke_content_test.dart' show fixture;

void main() {
  testWidgets('direct mobile fullscreen stage Back returns to its caller',
      (tester) async {
    final session =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: null)
          ..data = {'karaoke': fixture(), 'karaokeStage': fixture()};
    addTearDown(session.dispose);
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Player home'))));
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => KaraokePage(
            session: session, stageOnly: true, initialFullscreen: true)));
    await tester.pumpAndSettle();
    expect(find.byType(CrossAmpPage), findsNothing);
    expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
    expect(find.text('Import lyrics…'), findsNothing);
    expect(find.text('Lead\nHarmony'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(KaraokePage), findsNothing);
    expect(find.text('Player home'), findsOneWidget);
    expect(
        calls.any((call) =>
            call.method == 'SystemChrome.setPreferredOrientations' &&
            (call.arguments as List)
                .contains('DeviceOrientation.landscapeLeft')),
        true);
    expect(
        calls.any((call) =>
            call.method == 'SystemChrome.setEnabledSystemUIMode' &&
            call.arguments.toString().contains('edgeToEdge')),
        true);
    expect(tester.takeException(), isNull);
  });
}
