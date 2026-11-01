import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/karaoke/karaoke_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'karaoke_content_test.dart' show fixture;

void main() {
  testWidgets(
      'shared page fullscreen renders stage and system Back unwinds in order',
      (tester) async {
    final session =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: null);
    session.data = {'karaoke': fixture()};
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Player home'))));
    final route =
        MaterialPageRoute<void>(builder: (_) => KaraokePage(session: session));
    navigator.currentState!.push(route);
    await tester.pumpAndSettle();
    expect(find.byType(CrossAmpPage), findsOneWidget);
    expect(find.text('Import lyrics…'), findsOneWidget);
    await tester.tap(find.text('Open stage'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
    expect(find.byType(CrossAmpPage), findsNothing);
    expect(tester.widget<Scaffold>(find.byType(Scaffold).last).backgroundColor,
        Colors.black);
    expect(find.text('Import lyrics…'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(route.isCurrent, true);
    expect(find.byType(CrossAmpPage), findsOneWidget);
    expect(find.text('Import lyrics…'), findsOneWidget);
    // The stage preview is below the operator controls; scroll to its button.
    await tester.scrollUntilVisible(find.byTooltip('Enter fullscreen'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byTooltip('Larger lyrics'));
    await tester.pump();
    final lyricSize = tester
        .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
        .style!
        .fontSize;
    await tester.tap(find.byTooltip('Enter fullscreen'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Exit fullscreen'), findsOneWidget);
    expect(find.text('Import lyrics…'), findsNothing);
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
            .style!
            .fontSize,
        lyricSize,
        reason: 'Fullscreen keeps the existing presentation state.');
    expect(
        calls.any((call) =>
            call.method == 'SystemChrome.setPreferredOrientations' &&
            (call.arguments as List)
                .contains('DeviceOrientation.landscapeLeft')),
        true);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(route.isCurrent, true);
    expect(find.text('Import lyrics…'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Player home'), findsOneWidget);
    expect(
        calls.any((call) =>
            call.method == 'SystemChrome.setEnabledSystemUIMode' &&
            call.arguments.toString().contains('edgeToEdge')),
        true);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    session.dispose();
  });
}
