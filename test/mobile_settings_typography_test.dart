import 'package:cross_amp/ui/auxiliary_content.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/mobile/mobile_player_menu.dart';
import 'package:contextual_menu/contextual_menu.dart' as menus;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _snapshot = <String, dynamic>{
  'selected': 'garden',
  'selectedImported': true,
  'opened': true,
  'fps': 30,
  'interval': 30,
  'importedCount': 2,
  'importSummary': 'Két preset hozzáadva.',
  'error': 'A művelet nem sikerült.',
  'gpu': 'Renderer részletei',
  'importPackages': [
    {
      'id': 'one',
      'label': 'Első importcsomag hosszabb megnevezéssel',
      'count': 1
    },
    {'id': 'two', 'label': 'Második importcsomag', 'count': 1},
  ],
  'choices': [
    {'id': 'garden', 'title': 'Garden', 'label': 'Garden'},
    {'id': 'waves', 'title': 'Waves', 'label': 'Waves'},
  ],
};

Future<void> _pumpContent(
  WidgetTester tester, {
  bool mobile = true,
  double textScale = 1,
  ThemeData? theme,
  Map<String, dynamic> snapshot = _snapshot,
  AuxiliaryCommand? onCommand,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: theme ?? CrossAmpTheme.material,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      body: VisualizationSettingsContent(
        mobile: mobile,
        snapshot: snapshot,
        onCommand: onCommand ?? (_, __) async {},
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

TextStyle _renderedTextStyle(WidgetTester tester, Finder text) => tester
    .renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)).first)
    .text
    .style!;

void _expectTypography(TextStyle actual, TextStyle expected) {
  expect(actual.fontFamily, expected.fontFamily);
  expect(actual.fontSize, expected.fontSize);
  expect(actual.fontWeight, expected.fontWeight);
  expect(actual.letterSpacing, expected.letterSpacing);
  expect(actual.height, expected.height);
}

