// Explicit real-font raster QA. Run once with the default Segoe UI, then with:
// flutter test tool/render_title_layout_test.dart
//   --dart-define=CROSSAMP_TITLE_QA_FONT=roboto
// The latter aliases the Flutter engine's actual Android Roboto font as the
// missing Segoe UI family. Output stays in ignored build/.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/mobile_skin_composition_test.dart'
    show PhoneFixture, navigationAction, routeFrame, viewport;
import '../test/skin_panels_test.dart' show atlas, mainPanel, playlistSkin;

const _title = 'Zug a volga gjpqy ÁÉÖÜ';
const _font =
    String.fromEnvironment('CROSSAMP_TITLE_QA_FONT', defaultValue: 'segoe');
const _output = 'build/karaoke-k1/android-ui-polish';

class _TitleFixture extends PhoneFixture {
  _TitleFixture(this.skin);
  final SkinImageCache? skin;
  @override
  Widget player(BuildContext context) =>
      mainPanel(skin: skin, title: _title, shaded: shaded);
}

Future<({double ink, Rect bounds})> _ink(WidgetTester tester, Size size,
    double scale, void Function(Canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder)..scale(scale));
  final picture = recorder.endRecording();
  final image = picture.toImageSync(
      (size.width * scale).ceil(), (size.height * scale).ceil());
  picture.dispose();
  final bytes = (await tester
      .runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
  var ink = 0.0;
  var left = image.width, right = -1, top = image.height, bottom = -1;
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final alpha = bytes.getUint8((y * image.width + x) * 4 + 3);
      ink += alpha / 255;
      if (alpha > 0) {
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
      }
    }
  }
  image.dispose();
  return (
    ink: ink,
    bounds: Rect.fromLTRB(
        left / scale, top / scale, (right + 1) / scale, (bottom + 1) / scale)
  );
}

