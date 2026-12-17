import 'dart:ui' as ui;

import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/skin/classic_auxiliary_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'skin_panels_test.dart' show playlistPanel;

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('default component resize arrow matches playlist at ${scale}x',
        (tester) async {
      Future<List<int>> arrow(Widget child, Size size) async {
        final boundary = GlobalKey();
        await tester.pumpWidget(MaterialApp(
            home: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox.fromSize(size: size, child: child)))));
        await tester.pump();
        final icon = find.byIcon(Icons.south_east);
        expect(icon, findsOneWidget);
        final crop = tester
            .getRect(icon)
            .shift(-tester.getTopLeft(find.byKey(boundary)));
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = render.toImageSync();
        final bytes = (await tester.runAsync(
            () => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
        final pixels = <int>[];
        // Ignore the outer edge painted by each frame; compare the actual glyph.
        for (var y = crop.top.round(); y < crop.bottom.round() - 2; y++) {
          for (var x = crop.left.round(); x < crop.right.round() - 2; x++) {
            final offset = (y * image.width + x) * 4;
            pixels.add((bytes.getUint8(offset) << 16) |
                (bytes.getUint8(offset + 1) << 8) |
                bytes.getUint8(offset + 2));
          }
        }
        image.dispose();
        return pixels;
      }

      final reference = await arrow(
          Align(
              alignment: Alignment.topLeft,
              child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                      width: 275,
                      height: 232,
                      child: playlistPanel(const [], resize: () {})))),
          Size(275 * scale, 232 * scale));
      final actual = await arrow(
          ClassicAuxiliaryPanel(
              title: 'Karaoke',
              scale: scale,
              onClose: () {},
              onResizeStart: (_) {},
              child: const SizedBox()),
          Size(275 * scale, 232 * scale));
      expect(actual, reference);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'imported resize corner preserves every PLEDIT pixel at ${scale}x',
        (tester) async {
      const corner = Color(0xffcc55aa);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawColor(Colors.black, BlendMode.src);
      canvas.drawRect(
          const Rect.fromLTWH(256, 92, 20, 18), Paint()..color = corner);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(276, 110);
      picture.dispose();
      final skin = SkinImageCache(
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
      await tester.pumpWidget(MaterialApp(
          home: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                  key: boundary,
                  child: SizedBox(
                      width: 420,
                      height: 300,
                      child: ClassicAuxiliaryPanel(
                          title: 'Karaoke',
                          skin: skin,
                          scale: scale,
                          onClose: () {},
                          onResizeStart: (_) {},
                          child: const SizedBox()))))));
      final rendered = (boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImageSync();
      final bytes = (await tester.runAsync(
          () => rendered.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
      for (var y = 300 - (18 * scale).round(); y < 300; y++) {
        for (var x = 420 - (20 * scale).round(); x < 420; x++) {
          final offset = (y * 420 + x) * 4;
          expect([
            bytes.getUint8(offset),
            bytes.getUint8(offset + 1),
            bytes.getUint8(offset + 2)
          ], [
            0xcc,
            0x55,
            0xaa
          ], reason: 'An overlay replaced imported corner pixel ($x,$y).');
        }
      }
      rendered.dispose();
      await tester.pumpWidget(const SizedBox());
      image.dispose();
    });
  }
}