void main() {
  testWidgets('mobile visualization settings use the ambient app typography',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: CrossAmpTheme.material,
        home: MobilePlayerMenu(
            menu: menus.Menu(items: [
          menus.MenuItem(label: 'Typography comparison'),
        ]))));
    final menuTitleStyle =
        _renderedTextStyle(tester, find.text('Typography comparison'));
    await _pumpContent(tester);
    final theme =
        Theme.of(tester.element(find.byType(VisualizationSettingsContent)));
    final body = theme.textTheme.titleMedium!;
    final secondary = theme.textTheme.bodyMedium!;

    final bodyStyle = _renderedTextStyle(tester, find.text('Preset rögzítése'));
    _expectTypography(bodyStyle, body);
    _expectTypography(bodyStyle, menuTitleStyle);
    expect(bodyStyle.color, theme.colorScheme.onSurface);
    final importButton = find.widgetWithText(TextButton, '.milk hozzáadása…');
    _expectTypography(
        _renderedTextStyle(tester, find.text('.milk hozzáadása…')),
        theme.textTheme.labelLarge!);
    expect(tester.getSize(importButton).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(find.byType(Checkbox).first).height,
        greaterThanOrEqualTo(48));

    final search = find.byKey(const ValueKey('visualization-preset-search'));
    final editable = tester.widget<EditableText>(
        find.descendant(of: search, matching: find.byType(EditableText)));
    _expectTypography(editable.style, body);
    _expectTypography(
        _renderedTextStyle(tester, find.text('Preset keresése…')), secondary);

    for (final key in [
      'visualization-preset-choice',
      'visualization-import-package-choice',
      'visualization-interval',
      'visualization-fps',
    ]) {
      final dropdown = tester.widget<DropdownButton>(find.byKey(ValueKey(key)));
      _expectTypography(dropdown.style!, body);
      expect(dropdown.isDense, isFalse);
      expect(dropdown.itemHeight, isNull);
    }
    _expectTypography(_renderedTextStyle(tester, find.text('Garden')), body);
    final summary = tester.widget<SelectableText>(
        find.byKey(const ValueKey('visualization-import-summary')));
    _expectTypography(summary.style!, secondary);
    final error = tester.widget<SelectableText>(find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            widget.data == 'A művelet nem sikerült.'));
    _expectTypography(error.style!, body);
    expect(error.style!.color, theme.colorScheme.error);
    expect(tester.takeException(), isNull);

    // Replacing the app theme must reach controls as well as inherited text.
    final rawTheme = CrossAmpTheme.material;
    final revised = rawTheme.copyWith(
      textTheme: rawTheme.textTheme.copyWith(
        titleMedium: rawTheme.textTheme.titleMedium!
            .copyWith(fontSize: 18, fontFamily: 'AppBody'),
        bodyMedium: rawTheme.textTheme.bodyMedium!
            .copyWith(fontSize: 15, fontFamily: 'AppSecondary'),
        labelLarge: rawTheme.textTheme.labelLarge!
            .copyWith(fontSize: 17, fontFamily: 'AppButton'),
      ),
    );
    await _pumpContent(tester, theme: revised);
    final revisedTheme =
        Theme.of(tester.element(find.byType(VisualizationSettingsContent)));
    _expectTypography(_renderedTextStyle(tester, find.text('Preset rögzítése')),
        revisedTheme.textTheme.titleMedium!);
    _expectTypography(
        _renderedTextStyle(tester, find.text('.milk hozzáadása…')),
        revisedTheme.textTheme.labelLarge!);
    _expectTypography(_renderedTextStyle(tester, find.text('Preset keresése…')),
        revisedTheme.textTheme.bodyMedium!);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile settings remain usable at 320dp and double text scale',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final commands = <(String, Map<String, dynamic>)>[];
    await _pumpContent(tester,
        textScale: 2, onCommand: (op, args) async => commands.add((op, args)));
    expect(tester.takeException(), isNull);

    for (final selection in [
      ('visualization-preset-choice', 'Waves'),
      ('visualization-interval', '300 s'),
      ('visualization-fps', '60'),
      (
        'visualization-import-package-choice',
        'Második importcsomag · 1 preset'
      ),
    ]) {
      final dropdown = find.byKey(ValueKey(selection.$1));
      await tester.ensureVisible(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      final choice = find.text(selection.$2).last;
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(commands.map((command) => command.$1),
        ['select', 'settings', 'settings']);
    expect(commands.map((command) => command.$2), [
      {'id': 'waves'},
      {'seconds': 300},
      {'frameRate': 60},
    ]);

    final remove =
        find.byKey(const ValueKey('visualization-remove-all-imports'));
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    final confirm =
        find.byKey(const ValueKey('visualization-bulk-remove-confirm'));
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    expect(confirm.hitTestable(), findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(commands.last.$1, 'removeAllImports');
    expect(commands.last.$2, {'expectedCount': 2});

    final search = find.byKey(const ValueKey('visualization-preset-search'));
    await tester.ensureVisible(search);
    await tester.pumpAndSettle();
    await tester.enterText(search, 'missing');
    await tester.pumpAndSettle();
    final empty = find.byKey(const ValueKey('visualization-search-empty'));
    await tester.ensureVisible(empty);
    await tester.pumpAndSettle();
    expect(empty.hitTestable(), findsOneWidget);
    _expectTypography(
        _renderedTextStyle(tester, empty),
        Theme.of(tester.element(find.byType(VisualizationSettingsContent)))
            .textTheme
            .bodyMedium!);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop visualization controls retain compact typography',
      (tester) async {
    await _pumpContent(tester, mobile: false);
    expect(
        _renderedTextStyle(tester, find.text('Preset rögzítése')).fontSize, 12);
    expect(_renderedTextStyle(tester, find.text('.milk hozzáadása…')).fontSize,
        12);
    final search = tester.widget<TextField>(
        find.byKey(const ValueKey('visualization-preset-search')));
    expect(search.style!.fontSize, 12);
    expect(search.decoration!.isDense, isTrue);
    final dropdown = tester.widget<DropdownButton<String>>(
        find.byKey(const ValueKey('visualization-preset-choice')));
    expect(dropdown.style!.fontSize, 12);
    expect(dropdown.isDense, isTrue);
    final summary = tester.widget<SelectableText>(
        find.byKey(const ValueKey('visualization-import-summary')));
    expect(summary.style!.fontSize, 11);
    expect(tester.takeException(), isNull);
  });
}
