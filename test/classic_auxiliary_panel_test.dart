import 'dart:async';
import 'dart:ui' as ui;

import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/auxiliary_content.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/skin/classic_auxiliary_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, Size size, {GlobalKey? boundary}) => MaterialApp(
    home: Scaffold(
        body: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
                key: boundary,
                child: SizedBox.fromSize(size: size, child: child)))));

void main() {
  group('visualization preset library controls', () {
    const snapshot = <String, dynamic>{
      'selected': 'import-one',
      'selectedImported': true,
      'opened': true,
      'favorites': ['import-one'],
      'importedCount': 2,
      'importPackages': [
        {
          'id': 'package-one',
          'label': 'Ocean · 2026-10-09 10:20 · pkg-one',
          'count': 1,
        },
        {
          'id': 'package-two',
          'label': 'Ocean · 2026-10-09 10:21 · pkg-two',
          'count': 1,
        },
      ],
      'choices': [
        {
          'id': 'bundled',
          'title': 'Garden',
          'label': 'Garden',
          'bundled': true
        },
        {
          'id': 'import-one',
          'title': 'Waves',
          'label': 'Waves · csomag 1',
          'bundled': false,
        },
        {
          'id': 'import-two',
          'title': 'Waves',
          'label': 'Waves · csomag 2',
          'bundled': false,
        },
      ],
    };

    void expectRemoval(List<(String, Map<String, dynamic>)> commands,
        String operation, Map<String, dynamic> arguments) {
      expect(commands, hasLength(1));
      expect(commands.single.$1, operation);
      expect(commands.single.$2, arguments);
    }

    testWidgets('import progress and result are visible before scrolling',
        (tester) async {
      final commands = <String>[];
      Future<void> render(Map<String, dynamic> data) => tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: data, onCommand: (op, args) async => commands.add(op)),
          const Size(300, 350)));
      await render({
        ...snapshot,
        'importing': true,
        'canCancelImport': true,
        'importProgress': 'Mappa átvizsgálása: 64 bejegyzés, 1 preset.'
      });
      final progress =
          find.byKey(const ValueKey('visualization-import-progress'));
      expect(progress.hitTestable(), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final cancel = find.text('Import megszakítása');
      expect(cancel.hitTestable(), findsOneWidget);
      await tester.tap(cancel);
      await tester.pump();
      expect(commands, ['cancelImport']);
      await render({
        ...snapshot,
        'importSummary': 'Nem lett preset hozzáadva. Válassz kisebb almappát.'
      });
      expect(
          find
              .byKey(const ValueKey('visualization-import-summary'))
              .hitTestable(),
          findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('import clears the visible search and shows pending selection',
        (tester) async {
      final done = Completer<void>();
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: snapshot, onCommand: (op, args) => done.future),
          const Size(300, 500)));
      final search = find.byKey(const ValueKey('visualization-preset-search'));
      await tester.enterText(search, 'nothing');
      await tester.tap(find.text('.milk hozzáadása…'));
      await tester.pump();
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(
          find
              .byKey(const ValueKey('visualization-import-progress'))
              .hitTestable(),
          findsOneWidget);
      expect(tester.widget<TextField>(search).enabled, isFalse);
      done.complete();
      await tester.pump();
      expect(find.byKey(const ValueKey('visualization-import-progress')),
          findsNothing);
    });

    testWidgets('search filters labels and preserves hidden active selection',
        (tester) async {
      final commands = <(String, Map<String, dynamic>)>[];
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: snapshot,
              onCommand: (op, args) async => commands.add((op, args))),
          const Size(300, 580)));
      final search = find.byKey(const ValueKey('visualization-preset-search'));
      final chooser = find.byKey(const ValueKey('visualization-preset-choice'));
      await tester.enterText(search, 'GARDEN');
      await tester.pump();
      final dropdown = tester.widget<DropdownButton<String>>(chooser);
      expect(dropdown.items!.map((item) => item.value), ['bundled']);
      expect(dropdown.value, isNull);
      expect(find.text('1 / 3 preset'), findsOneWidget);
      expect(find.text('Aktív preset: Waves · csomag 1'), findsOneWidget);
      expect(find.text('★ Kedvenc'), findsOneWidget);
      expect(commands, isEmpty);

      await tester.tap(find.text('Következő'));
      await tester.pump();
      expect(commands, hasLength(1));
      expect(commands.single.$1, 'next');
      expect(commands.single.$2, {'previous': false});
      await tester.enterText(search, 'not present');
      await tester.pump();
      expect(find.text('0 / 3 preset'), findsOneWidget);
      expect(find.byKey(const ValueKey('visualization-search-empty')),
          findsOneWidget);
      expect(tester.widget<DropdownButton<String>>(chooser).onChanged, isNull);
      await tester.enterText(search, '');
      await tester.pump();
      expect(
          tester.widget<DropdownButton<String>>(chooser).value, 'import-one');
      expect(find.byKey(const ValueKey('visualization-hidden-selection')),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('same-title imports remain distinct and select their own ID',
        (tester) async {
      final commands = <(String, Map<String, dynamic>)>[];
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: snapshot,
              onCommand: (op, args) async => commands.add((op, args))),
          const Size(300, 580)));
      await tester.enterText(
          find.byKey(const ValueKey('visualization-preset-search')), 'waves');
      await tester.pump();
      final chooser = find.byKey(const ValueKey('visualization-preset-choice'));
      final dropdown = tester.widget<DropdownButton<String>>(chooser);
      expect(dropdown.items!.map((item) => item.value),
          ['import-one', 'import-two']);
      expect(dropdown.items!.map((item) => (item.child as Text).data),
          ['Waves · csomag 1', 'Waves · csomag 2']);
      await tester.tap(chooser);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Waves · csomag 2').last);
      await tester.pumpAndSettle();
      expect(commands, hasLength(1));
      expect(commands.single.$1, 'select');
      expect(commands.single.$2, {'id': 'import-two'});
    });

    testWidgets(
        'search letters and arrow keys do not dispatch renderer commands',
        (tester) async {
      final commands = <String>[];
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: snapshot,
              onCommand: (op, args) async => commands.add(op)),
          const Size(300, 580)));
      final search = find.byKey(const ValueKey('visualization-preset-search'));
      await tester.enterText(search, 'nprlsf');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      for (final key in [
        LogicalKeyboardKey.keyN,
        LogicalKeyboardKey.keyP,
        LogicalKeyboardKey.keyR,
        LogicalKeyboardKey.keyL,
        LogicalKeyboardKey.keyS,
        LogicalKeyboardKey.keyF,
      ]) {
        await tester.sendKeyEvent(key);
      }
      await tester.pump();
      expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          'nprlsf');
      expect(commands, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'imported preset removal requires confirmation and supports cancel',
        (tester) async {
      final commands = <(String, Map<String, dynamic>)>[];
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: snapshot,
              onCommand: (op, args) async => commands.add((op, args))),
          const Size(300, 580)));
      final remove = find.byKey(const ValueKey('visualization-remove-import'));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      expect(commands, isEmpty);
      expect(find.textContaining('Az eredeti forrásfájl változatlan marad.'),
          findsOneWidget);
      final cancel = find.byKey(const ValueKey('visualization-remove-cancel'));
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pump();
      expect(commands, isEmpty);
      expect(find.byKey(const ValueKey('visualization-remove-confirm')),
          findsNothing);
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      final confirm =
          find.byKey(const ValueKey('visualization-remove-confirm'));
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pump();
      expect(commands, hasLength(1));
      expect(commands.single.$1, 'removeImport');
      expect(commands.single.$2, {'id': 'import-one'});
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'selection changes cancel removal and bundled presets cannot remove',
        (tester) async {
      final commands = <String>[];
      Future<void> render(Map<String, dynamic> data) => tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: data, onCommand: (op, args) async => commands.add(op)),
          const Size(300, 580)));
      await render(snapshot);
      final remove = find.byKey(const ValueKey('visualization-remove-import'));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      await render({...snapshot, 'selected': 'import-two'});
      expect(find.byKey(const ValueKey('visualization-remove-confirm')),
          findsNothing);
      await render(
          {...snapshot, 'selected': 'bundled', 'selectedImported': false});
      expect(remove, findsNothing);
      expect(commands, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'package removal confirms its full label and count and supports cancel',
        (tester) async {
      final commands = <(String, Map<String, dynamic>)>[];
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: snapshot,
              onCommand: (op, args) async => commands.add((op, args))),
          const Size(300, 580)));
      final chooser =
          find.byKey(const ValueKey('visualization-import-package-choice'));
      await tester.ensureVisible(chooser);
      await tester.tap(chooser);
      await tester.pumpAndSettle();
      await tester
          .tap(find.text('Ocean · 2026-10-09 10:21 · pkg-two · 1 preset').last);
      await tester.pumpAndSettle();
      final remove = find.byKey(const ValueKey('visualization-remove-package'));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      expect(commands, isEmpty);
      final summary = tester.widget<Text>(
          find.byKey(const ValueKey('visualization-bulk-remove-summary')));
      expect(summary.data, contains('Ocean · 2026-10-09 10:21 · pkg-two'));
      expect(summary.data, contains('1 preset eltávolítása'));
      expect(summary.data, contains('A beépített presetek és az eredeti'));
      final cancel =
          find.byKey(const ValueKey('visualization-bulk-remove-cancel'));
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pump();
      expect(commands, isEmpty);
      expect(find.byKey(const ValueKey('visualization-bulk-remove-confirm')),
          findsNothing);
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      final confirm =
          find.byKey(const ValueKey('visualization-bulk-remove-confirm'));
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pump();
      expectRemoval(
          commands, 'removePackage', {'id': 'package-two', 'expectedCount': 1});
      expect(tester.takeException(), isNull);
    });

    testWidgets('all imported removal supports cancel and sends full count',
        (tester) async {
      final commands = <(String, Map<String, dynamic>)>[];
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: snapshot,
              onCommand: (op, args) async => commands.add((op, args))),
          const Size(300, 580)));
      final remove =
          find.byKey(const ValueKey('visualization-remove-all-imports'));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      final summary = tester.widget<Text>(
          find.byKey(const ValueKey('visualization-bulk-remove-summary')));
      expect(summary.data, contains('Összes importált preset'));
      expect(summary.data, contains('2 preset eltávolítása'));
      final cancel =
          find.byKey(const ValueKey('visualization-bulk-remove-cancel'));
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pump();
      expect(commands, isEmpty);
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      final confirm =
          find.byKey(const ValueKey('visualization-bulk-remove-confirm'));
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pump();
      expectRemoval(commands, 'removeAllImports', {'expectedCount': 2});
      expect(tester.takeException(), isNull);
    });

    testWidgets('bulk controls ignore active built-in and preset filters',
        (tester) async {
      final commands = <(String, Map<String, dynamic>)>[];
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(snapshot: {
            ...snapshot,
            'selected': 'bundled',
            'selectedImported': false,
            'favoritesOnly': true,
            'choices': [(snapshot['choices'] as List).first],
          }, onCommand: (op, args) async => commands.add((op, args))),
          const Size(300, 580)));
      await tester.enterText(
          find.byKey(const ValueKey('visualization-preset-search')), 'missing');
      await tester.pump();
      expect(find.byKey(const ValueKey('visualization-search-empty')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('visualization-remove-import')),
          findsNothing);
      final chooser = tester.widget<DropdownButton<String>>(
          find.byKey(const ValueKey('visualization-import-package-choice')));
      expect(chooser.items!.map((item) => item.value),
          ['package-one', 'package-two']);
      expect(chooser.onChanged, isNotNull);
      final packageRemove =
          find.byKey(const ValueKey('visualization-remove-package'));
      expect(tester.widget<TextButton>(packageRemove).onPressed, isNotNull);
      final remove =
          find.byKey(const ValueKey('visualization-remove-all-imports'));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      final confirm =
          find.byKey(const ValueKey('visualization-bulk-remove-confirm'));
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pump();
      expectRemoval(commands, 'removeAllImports', {'expectedCount': 2});
      expect(tester.takeException(), isNull);
    });

    testWidgets('busy state guards bulk actions and prevents repeated removal',
        (tester) async {
      final commands = <(String, Map<String, dynamic>)>[];
      final done = Completer<void>();
      Future<void> render(Map<String, dynamic> data) => tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: data,
              onCommand: (op, args) {
                commands.add((op, args));
                return done.future;
              }),
          const Size(300, 580)));
      await render({...snapshot, 'importing': true});
      final packageRemove =
          find.byKey(const ValueKey('visualization-remove-package'));
      final allRemove =
          find.byKey(const ValueKey('visualization-remove-all-imports'));
      final chooser =
          find.byKey(const ValueKey('visualization-import-package-choice'));
      expect(tester.widget<TextButton>(packageRemove).onPressed, isNull);
      expect(tester.widget<TextButton>(allRemove).onPressed, isNull);
      expect(tester.widget<DropdownButton<String>>(chooser).onChanged, isNull);
      await render(snapshot);
      await tester.ensureVisible(packageRemove);
      await tester.tap(packageRemove);
      await tester.pump();
      final confirm =
          find.byKey(const ValueKey('visualization-bulk-remove-confirm'));
      await render({...snapshot, 'importing': true});
      expect(tester.widget<TextButton>(confirm).onPressed, isNull);
      expect(
          tester
              .widget<TextButton>(find
                  .byKey(const ValueKey('visualization-bulk-remove-cancel')))
              .onPressed,
          isNull);
      expect(commands, isEmpty);
      await render(snapshot);
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pump();
      expectRemoval(
          commands, 'removePackage', {'id': 'package-one', 'expectedCount': 1});
      expect(tester.widget<TextButton>(packageRemove).onPressed, isNull);
      expect(tester.widget<TextButton>(allRemove).onPressed, isNull);
      expect(tester.widget<DropdownButton<String>>(chooser).onChanged, isNull);
      done.complete();
      await tester.pump();
      expect(tester.widget<TextButton>(packageRemove).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('changed count or package scope invalidates bulk confirmation',
        (tester) async {
      final commands = <String>[];
      Future<void> render(Map<String, dynamic> data) => tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: data, onCommand: (op, args) async => commands.add(op)),
          const Size(300, 580)));
      Future<void> request(String key) async {
        final button = find.byKey(ValueKey(key));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
      }

      final confirm =
          find.byKey(const ValueKey('visualization-bulk-remove-confirm'));
      await render(snapshot);
      await request('visualization-remove-package');
      final changed = {
        ...snapshot,
        'importedCount': 3,
        'importPackages': [
          {
            'id': 'package-one',
            'label': 'Ocean · 2026-10-09 10:20 · pkg-one',
            'count': 2
          },
          (snapshot['importPackages'] as List).last,
        ],
      };
      await render(changed);
      expect(confirm, findsNothing);
      await request('visualization-remove-package');
      await render({
        ...changed,
        'importPackages': [
          {
            'id': 'package-one',
            'label': 'Ocean javítva · 2026-10-09 10:20 · pkg-one',
            'count': 2,
          },
          (snapshot['importPackages'] as List).last,
        ],
      });
      expect(confirm, findsNothing);
      await request('visualization-remove-all-imports');
      await render(snapshot);
      expect(confirm, findsNothing);
      await request('visualization-remove-all-imports');
      // Same total cannot authorize deleting a newly substituted package.
      await render({
        ...snapshot,
        'importPackages': [
          (snapshot['importPackages'] as List).first,
          {
            'id': 'package-three',
            'label': 'Ocean · 2026-10-09 11:00 · pkg-three',
            'count': 1
          },
        ],
      });
      expect(confirm, findsNothing);
      await request('visualization-remove-package');
      await render({...snapshot, 'importPackages': [], 'importedCount': 0});
      expect(confirm, findsNothing);
      expect(find.byKey(const ValueKey('visualization-remove-all-imports')),
          findsNothing);
      expect(commands, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('choosing another package invalidates its confirmation',
        (tester) async {
      final commands = <String>[];
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: snapshot,
              onCommand: (op, args) async => commands.add(op)),
          const Size(300, 580)));
      final remove = find.byKey(const ValueKey('visualization-remove-package'));
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pump();
      final chooser =
          find.byKey(const ValueKey('visualization-import-package-choice'));
      await tester.ensureVisible(chooser);
      await tester.tap(chooser);
      await tester.pumpAndSettle();
      await tester
          .tap(find.text('Ocean · 2026-10-09 10:21 · pkg-two · 1 preset').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('visualization-bulk-remove-confirm')),
          findsNothing);
      expect(commands, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'snapshot import summary and shortcut focus help remain readable',
        (tester) async {
      const summary = '2 preset hozzáadva. 1 figyelmeztetés: hiányzó textúra.';
      await tester.pumpWidget(_host(
          VisualizationSettingsContent(
              snapshot: {...snapshot, 'importSummary': summary},
              onCommand: (op, args) async {}),
          const Size(280, 400)));
      final summaryWidget =
          find.byKey(const ValueKey('visualization-import-summary'));
      await tester.ensureVisible(summaryWidget);
      expect(tester.widget<SelectableText>(summaryWidget).data, summary);
      final help = find.textContaining('kattints a vizualizáció ablakába');
      await tester.ensureVisible(help);
      expect(help, findsOneWidget);
      expect(find.textContaining('betűk és nyilak szövegszerkesztésre'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('native viewport helper includes a footer in unscaled logical pixels',
      () {
    expect(
        classicAuxiliaryInsets(1), const EdgeInsets.fromLTRB(12, 20, 20, 18));
    expect(classicAuxiliaryInsets(2, footerHeight: 20),
        const EdgeInsets.fromLTRB(24, 40, 40, 56));
  });

  testWidgets('default frame paints the graphite palette and readable title',
      (tester) async {
    final boundary = GlobalKey();
    await tester.pumpWidget(_host(
        ClassicAuxiliaryPanel(
            title: 'System logs', onClose: () {}, child: const SizedBox()),
        const Size(420, 260),
        boundary: boundary));
    final rendered =
        (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImageSync();
    final bytes = (await tester.runAsync(
        () => rendered.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    rendered.dispose();
    Color at(int x, int y) {
      final offset = (y * 420 + x) * 4;
      return Color.fromARGB(bytes.getUint8(offset + 3), bytes.getUint8(offset),
          bytes.getUint8(offset + 1), bytes.getUint8(offset + 2));
    }

    expect(at(6, 6), CrossAmpTheme.surface);
    expect(at(30, 100), CrossAmpTheme.background);
    expect(find.text('System logs'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('frame honors real size and readable content at ${scale}x',
        (tester) async {
      final child = GlobalKey();
      final footer = GlobalKey();
      const size = Size(600, 400);
      await tester.pumpWidget(_host(
          ClassicAuxiliaryPanel(
            title: 'VISUALIZATION',
            scale: scale,
            onClose: () {},
            footerHeight: 20,
            footer: ColoredBox(key: footer, color: Colors.blue),
            child: ColoredBox(
                key: child,
                color: Colors.black,
                child: const Text('Readable', style: TextStyle(fontSize: 12))),
          ),
          size));
      final inset = classicAuxiliaryInsets(scale, footerHeight: 20);
      expect(
          tester.getRect(find.byKey(child)),
          Rect.fromLTRB(
              inset.left, inset.top, 600 - inset.right, 400 - inset.bottom));
      expect(tester.getSize(find.byKey(footer)).height, 20);
      expect(tester.getRect(find.byKey(footer)).bottom, 400 - 18 * scale);
      expect(tester.widget<Text>(find.text('Readable')).style!.fontSize, 12);
      expect(find.byType(FittedBox), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'resize uses global pointer positions and ends once at ${scale}x',
        (tester) async {
      final events = <(String, Offset?)>[];
      await tester.pumpWidget(_host(
          ClassicAuxiliaryPanel(
            title: 'SYSTEM LOGS',
            scale: scale,
            onClose: () {},
            onResizeStart: (point) => events.add(('start', point)),
            onResizeUpdate: (point) => events.add(('update', point)),
            onResizeEnd: () => events.add(('end', null)),
            child: const SizedBox.expand(),
          ),
          const Size(420, 260)));
      final down =
          tester.getCenter(find.byKey(const ValueKey('auxiliary-resize')));
      final gesture = await tester.startGesture(down,
          pointer: 7, kind: ui.PointerDeviceKind.mouse);
      expect(events, [('start', down)]);
      await gesture.moveTo(down + const Offset(40, 30));
      await gesture.up();
      expect(events, [
        ('start', down),
        ('update', down + const Offset(40, 30)),
        ('end', null),
      ]);
      await tester.pumpWidget(const SizedBox());
      expect(events.where((event) => event.$1 == 'end'), hasLength(1));
    });
  }

  testWidgets(
      'drag and close use their own regions; no footer leaves full client',
      (tester) async {
    var moves = 0;
    var closes = 0;
    await tester.pumpWidget(_host(
        ClassicAuxiliaryPanel(
          title: 'VISUALIZATION SETTINGS',
          onClose: () => closes++,
          onDrag: () => moves++,
          child: const SizedBox.expand(),
        ),
        const Size(420, 260)));
    await tester.drag(find.byKey(const ValueKey('auxiliary-title-drag')),
        const Offset(30, 0));
    expect(moves, 1);
    await tester.tap(find.byKey(const ValueKey('auxiliary-close')));
    expect(closes, 1);
    expect(tester.getRect(find.byKey(const ValueKey('auxiliary-viewport'))),
        const Rect.fromLTRB(12, 20, 400, 242));
  });

  testWidgets(
      'skinned tiles omit the PLAYLIST caption and action sprite regions',
      (tester) async {
    final image = _atlas();
    addTearDown(image.dispose);
    final cache = SkinImageCache(
        mainBmp: image,
        cbuttons: image,
        titleBar: image,
        posBar: image,
        numbers: image,
        playPaus: image,
        shufRep: image,
        volume: image,
        balance: image,
        eqMain: image,
        pledit: image,
        monoster: image,
        text: image);
    final boundary = GlobalKey();
    await tester.pumpWidget(_host(
        ClassicAuxiliaryPanel(
            skin: cache,
            title: 'SYSTEM LOGS',
            onClose: () {},
            child: const SizedBox.expand()),
        const Size(420, 260),
        boundary: boundary));
    final rendered =
        (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImageSync();
    final bytes = (await tester.runAsync(
        () => rendered.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    rendered.dispose();
    Color at(int x, int y) {
      final offset = (y * 420 + x) * 4;
      return Color.fromARGB(bytes.getUint8(offset + 3), bytes.getUint8(offset),
          bytes.getUint8(offset + 1), bytes.getUint8(offset + 2));
    }

    expect(at(8, 8), const Color(0xff0000aa));
    expect(at(35, 8), const Color(0xff00aa00));
    expect(at(5, 100), const Color(0xff5500aa));
    expect(at(410, 100), const Color(0xffaa5500));
    expect(at(100, 250), const Color(0xff00aaaa));
    for (var i = 0; i < bytes.lengthInBytes; i += 4) {
      final rgb = (bytes.getUint8(i) << 16) |
          (bytes.getUint8(i + 1) << 8) |
          bytes.getUint8(i + 2);
      expect(rgb == 0xff0000 || rgb == 0xff00ff, isFalse,
          reason:
              'Caption/action sprite poison appeared in the auxiliary frame');
    }
  });
}

ui.Image _atlas() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawColor(Colors.black, BlendMode.src);
  void part(Rect rect, int color) =>
      canvas.drawRect(rect, Paint()..color = Color(color));
  part(const Rect.fromLTWH(26, 0, 100, 20), 0xffff0000);
  part(const Rect.fromLTWH(12, 72, 113, 38), 0xffff00ff);
  part(const Rect.fromLTWH(126, 72, 130, 38), 0xffff00ff);
  part(const Rect.fromLTWH(0, 0, 25, 20), 0xff0000aa);
  part(const Rect.fromLTWH(127, 0, 25, 20), 0xff00aa00);
  part(const Rect.fromLTWH(153, 0, 25, 20), 0xffaaaa00);
  part(const Rect.fromLTWH(0, 42, 12, 29), 0xff5500aa);
  part(const Rect.fromLTWH(31, 42, 20, 29), 0xffaa5500);
  part(const Rect.fromLTWH(179, 20, 25, 18), 0xff00aaaa);
  part(const Rect.fromLTWH(0, 92, 12, 18), 0xff553311);
  part(const Rect.fromLTWH(256, 92, 20, 18), 0xffcc55aa);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(276, 110);
  picture.dispose();
  return image;
}
