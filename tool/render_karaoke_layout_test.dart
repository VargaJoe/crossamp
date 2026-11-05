// Explicit host-font visual QA; generated images stay in ignored build/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/karaoke/karaoke_page.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/karaoke_content_test.dart' show fixture;

class _GallerySession extends PlayerSession {
  _GallerySession()
      : super(kind: 'main', window: null, rootId: 'main', owner: null) {
    data = {'karaoke': fixture(), 'karaokeStage': fixture()};
  }
  @override
  Future<void> start() async {}
  @override
  bool get mobileKaraokeVisible => true;
  @override
  Future<void> setMobileKaraokeVisible(bool value) async {}
  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {}
  @override
  Future<void> showAuxiliary(String panel) async =>
      onShowMobileAuxiliary?.call(panel);
}

Future<void> _frame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _more(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(const Key('mobile-more')));
  await _frame(tester);
  await tester.ensureVisible(find.byKey(Key(key)));
  await _frame(tester);
  await tester.tap(find.byKey(Key(key)));
  await _frame(tester);
}

Future<void> _captureCue(WidgetTester tester, GlobalKey boundary, String path,
    {bool fullscreen = false}) async {
  await tester.pump();
  final viewport = find.byKey(ValueKey(fullscreen
      ? 'karaoke-fullscreen-lyrics-viewport'
      : 'karaoke-embedded-lyrics-viewport'));
  final bounds = tester.getRect(viewport).inflate(.001);
  final cue = tester.getRect(find.byKey(const ValueKey('karaoke-current')));
  expect(
      bounds.contains(cue.topLeft) && bounds.contains(cue.bottomRight), isTrue,
      reason: '$path viewport=$bounds cue=$cue');
  expect(
      tester
          .state<ScrollableState>(
              find.descendant(of: viewport, matching: find.byType(Scrollable)))
          .position
          .pixels,
      0,
      reason: 'The active cue must be visible without manual scrolling.');
  for (final label in [
    'Smaller lyrics',
    'Larger lyrics',
    fullscreen ? 'Exit fullscreen' : 'Enter fullscreen'
  ]) {
    final control = find.byTooltip(label);
    expect(control.hitTestable(), findsOneWidget);
    expect(tester.getSize(control).shortestSide, greaterThanOrEqualTo(48));
  }
  expect(tester.takeException(), isNull);
  final image =
      (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary)
          .toImageSync(pixelRatio: 2);
  final bytes = await tester
      .runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
  image.dispose();
  await tester.runAsync(() async {
    await File(path).parent.create(recursive: true);
    await File(path).writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (family, path) in [
      ('Segoe UI', 'C:/Windows/Fonts/segoeui.ttf'),
      ('monospace', 'C:/Windows/Fonts/consola.ttf'),
    ]) {
      await (FontLoader(family)
            ..addFont(File(path).readAsBytes().then(ByteData.sublistView)))
          .load();
    }
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });
  for (final imported in [false, true]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets('render mobile karaoke imported=$imported text=$textScale',
          (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(const Color(0xff253142), BlendMode.src);
        final picture = recorder.endRecording();
        final image = picture.toImageSync(276, 116);
        picture.dispose();
        final skin = imported
            ? SkinImageCache(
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
                playlistNormal: const Color(0xffead6b6),
                playlistCurrent: const Color(0xffe8a852),
                playlistBackground: const Color(0xff151d2b),
                playlistSelectedBackground: const Color(0xff584632))
            : null;
        final session = _GallerySession()..skin = skin;
        final boundary = GlobalKey();
        final navigator = GlobalKey<NavigatorState>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
                SystemChannels.platform, (_) async => null);
        try {
          await tester.pumpWidget(RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  navigatorKey: navigator,
                  builder: (context, child) => CrossAmpFeatureScope(
                      skin: skin,
                      mobile: true,
                      child: MediaQuery(
                          data: MediaQuery.of(context).copyWith(
                              textScaler: TextScaler.linear(textScale)),
                          child: child!)),
                  home: MainWindowPage(session: session))));
          await _frame(tester);
          Future<void> capture(String mode) => _captureCue(
              tester,
              boundary,
              'build/karaoke-k1/components-followup/screenshots/mobile-'
              '${imported ? 'synthetic' : 'default'}-320x640-'
              'text${textScale.toInt()}-$mode.png');

          await capture('player-stage');
          await _more(tester, 'mobile-karaoke-settings');
          expect(find.byType(KaraokePage), findsOneWidget);
          await capture('settings-stage');
          navigator.currentState!.pop();
          await _frame(tester);
          expect(find.byType(KaraokePage), findsNothing);
          if (imported && textScale == 2) {
            await tester.tap(find.byTooltip('Larger lyrics'));
            await _frame(tester);
            await capture('player-stage-enlarged');
          }
          await tester.pumpWidget(const SizedBox());
        } finally {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
          session.dispose();
          image.dispose();
        }
      });
    }
  }
  for (final size in [
    const Size(640, 320),
    const Size(801, 360),
    const Size(1920, 1080),
    const Size(1080, 1920),
  ]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets('render actual fullscreen $size text$textScale',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final session = _GallerySession();
        final boundary = GlobalKey();
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
            SystemChannels.platform, (_) async => null);
        try {
          await tester.pumpWidget(RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  builder: (context, child) => CrossAmpFeatureScope(
                      mobile: true,
                      child: MediaQuery(
                          data: MediaQuery.of(context).copyWith(
                              textScaler: TextScaler.linear(textScale)),
                          child: child!)),
                  home: MainWindowPage(session: session))));
          await _frame(tester);
          await _more(tester, 'mobile-karaoke-fullscreen');
          await _captureCue(
              tester,
              boundary,
              'build/karaoke-k1/components-followup/screenshots/fullscreen-after-'
              '${size.width.toInt()}x${size.height.toInt()}-text${textScale.toInt()}.png',
              fullscreen: true);
          await tester.tap(find.byTooltip('Show playback controls'));
          await _frame(tester);
          await _captureCue(
              tester,
              boundary,
              'build/karaoke-k1/components-followup/screenshots/fullscreen-controls-'
              '${size.width.toInt()}x${size.height.toInt()}-text${textScale.toInt()}.png',
              fullscreen: true);
          await tester.tap(find.byTooltip('Exit fullscreen'));
          await _frame(tester);
          expect(find.byType(KaraokePage), findsNothing);
          expect(
              find.byKey(const Key('mobile-karaoke-surface')), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        } finally {
          messenger.setMockMethodCallHandler(SystemChannels.platform, null);
          session.dispose();
        }
      });
    }
  }
}
