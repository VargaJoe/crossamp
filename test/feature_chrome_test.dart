import 'dart:ui' as ui;

import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/skin/classic_auxiliary_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child,
        {bool mobile = false,
        SkinImageCache? skin,
        double scale = 1,
        double textScale = 1,
        double keyboard = 0}) =>
    MaterialApp(
      builder: (context, navigator) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              viewInsets: EdgeInsets.only(bottom: keyboard)),
          child: CrossAmpFeatureScope(
              skin: skin, mobile: mobile, scale: scale, child: navigator!)),
      home: child,
    );

void main() {
  test('default and imported themes cache and preserve playlist colour roles',
      () {
    final image = _image();
    addTearDown(image.dispose);
    final skin = _skin(image);
    expect(identical(CrossAmpTheme.material, CrossAmpTheme.material), isTrue);
    expect(identical(CrossAmpTheme.forSkin(skin), CrossAmpTheme.forSkin(skin)),
        isTrue);
    final theme = CrossAmpTheme.forSkin(skin);
    expect(theme.scaffoldBackgroundColor, skin.playlistBackground);
    expect(theme.colorScheme.onSurface, skin.playlistNormal);
    expect(theme.colorScheme.primary, skin.playlistCurrent);
    expect(theme.colorScheme.primaryContainer, skin.playlistSelectedBackground);
    expect(theme.colorScheme.onPrimaryContainer, skin.playlistNormal);
    expect(
        (theme.inputDecorationTheme.border! as OutlineInputBorder).borderRadius,
        BorderRadius.zero);
    expect(theme.toggleButtonsTheme.borderRadius, BorderRadius.zero);
    expect(CrossAmpTheme.forSkin(null).scaffoldBackgroundColor,
        CrossAmpTheme.background);
  });

  testWidgets(
      'feature chips use rectangular skin roles and mobile touch targets',
      (tester) async {
    final image = _image();
    addTearDown(image.dispose);
    final skin = _skin(image);
    var selected = false;
    final page = StatefulBuilder(
        builder: (_, setState) => Scaffold(
            body: Center(
                child: ChoiceChip(
                    label: const Text('Favorites'),
                    selected: selected,
                    onSelected: (value) => setState(() => selected = value)))));
    await tester.pumpWidget(_app(page, mobile: true, skin: skin));
    final chip = find.byType(ChoiceChip);
    expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
    final theme = ChipTheme.of(tester.element(chip));
    expect((theme.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.zero);
    expect(theme.selectedColor, skin.playlistSelectedBackground);
    expect(theme.labelStyle!.color, skin.playlistNormal);
    await tester.tap(chip);
    await tester.pump();
    expect(selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'desktop frame preserves back, explicit actions and opt-out policy',
      (tester) async {
    var actions = 0;
    await tester.pumpWidget(_app(Builder(
        builder: (context) => Scaffold(
            body: TextButton(
                onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                        builder: (_) => CrossAmpPage(
                            title: 'Library',
                            actions: [
                              TextButton(
                                  onPressed: () => actions++,
                                  child: const Text('Action'))
                            ],
                            body: const Text('Tracks')))),
                child: const Text('Open'))))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(ClassicAuxiliaryPanel), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    await tester.tap(find.text('Action'));
    expect(actions, 1);
    await tester.tap(find.byKey(const ValueKey('auxiliary-close')));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);

    await tester.pumpWidget(_app(const CrossAmpPage(
        title: 'Player menu',
        automaticallyImplyLeading: false,
        body: Text('Menu'))));
    expect(find.byKey(const ValueKey('auxiliary-close')), findsNothing);
    var closes = 0;
    await tester.pumpWidget(_app(CrossAmpPage(
        title: 'Detached',
        automaticallyImplyLeading: false,
        onClose: () => closes++,
        body: const Text('Content'))));
    await tester.tap(find.byKey(const ValueKey('auxiliary-close')));
    expect(closes, 1);
  });

  testWidgets('showDialog captures feature skin beneath the navigator',
      (tester) async {
    final image = _image();
    addTearDown(image.dispose);
    final skin = _skin(image);
    SkinImageCache? captured;
    Color? foreground;
    await tester.pumpWidget(MaterialApp(
        home: CrossAmpFeatureScope(
            skin: skin,
            scale: 2,
            child: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => showDialog<void>(
                            context: context,
                            builder: (context) {
                              captured = CrossAmpFeatureScope.of(context).skin;
                              foreground =
                                  Theme.of(context).colorScheme.onSurface;
                              return const CrossAmpDialog(
                                  title: Text('Captured'),
                                  content: Text('Palette'));
                            }),
                        child: const Text('Open')))))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(captured, same(skin));
    expect(foreground, skin.playlistNormal);
    final frame = tester
        .widget<ClassicAuxiliaryPanel>(find.byType(ClassicAuxiliaryPanel));
    expect(frame.skin, same(skin));
    expect(frame.scale, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'root feature scope updates active skin and scale on an open route',
      (tester) async {
    final image = _image();
    addTearDown(image.dispose);
    final skin = _skin(image);
    final settings = ValueNotifier(false);
    addTearDown(settings.dispose);
    await tester.pumpWidget(ValueListenableBuilder<bool>(
        valueListenable: settings,
        builder: (_, imported, __) => _app(
            const CrossAmpPage(title: 'Dynamic', body: Text('Body')),
            skin: imported ? skin : null,
            scale: imported ? 2 : 1)));
    final original = Theme.of(tester.element(find.text('Body')));
    settings.value = true;
    await tester.pump();
    final frame = tester
        .widget<ClassicAuxiliaryPanel>(find.byType(ClassicAuxiliaryPanel));
    expect(frame.skin, same(skin));
    expect(frame.scale, 2);
    expect(Theme.of(tester.element(find.text('Body'))).colorScheme.onSurface,
        skin.playlistNormal);
    expect(identical(original, Theme.of(tester.element(find.text('Body')))),
        isFalse);
  });

  testWidgets('short dialog wraps content instead of filling the desktop route',
      (tester) async {
    await tester.pumpWidget(_app(const CrossAmpDialog(
        title: Text('Confirm'),
        content: Text('Keep this choice?'),
        actions: [TextButton(onPressed: null, child: Text('Keep'))])));
    expect(tester.getSize(find.byType(ClassicAuxiliaryPanel)).height,
        lessThan(220));
    expect(tester.takeException(), isNull);
  });

  testWidgets('275x116 desktop dialog keeps confirmation reachable',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(275, 116);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var confirmed = false;
    await tester.pumpWidget(_app(CrossAmpDialog(
        title: const Text('Preset'),
        content: const SizedBox(height: 32, child: TextField()),
        contentPadding: EdgeInsets.zero,
        actions: [
          TextButton(
              onPressed: () => confirmed = true, child: const Text('Save'))
        ])));
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    expect(confirmed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile header/actions and keyboard dialog fit 320dp double text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_app(
        CrossAmpPage(
            title: 'Readable long feature title',
            onClose: () {},
            actions: [
              TextButton(onPressed: () {}, child: const Text('Refresh'))
            ],
            body: const Text('Content')),
        mobile: true,
        textScale: 2));
    expect(tester.getSize(find.byTooltip('Close')).height,
        greaterThanOrEqualTo(48));
    expect(tester.getSize(find.widgetWithText(TextButton, 'Refresh')).height,
        greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);

    var saved = false;
    await tester.pumpWidget(_app(
        CrossAmpDialog(
            title: const Text('A longer dialog title'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              const TextField(),
              for (var i = 0; i < 12; i++) Text('Entry $i')
            ]),
            actions: [
              TextButton(
                  onPressed: () => saved = true, child: const Text('Save'))
            ]),
        mobile: true,
        textScale: 2,
        keyboard: 260));
    expect(
        tester
            .getRect(find.byKey(const ValueKey('crossamp-dialog-surface')))
            .bottom,
        lessThanOrEqualTo(380));
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    expect(saved, isTrue);
    expect(tester.takeException(), isNull);
  });
}

ui.Image _image() {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xff765432), BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(276, 116);
  picture.dispose();
  return image;
}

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
    playlistNormal: const Color(0xffebc183),
    playlistCurrent: const Color(0xff44cdef),
    playlistBackground: const Color(0xff171b31),
    playlistSelectedBackground: const Color(0xff56375a));
