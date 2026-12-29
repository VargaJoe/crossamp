import 'dart:ui' as ui;

import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:cross_amp/ui/karaoke/karaoke_page.dart';
import 'package:cross_amp/ui/karaoke/lrclib_search_dialog.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'karaoke_content_test.dart' show fixture;

SkinImageCache _skin(ui.Image image) => SkinImageCache(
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
      text: image,
      playlistNormal: const Color(0xffffcc44),
      playlistCurrent: const Color(0xffaaddff),
      playlistBackground: const Color(0xff221122),
      playlistSelectedBackground: const Color(0xff553355),
    );

Widget _host(Widget child,
        {SkinImageCache? skin,
        bool mobile = true,
        double scale = 1,
        double textScale = 1,
        VoidCallback? onDrag}) =>
    MaterialApp(
      builder: (context, child) => CrossAmpFeatureScope(
        skin: skin,
        mobile: mobile,
        scale: scale,
        onDrag: onDrag,
        child: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
      home: child,
    );

class _DesktopStageSession extends PlayerSession {
  _DesktopStageSession({bool operator = false})
      : super(
            kind: operator ? 'karaoke' : 'karaokeStage',
            window: null,
            rootId: 'main',
            owner: null) {
    data = {'karaoke': fixture(), 'karaokeStage': fixture()};
  }

  final fullscreenCalls = <bool>[];
  final movedDisplays = <String>[];
  final karaokeCommands = <String>[], playerCommands = <String>[];
  int closes = 0, resizeStarts = 0, resizeUpdates = 0, resizeEnds = 0;

  @override
  bool get desktop => true;
  @override
  Future<void> karaokeAction(String op,
          [Map<String, dynamic> args = const {}]) async =>
      karaokeCommands.add(op);
  @override
  Future<void> command(String op,
          [Map<String, dynamic> args = const {}]) async =>
      playerCommands.add(op);
  @override
  Future<List<Map<String, dynamic>>> karaokeDisplays() async => [
        {'id': 'first', 'primary': true},
        {'id': 'second', 'primary': false},
      ];
  @override
  Future<void> moveKaraokeStage(String id) async => movedDisplays.add(id);
  @override
  Future<void> setKaraokeFullscreen(bool active) async =>
      fullscreenCalls.add(active);
  @override
  Future<void> close() async => closes++;
  @override
  Future<void> beginAuxiliaryResize(Offset pointer) async => resizeStarts++;
  @override
  Future<void> updateAuxiliaryResize(Offset pointer) async => resizeUpdates++;
  @override
  Future<void> endAuxiliaryResize() async => resizeEnds++;
}

void main() {
  testWidgets('minimum desktop preview keeps optional transport bounded at 2x',
      (tester) async {
    tester.view.physicalSize = const Size(400, 220);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _DesktopStageSession(operator: true);
    addTearDown(session.dispose);
    await tester.pumpWidget(
        _host(KaraokePage(session: session), mobile: false, scale: 2));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show playback controls'));
    await tester.pumpAndSettle();
    for (final label in [
      'Previous track',
      'Play',
      'Next track',
      'Hide playback controls',
      'Enter fullscreen'
    ]) {
      expect(find.byTooltip(label).hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Hide playback controls'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Larger lyrics').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a package review survives fullscreen and controller switches',
      (tester) async {
    final session = _DesktopStageSession(operator: true);
    addTearDown(session.dispose);
    session.data['karaoke']['packages'] = {
      'review': {
        'id': 'job',
        'title': 'First title',
        'lyrics': '',
        'durationMs': 1000,
        'bytes': 192044,
      }
    };
    Future<void> render() async {
      await tester
          .pumpWidget(_host(KaraokePage(session: session), mobile: false));
      await tester.pumpAndSettle();
    }

    await render();
    final title = find.widgetWithText(TextField, 'First title');
    await tester.ensureVisible(title);
    await tester.enterText(title, 'Edited title');
    await tester.tap(find.byTooltip('Enter fullscreen'));
    await tester.pumpAndSettle();
    expect(find.text('Edited title'), findsNothing);
    await tester.tap(find.byTooltip('Exit fullscreen'));
    await tester.pumpAndSettle();
    expect(find.text('Edited title'), findsOneWidget);
    session.data['remoteName'] = 'Other player';
    await render();
    expect(find.text('Return to the local player to use karaoke.'),
        findsOneWidget);
    expect(find.text('Play selected'), findsNothing);
    session.data.remove('remoteName');
    await render();
    expect(find.text('Edited title'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'desktop preparation stays separate from live stage and transport',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _DesktopStageSession(operator: true);
    addTearDown(session.dispose);
    final prep = fixture(active: false)..['song'] = null;
    (prep['track'] as Map)['title'] = 'Prepared song A';
    ((prep['tracks'] as List).single as Map)['title'] = 'Prepared song A';
    final live = fixture(status: 'playing');
    (live['track'] as Map)['title'] = 'Audible song B';
    session.data = {
      'karaoke': prep,
      'karaokeStage': live,
      'playback': {
        'path': '/music/live.wav',
        'status': 'playing',
        'positionMs': 2000,
        'durationMs': 10000
      },
    };
    await tester
        .pumpWidget(_host(KaraokePage(session: session), mobile: false));
    await tester.pumpAndSettle();
    final settings = find.byKey(const ValueKey('karaoke-operator-content'));
    final stage = find.byKey(const ValueKey('desktop-karaoke-stage-content'));
    expect(
        find.descendant(of: settings, matching: find.text('Prepared song A')),
        findsOneWidget);
    expect(find.descendant(of: stage, matching: find.text('Audible song B')),
        findsOneWidget);
    expect(find.descendant(of: stage, matching: find.text('Lead\nHarmony')),
        findsOneWidget);
    expect(find.descendant(of: stage, matching: find.text('Prepared song A')),
        findsNothing);
    expect(find.text('MAIN PLAYER'), findsNothing);
    expect(find.byKey(const ValueKey('karaoke-seek')), findsNothing);
    await tester.tap(find.byTooltip('Show playback controls'));
    await tester.pump();
    await tester.ensureVisible(find.byTooltip('Pause'));
    await tester.tap(find.byTooltip('Pause'));
    await tester.pumpAndSettle();
    expect(session.playerCommands, ['playPause']);
    await tester.ensureVisible(find.text('Play selected'));
    await tester.tap(find.text('Play selected'));
    await tester.pumpAndSettle();
    expect(session.karaokeCommands, ['start'],
        reason: 'A selected local track plays even without saved lyrics.');
    await tester.tap(find.byTooltip('Enter fullscreen'));
    await tester.pumpAndSettle();
    expect(find.text('Audible song B'), findsOneWidget);
    expect(find.text('Prepared song A'), findsNothing);
    expect(find.text('Lead\nHarmony'), findsOneWidget);
    await tester.tap(find.byTooltip('Exit fullscreen'));
    await tester.pumpAndSettle();
    prep['stageDetached'] = true;
    session.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('karaoke-stage-preview')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(session.karaokeCommands.last, 'stage');
    expect(find.byType(CrossAmpPage), findsOneWidget);
    expect(find.byKey(const ValueKey('karaoke-stage-preview')), findsNothing);
    await tester.ensureVisible(find.text('Reattach stage'));
    await tester.tap(find.text('Reattach stage'));
    await tester.pumpAndSettle();
    expect(session.karaokeCommands.last, 'attachStage');
    prep['stageDetached'] = false;
    session.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('karaoke-stage-preview')), findsOneWidget);
    expect(find.text('Lead\nHarmony'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop stage keeps display, drag, resize and close controls',
      (tester) async {
    final session = _DesktopStageSession();
    addTearDown(session.dispose);
    var drags = 0;
    await tester.pumpWidget(_host(
      KaraokePage(session: session, stageOnly: true),
      mobile: false,
      onDrag: () => drags++,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose stage display'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Display 2'));
    await tester.pumpAndSettle();
    expect(session.movedDisplays, ['second']);
    await tester.drag(find.byKey(const ValueKey('auxiliary-title-drag')),
        const Offset(25, 0));
    expect(drags, 1);
    final grip = find.byKey(const ValueKey('auxiliary-resize'));
    final pointer = await tester.startGesture(tester.getCenter(grip),
        kind: PointerDeviceKind.mouse);
    await pointer.moveBy(const Offset(30, 20));
    await pointer.up();
    expect(session.resizeStarts, 1);
    expect(session.resizeUpdates, greaterThan(0));
    expect(session.resizeEnds, 1);
    await tester.tap(find.byTooltip('Enter fullscreen'));
    await tester.pumpAndSettle();
    expect(session.fullscreenCalls, [true]);
    expect(find.byType(CrossAmpPage), findsNothing);
    expect(find.byKey(const ValueKey('auxiliary-resize')), findsNothing);
    await tester.tap(find.byTooltip('Exit fullscreen'));
    await tester.pumpAndSettle();
    expect(session.fullscreenCalls, [true, false]);
    expect(find.byType(CrossAmpPage), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('auxiliary-close')));
    expect(session.closes, 1);
    expect(tester.takeException(), isNull);
  });

  for (final imported in [false, true]) {
    testWidgets(
        '${imported ? 'imported' : 'default'} karaoke chrome is readable at '
        '360px and double text size with keyboard', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.purple, BlendMode.src);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(300, 200);
      picture.dispose();
      addTearDown(image.dispose);
      final skin = imported ? _skin(image) : null;
      final palette = CrossAmpPalette.forSkin(skin);
      final session = PlayerSession(
          kind: 'main', window: null, rootId: 'main', owner: null);
      session.data = {'karaoke': fixture(), 'karaokeStage': fixture()};
      addTearDown(session.dispose);
      await tester.pumpWidget(
          _host(KaraokePage(session: session), skin: skin, textScale: 2));
      expect(find.byType(CrossAmpPage), findsOneWidget);
      final start = find.text('Import lyrics…');
      expect(
          Theme.of(tester.element(start)).colorScheme.primary, palette.accent);
      final content = find.byType(KaraokeContent).first;
      expect(
          tester
              .widgetList<ColoredBox>(find.descendant(
                  of: content, matching: find.byType(ColoredBox)))
              .first
              .color,
          palette.background);

      expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
              .style!
              .color,
          CrossAmpTheme.accent);
      expect(
          tester
              .widgetList<ColoredBox>(find.descendant(
                  of: find
                      .byKey(const ValueKey('mobile-karaoke-stage-content')),
                  matching: find.byType(ColoredBox)))
              .first
              .color,
          Colors.black);
      expect(tester.takeException(), isNull);

      final queries = <String>[];
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpWidget(_host(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => LrclibSearchDialog(
                  trackTitle: 'Reference song',
                  initialQuery: 'Reference artist',
                  trackDurationMs: 10000,
                  existingLyrics: false,
                  onSearch: (query) async {
                    queries.add(query);
                    return [];
                  },
                  onPreview: (_) async => {},
                  onSave: (_, __, ___) async {},
                  onCancel: () async {},
                ),
              ),
              child: const Text('Open lyrics'),
            ),
          ),
        ),
        skin: skin,
        textScale: 2,
      ));
      await tester.tap(find.text('Open lyrics'));
      await tester.pumpAndSettle();
      expect(find.byType(CrossAmpDialogFrame), findsOneWidget);
      expect(queries, isEmpty);
      final query = find.byKey(const ValueKey('lrclib-query'));
      await tester.ensureVisible(query);
      await tester.enterText(query, 'Edited query');
      expect(
          Theme.of(tester.element(query)).colorScheme.primary, palette.accent);
      final search = find.byKey(const ValueKey('lrclib-search'));
      await tester.ensureVisible(search);
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(queries, ['Edited query']);
      await tester.ensureVisible(find.text('Cancel').last);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(find.byType(LrclibSearchDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