Future<void> _capture(
    WidgetTester tester, GlobalKey boundary, String name) async {
  final image =
      (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary)
          .toImageSync(pixelRatio: 2);
  final bytes = await tester
      .runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
  image.dispose();
  await tester.runAsync(() async {
    await Directory(_output).create(recursive: true);
    await File('$_output/title-$_font-$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    var path =
        '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts/segoeui.ttf';
    if (_font == 'roboto') {
      final config = File('.dart_tool/package_config.json');
      final packages =
          jsonDecode(await config.readAsString())['packages'] as List;
      final flutter = packages.singleWhere((p) => p['name'] == 'flutter');
      path = config.absolute.uri
          .resolve("${flutter['rootUri']}/")
          .resolve(
              '../../engine/src/flutter/txt/third_party/fonts/Roboto-Regular.ttf')
          .toFilePath();
    }
    await (FontLoader('Segoe UI')
          ..addFont(File(path).readAsBytes().then(ByteData.sublistView)))
        .load();
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });

  testWidgets('real font complete title survives compact and fullscreen clips',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await viewport(tester, const Size(360, 800));
    final reference = TextPainter(
        text: const TextSpan(
            text: _title,
            style: TextStyle(
                fontSize: 7,
                fontFamily: 'Segoe UI',
                color: CrossAmpTheme.accent)),
        textDirection: TextDirection.ltr)
      ..layout();
    addTearDown(reference.dispose);
    final line = reference.computeLineMetrics().single;
    final report = <String, dynamic>{
      'font': _font,
      'text': _title,
      'fontSize': 7,
      'naturalLineHeight': reference.height,
      'ascent': line.ascent,
      'descent': line.descent,
      'baseline': line.baseline,
      'renders': <Map<String, dynamic>>[],
    };
    // Reproduce the old six-pixel, forced-height slot with an unclipped control.
    final old = TextPainter(
        text: const TextSpan(
            text: _title,
            style: TextStyle(
                fontSize: 7,
                height: 1,
                fontFamily: 'Segoe UI',
                color: CrossAmpTheme.accent)),
        textDirection: TextDirection.ltr)
      ..layout();
    final oldFull = await _ink(tester, const Size(154, 20), 12,
        (canvas) => old.paint(canvas, Offset.zero));
    final oldClipped = await _ink(tester, const Size(154, 20), 12, (canvas) {
      canvas.clipRect(const Rect.fromLTWH(0, 0, 154, 6));
      old.paint(canvas, Offset.zero);
    });
    old.dispose();
    report['oldSixPixelInkRetained'] = oldClipped.ink / oldFull.ink;
    expect(oldClipped.ink / oldFull.ink, lessThan(.99),
        reason: 'The real font must reproduce the reported clipping.');
    final fixture = _TitleFixture(null)
      ..eqVisible = false
      ..playlistVisible = false;
    addTearDown(fixture.dispose);
    final boundary = GlobalKey();
    await tester.pumpWidget(
        RepaintBoundary(key: boundary, child: fixture.host(fontScale: 2)));
    await routeFrame(tester);

    Future<void> verify(String mode) async {
      final title = find.bySemanticsLabel(_title);
      final paintFinder =
          find.descendant(of: title, matching: find.byType(CustomPaint));
      expect(paintFinder, findsOneWidget);
      final widget = tester.widget<CustomPaint>(paintFinder);
      final box = tester.renderObject<RenderBox>(paintFinder);
      final scale = box.getTransformTo(null).getMaxScaleOnAxis();
      final size = box.size;
      expect(reference.height, lessThanOrEqualTo(size.height));
      final y = (size.height - line.ascent - line.descent) / 2 +
          line.ascent -
          line.baseline;
      // Render both on an oversized canvas: only the production painter clips.
      // Compare complete alpha coverage, including g/j/p/q/y and accent pixels.
      final actual = await _ink(tester, Size(size.width, 20), scale * 3,
          (canvas) => widget.painter!.paint(canvas, size));
      final complete = await _ink(tester, Size(size.width, 20), scale * 3,
          (canvas) => reference.paint(canvas, Offset(0, y)));
      debugPrint('$mode size=$size scale=$scale natural=${reference.height} '
          'ascent=${line.ascent} descent=${line.descent} base=${line.baseline} y=$y '
          'actual=$actual complete=$complete');
      expect(actual.ink / complete.ink, closeTo(1, .00001),
          reason: '$mode must retain every rasterized glyph pixel.');
      expect(actual.bounds.top, greaterThanOrEqualTo(0));
      expect(actual.bounds.bottom, lessThanOrEqualTo(size.height));
      (report['renders'] as List).add({
        'mode': mode,
        'panelScale': scale,
        'clipHeight': size.height,
        'inkBounds': actual.bounds.toString(),
        'inkRetained': actual.ink / complete.ink,
      });
      await _capture(tester, boundary, mode);
      expect(tester.takeException(), isNull);
    }

    await verify('compact');
    await navigationAction(tester, 'mobile-focus-player');
    tester.view.physicalSize = const Size(800, 360);
    await routeFrame(tester);
    await verify('fullscreen');
    await Navigator.of(tester.element(find.bySemanticsLabel(_title)))
        .maybePop();
    tester.view.physicalSize = const Size(360, 800);
    await routeFrame(tester);
    fixture.update(() => fixture.shaded = true);
    await routeFrame(tester);
    await verify('shaded');
    await tester.pumpWidget(const SizedBox());

    // A synthetic TEXT.BMP deliberately marks all six glyph rows. Imported
    // skins must keep those exact rows, original y=27 and fixed five-pixel width.
    final bitmap = atlas(276, 116,
        [(const Rect.fromLTWH(0, 0, 155, 18), const Color(0xff33cc66))]);
    final imported = _TitleFixture(playlistSkin(bitmap))
      ..eqVisible = false
      ..playlistVisible = false;
    addTearDown(imported.dispose);
    await tester.pumpWidget(
        RepaintBoundary(key: boundary, child: imported.host(fontScale: 2)));
    await routeFrame(tester);
    Future<void> verifyBitmap(String mode) async {
      final title = find.bySemanticsLabel(_title);
      final paintFinder =
          find.descendant(of: title, matching: find.byType(CustomPaint));
      final paint = tester.widget<CustomPaint>(paintFinder);
      final box = tester.renderObject<RenderBox>(paintFinder);
      expect(box.size, const Size(154, 6));
      final raster = await _ink(tester, const Size(154, 12), 12,
          (canvas) => paint.painter!.paint(canvas, box.size));
      expect(raster.bounds, Rect.fromLTWH(0, 0, _title.length * 5, 6));
      final panel = find.byType(mainPanel().runtimeType);
      final panelBox = tester.renderObject<RenderBox>(panel);
      final origin = panelBox.globalToLocal(box.localToGlobal(Offset.zero));
      expect(origin.dx, closeTo(111, .001));
      expect(origin.dy, closeTo(27, .001));
      await _capture(tester, boundary, mode);
    }

    await verifyBitmap('imported-compact');
    await navigationAction(tester, 'mobile-focus-player');
    tester.view.physicalSize = const Size(800, 360);
    await routeFrame(tester);
    await verifyBitmap('imported-fullscreen');
    await tester.pumpWidget(const SizedBox());
    bitmap.dispose();
    await tester.runAsync(() async {
      await File('$_output/title-$_font-metrics.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    });
  });
}
