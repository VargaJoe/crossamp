import 'package:cross_amp/ui/auxiliary_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

List<Map<String, dynamic>> rows(int count, {int start = 0}) => [
      for (var i = start; i < start + count; i++)
        {'time': '$i', 'level': 'info', 'source': 'test', 'message': 'entry $i'}
    ];

final scrollView = find.byKey(const ValueKey('system-log-scroll'));
final followButton = find.byKey(const ValueKey('system-log-follow'));

ScrollPosition position(WidgetTester tester) =>
    tester.widget<SingleChildScrollView>(scrollView).controller!.position;

String displayed(WidgetTester tester) =>
    tester.widget<SelectableText>(find.byType(SelectableText)).data!;

Widget host(ValueNotifier<List<Map<String, dynamic>>> entries,
        {Future<void> Function(String)? copy}) =>
    MaterialApp(
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                    width: 440,
                    height: 280,
                    child: ValueListenableBuilder(
                        valueListenable: entries,
                        builder: (_, value, __) => SystemLogsContent(
                            entries: value,
                            onCopy: copy,
                            onClear: () async => entries.value = []))))));

void main() {
  testWidgets('starts at the latest row and follows appended logs',
      (tester) async {
    final entries = ValueNotifier(rows(80));
    addTearDown(entries.dispose);
    await tester.pumpWidget(host(entries));
    await tester.pumpAndSettle();
    expect(position(tester).maxScrollExtent, greaterThan(0));
    expect(position(tester).extentAfter, lessThanOrEqualTo(2));
    expect(find.text('Szünet'), findsOneWidget);

    entries.value = rows(90);
    await tester.pumpAndSettle();
    expect(displayed(tester), contains('entry 89'));
    expect(position(tester).extentAfter, lessThanOrEqualTo(2));
  });

  testWidgets(
      'upward scrolling freezes text until scrolling back to the bottom',
      (tester) async {
    final entries = ValueNotifier(rows(80));
    addTearDown(entries.dispose);
    await tester.pumpWidget(host(entries));
    await tester.pumpAndSettle();
    await tester.drag(scrollView, const Offset(0, 150));
    await tester.pumpAndSettle();
    expect(find.text('Folytatás'), findsOneWidget);
    final frozenText = displayed(tester);
    final frozenOffset = position(tester).pixels;

    // Simulate the bounded live log dropping old rows as new ones arrive.
    entries.value = rows(80, start: 30);
    await tester.pumpAndSettle();
    expect(displayed(tester), frozenText);
    expect(position(tester).pixels, frozenOffset);

    await tester.drag(scrollView, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(find.text('Szünet'), findsOneWidget);
    expect(displayed(tester), contains('entry 109'));
    expect(displayed(tester), isNot(contains('entry 0\n')));
    expect(position(tester).extentAfter, lessThanOrEqualTo(2));
    entries.value = rows(80, start: 40);
    await tester.pumpAndSettle();
    expect(displayed(tester), contains('entry 119'));
    expect(position(tester).extentAfter, lessThanOrEqualTo(2));
  });

  testWidgets('pause copies the frozen view and clear restores live following',
      (tester) async {
    final entries = ValueNotifier(rows(80));
    addTearDown(entries.dispose);
    String? copied;
    await tester.pumpWidget(host(entries, copy: (text) async => copied = text));
    await tester.pumpAndSettle();
    await tester.tap(followButton);
    await tester.pumpAndSettle();
    final frozenText = displayed(tester);
    entries.value = rows(100);
    await tester.pumpAndSettle();
    expect(displayed(tester), frozenText);
    await tester.tap(find.text('Másolás'));
    await tester.pumpAndSettle();
    expect(copied, frozenText);
    await tester.tap(find.text('Törlés'));
    await tester.pumpAndSettle();
    expect(find.text('Nincs naplóbejegyzés.'), findsOneWidget);
    expect(find.text('Szünet'), findsOneWidget);
    entries.value = rows(90);
    await tester.pumpAndSettle();
    expect(displayed(tester), contains('entry 89'));
    expect(position(tester).extentAfter, lessThanOrEqualTo(2));
  });

  testWidgets('non-drag navigation to older text freezes following',
      (tester) async {
    final entries = ValueNotifier(rows(80));
    addTearDown(entries.dispose);
    await tester.pumpWidget(host(entries));
    await tester.pumpAndSettle();
    // Scrollbar track clicks and keyboard/selection bring-into-view operations
    // can animate the outer position without directional drag notifications.
    position(tester).animateTo(0,
        duration: const Duration(milliseconds: 100), curve: Curves.linear);
    await tester.pumpAndSettle();
    expect(find.text('Folytatás'), findsOneWidget);
    final frozenText = displayed(tester);
    entries.value = rows(100);
    await tester.pumpAndSettle();
    expect(displayed(tester), frozenText);
    expect(position(tester).pixels, 0);
    await tester.tap(find.text('Folytatás'));
    await tester.pumpAndSettle();
    expect(displayed(tester), contains('entry 99'));
    expect(position(tester).extentAfter, lessThanOrEqualTo(2));
  });

  testWidgets('resume button jumps to current logs and disposal is safe',
      (tester) async {
    final entries = ValueNotifier(rows(80));
    addTearDown(entries.dispose);
    await tester.pumpWidget(host(entries));
    await tester.pumpAndSettle();
    await tester.tap(followButton);
    await tester.pumpAndSettle();
    entries.value = rows(100);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Folytatás'));
    await tester.pumpAndSettle();
    expect(displayed(tester), contains('entry 99'));
    expect(position(tester).extentAfter, lessThanOrEqualTo(2));
    entries.value = rows(110);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
