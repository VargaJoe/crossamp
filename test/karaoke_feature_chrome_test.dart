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
        double textScale = 1,
        VoidCallback? onDrag}) =>
    MaterialApp(
      builder: (context, child) => CrossAmpFeatureScope(
        skin: skin,
        mobile: mobile,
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
  _DesktopStageSession()
      : super(kind: 'karaokeStage', window: null, rootId: 'main', owner: null) {
    data = {'karaoke': fixture()};
  }

  final fullscreenCalls = <bool>[];
  final movedDisplays = <String>[];
  int closes = 0, resizeStarts = 0, resizeUpdates = 0, resizeEnds = 0;

  @override
  bool get desktop => true;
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
      session.data = {'karaoke': fixture()};
      addTearDown(session.dispose);
      await tester.pumpWidget(
          _host(KaraokePage(session: session), skin: skin, textScale: 2));
      expect(find.byType(CrossAmpPage), findsOneWidget);
      final start = find.text('Start karaoke');
      expect(
          Theme.of(tester.element(start)).colorScheme.primary, palette.accent);
      final content = find.byType(KaraokeContent);
      expect(
          tester
              .widgetList<ColoredBox>(find.descendant(
                  of: content, matching: find.byType(ColoredBox)))
              .first
              .color,
          palette.background);
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey('karaoke-current')), 300,
          scrollable: find.byType(Scrollable).first);
      expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
              .style!
              .color,
          CrossAmpTheme.accent);
      expect(
          (tester
                  .widget<DecoratedBox>(
                      find.byKey(const ValueKey('karaoke-stage-preview')))
                  .decoration as BoxDecoration)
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
