import 'dart:ui' as ui;

import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/skin/classic_auxiliary_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, Size size, {GlobalKey? boundary}) => MaterialApp(
    home: Scaffold(
        body: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
                key: boundary,
                child: SizedBox.fromSize(size: size, child: child)))));

void main() {
  test('native viewport helper includes a footer in unscaled logical pixels', () {
    expect(classicAuxiliaryInsets(1), const EdgeInsets.fromLTRB(12, 20, 20, 18));
    expect(classicAuxiliaryInsets(2, footerHeight: 20),
        const EdgeInsets.fromLTRB(24, 40, 40, 56));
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
      expect(tester.getRect(find.byKey(child)),
          Rect.fromLTRB(inset.left, inset.top, 600 - inset.right,
              400 - inset.bottom));
      expect(tester.getSize(find.byKey(footer)).height, 20);
      expect(tester.getRect(find.byKey(footer)).bottom, 400 - 18 * scale);
      expect(tester.widget<Text>(find.text('Readable')).style!.fontSize, 12);
      expect(find.byType(FittedBox), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('resize uses global pointer positions and ends once at ${scale}x',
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
      final down = tester.getCenter(find.byKey(const ValueKey('auxiliary-resize')));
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

  testWidgets('drag and close use their own regions; no footer leaves full client',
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

  testWidgets('skinned tiles omit the PLAYLIST caption and action sprite regions',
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
    final rendered = (boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary)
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
          reason: 'Caption/action sprite poison appeared in the auxiliary frame');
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
