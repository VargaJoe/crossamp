import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/skin/skin_panels.dart';
import 'package:cross_amp/ui/skin/sprite_atlas.dart';
import 'package:flutter/material.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void noop() {}
ClassicMainPanel mainPanel(
        {SkinImageCache? skin,
        String title = 'Track',
        String seekIdentity = 'track-a',
        String playback = 'playing',
        VoidCallback? play,
        ValueChanged<Duration>? seek,
        ValueChanged<double>? volume,
        double balanceValue = 0,
        ValueChanged<double>? balance,
        int? sampleRate,
        int? channels,
        int? bitrateKbps,
        String? transitionStatus,
        bool live = false,
        Duration duration = const Duration(minutes: 30),
        bool remaining = false,
        bool shaded = false}) =>
    ClassicMainPanel(
      skin: skin,
      title: title,
      transitionStatus: transitionStatus,
      position: const Duration(minutes: 12, seconds: 34),
      duration: duration,
      seekIdentity: seekIdentity,
      live: live,
      playback: playback,
      volume: .5,
      balance: balanceValue,
      onBalanceChanged: balance,
      sampleRate: sampleRate,
      channels: channels,
      bitrateKbps: bitrateKbps,
      eqVisible: true,
      playlistVisible: true,
      shaded: shaded,
      remaining: remaining,
      onPlay: play ?? noop,
      onPause: noop,
      onStop: noop,
      onPrevious: noop,
      onNext: noop,
      onOpenSources: noop,
      onToggleEq: noop,
      onTogglePlaylist: noop,
      onOpenMenu: noop,
      onMinimize: noop,
      onClose: noop,
      onToggleShade: noop,
      onToggleTime: noop,
      onDrag: noop,
      onVolumeChanged: volume ?? (_) {},
      onSeek: seek ?? (_) {},
    );
Widget host(Widget panel, {Size size = const Size(275, 116), Key? boundary}) =>
    MaterialApp(
        builder: (_, child) =>
            CrossAmpFeatureScope(mobile: false, child: child!),
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox.fromSize(size: size, child: panel)))));

ClassicPlaylistPanel playlistPanel(List<PlaylistEntryView> entries,
        {SkinImageCache? skin,
        ValueChanged<int>? play,
        ValueChanged<int>? remove,
        ValueChanged<List<int>>? removeBatch,
        void Function(int, int)? reorder,
        VoidCallback? resize,
        ValueChanged<Offset>? resizeStart,
        ValueChanged<Offset>? resizeUpdate,
        VoidCallback? resizeEnd,
        VoidCallback? load,
        VoidCallback? save,
        VoidCallback? clear,
        VoidCallback? close,
        VoidCallback? toggleShade,
        bool shaded = false}) =>
    ClassicPlaylistPanel(
        skin: skin,
        entries: entries,
        currentIndex: -1,
        shaded: shaded,
        onDrag: noop,
        onClose: close ?? noop,
        onToggleShade: toggleShade ?? noop,
        onAddFiles: noop,
        onAddFolder: noop,
        onClear: clear ?? noop,
        onPlayIndex: play ?? (_) {},
        onRemoveIndex: remove ?? (_) {},
        onRemoveIndices: removeBatch,
        onReorder: reorder ?? (_, __) {},
        onResize: resize,
        onResizeStart: resizeStart,
        onResizeUpdate: resizeUpdate,
        onResizeEnd: resizeEnd,
        onLoadPlaylist: load,
        onSavePlaylist: save);
ui.Image atlas(int width, int height, List<(Rect, Color)> rects) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xff101010), BlendMode.src);
  for (final item in rects) {
    canvas.drawRect(item.$1, Paint()..color = item.$2);
  }
  final picture = recorder.endRecording();
  final image = picture.toImageSync(width, height);
  picture.dispose();
  return image;
}

Future<Color> pixel(WidgetTester tester, GlobalKey key, int x, int y) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = boundary.toImageSync(pixelRatio: 1);
  final bytes = (await tester
      .runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
  final index = (y * image.width + x) * 4;
  final color = Color.fromARGB(bytes.getUint8(index + 3), bytes.getUint8(index),
      bytes.getUint8(index + 1), bytes.getUint8(index + 2));
  image.dispose();
  return color;
}

SkinImageCache playlistSkin(ui.Image image) => SkinImageCache(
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

// Optional local acceptance fixture: sample skins are deliberately untracked.
// Read the ZIP directory rather than depending on Rust/FFI to inspect a sprite.
Future<ui.Image> localPledit(WidgetTester tester, String path) async {
  return (await tester.runAsync(() async {
    final zip = await File(path).readAsBytes();
    final data = ByteData.sublistView(zip);
    var end = zip.length - 22;
    while (end >= 0 && data.getUint32(end, Endian.little) != 0x06054b50) {
      end--;
    }
    if (end < 0) throw const FormatException('Missing ZIP directory.');
    var entry = data.getUint32(end + 16, Endian.little);
    final count = data.getUint16(end + 10, Endian.little);
    for (var i = 0; i < count; i++) {
      final nameLength = data.getUint16(entry + 28, Endian.little);
      final name = String.fromCharCodes(
          zip.sublist(entry + 46, entry + 46 + nameLength));
      if (name.toLowerCase().endsWith('pledit.bmp')) {
        final compression = data.getUint16(entry + 10, Endian.little);
        final compressedSize = data.getUint32(entry + 20, Endian.little);
        final local = data.getUint32(entry + 42, Endian.little);
        final start = local +
            30 +
            data.getUint16(local + 26, Endian.little) +
            data.getUint16(local + 28, Endian.little);
        final compressed = zip.sublist(start, start + compressedSize);
        final bytes = compression == 0
            ? compressed
            : compression == 8
                ? ZLibCodec(raw: true).decode(compressed)
                : throw FormatException(
                    'Unsupported fixture ZIP method $compression.');
        final codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes));
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }
      entry += 46 +
          nameLength +
          data.getUint16(entry + 30, Endian.little) +
          data.getUint16(entry + 32, Endian.little);
    }
    throw const FormatException('Missing fixture PLEDIT.BMP.');
  }))!;
}

void main() {
  testWidgets(
      'transition status is discoverable without changing skin geometry',
      (tester) async {
    for (final shaded in [false, true]) {
      await tester.pumpWidget(host(
          mainPanel(
              shaded: shaded,
              transitionStatus:
                  'Beat-synced crossfade. Beat timing uncertain; using crossfade.'),
          size: Size(275, shaded ? 14 : 116)));
      final tooltip = find.byWidgetPredicate((widget) =>
          widget is Tooltip &&
          (widget.message?.contains('Beat timing uncertain') ?? false));
      expect(tooltip, findsOneWidget);
      expect((tester.widget(tooltip) as Tooltip).message,
          contains('Player menu → Transition between tracks'));
      expect(tester.getSize(find.byType(ClassicMainPanel)),
          Size(275, shaded ? 14 : 116));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  test('digits keep canonical 9x13 geometry and colon gap', () {
    expect(ClassicSprites.digit(9), const Rect.fromLTWH(81, 0, 9, 13));
    expect(ClassicSprites.digitPositions, [48, 60, 78, 90]);
    expect(ClassicSprites.eqFrame(-12), const Rect.fromLTWH(13, 164, 14, 63));
    expect(ClassicSprites.eqFrame(12), const Rect.fromLTWH(208, 229, 14, 63));
    expect(ClassicSprites.volumeFrame(1), const Rect.fromLTWH(0, 405, 68, 13));
  });
  testWidgets('fallback transport, seek and volume are functional',
      (tester) async {
    var plays = 0;
    Duration? seek;
    double? volume;
    await tester.pumpWidget(host(mainPanel(
        play: () => plays++,
        seek: (v) => seek = v,
        volume: (v) => volume = v)));
    expect(tester.getSize(find.byType(ClassicMainPanel)), const Size(275, 116));
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(plays, 1);
    await tester.tapAt(const Offset(262, 77));
    await tester.pump();
    expect(seek, const Duration(minutes: 30));
    await tester.tapAt(const Offset(108, 62));
    await tester.pump();
    expect(volume, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('seek drag previews locally and commits only its final position',
      (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(host(mainPanel(seek: seeks.add)));
    final gesture = await tester.startGesture(const Offset(50, 77));
    for (var x = 60.0; x <= 240; x += 10) {
      await gesture.moveTo(Offset(x, 77));
      await tester.pump();
    }
    expect(seeks, isEmpty,
        reason:
            'Dragging must not queue decoder reopens for intermediate positions');
    await tester.pumpWidget(
        host(mainPanel(title: 'Updated metadata', seek: seeks.add)));
    await gesture.up();
    await tester.pump();
    expect(seeks, hasLength(1));
    expect(seeks.single.inSeconds, closeTo(1722, 1));
    final canceled = await tester.startGesture(const Offset(100, 77));
    await canceled.moveTo(const Offset(200, 77));
    await canceled.cancel();
    await tester.pump();
    expect(seeks, hasLength(1),
        reason: 'Canceled seek must not reach the audio owner');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shaded seek commits on release and ignores another pointer',
      (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(host(mainPanel(shaded: true, seek: seeks.add),
        size: const Size(275, 14)));
    final gesture = await tester.startGesture(const Offset(230, 7), pointer: 1);
    await gesture.moveTo(const Offset(242, 7));
    final other = await tester.startGesture(const Offset(228, 7), pointer: 2);
    await other.cancel();
    await tester.pump();
    expect(seeks, isEmpty);
    await gesture.up();
    await tester.pump();
    expect(seeks, [const Duration(minutes: 30)]);
    // Accessibility/keyboard steps remain immediate discrete commands.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(seeks, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('track change or Stop cancels a pending seek preview',
      (tester) async {
    for (final shaded in [false, true]) {
      for (final replacement in ['track-b', 'stopped', 'ended']) {
        final seeks = <Duration>[];
        await tester
            .pumpWidget(host(mainPanel(shaded: shaded, seek: seeks.add)));
        final down = shaded ? const Offset(230, 7) : const Offset(50, 77);
        final gesture = await tester.startGesture(down);
        await gesture.moveBy(const Offset(5, 0));
        await tester.pumpWidget(host(mainPanel(
            shaded: shaded, title: 'Updated metadata', seek: seeks.add)));
        await tester.pumpWidget(host(mainPanel(
            shaded: shaded,
            seekIdentity: replacement == 'track-b' ? replacement : 'track-a',
            playback: replacement == 'track-b' ? 'playing' : replacement,
            seek: seeks.add)));
        await gesture.up();
        await tester.pump();
        expect(seeks, isEmpty, reason: '$shaded/$replacement');
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('volume drag still updates before pointer release',
      (tester) async {
    final values = <double>[];
    await tester.pumpWidget(host(mainPanel(volume: values.add)));
    final gesture = await tester.startGesture(const Offset(117, 62));
    await gesture.moveTo(const Offset(151, 62));
    await tester.pump();
    expect(values.length, greaterThan(1));
    expect(values.last, greaterThan(values.first));
    await gesture.up();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('balance reaches both sides and double click centers',
      (tester) async {
    double? balance;
    await tester.pumpWidget(host(mainPanel(balance: (v) => balance = v)));
    await tester.tapAt(const Offset(178, 63));
    await tester.pump(const Duration(milliseconds: 400));
    expect(balance, -1);
    await tester.tapAt(const Offset(214, 63));
    await tester.pump(const Duration(milliseconds: 400));
    expect(balance, 1);
    await tester.tapAt(const Offset(190, 63));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(190, 63));
    await tester.pump(const Duration(milliseconds: 400));
    expect(balance, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('source format displays known values and unknown indicators',
      (tester) async {
    await tester.pumpWidget(host(mainPanel()));
    expect(find.byTooltip('Source bitrate: Unknown'), findsOneWidget);
    expect(find.byTooltip('Source sample rate: Unknown'), findsOneWidget);
    expect(find.byTooltip('Mono indicator: Source channels unknown'),
        findsOneWidget);
    await tester.pumpWidget(
        host(mainPanel(sampleRate: 44100, channels: 2, bitrateKbps: 192)));
    expect(find.byTooltip('Source bitrate: 192 kbps'), findsOneWidget);
    expect(find.byTooltip('Source sample rate: 44.1 kHz'), findsOneWidget);
    expect(find.byTooltip('Stereo indicator: 2 source channels; active'),
        findsOneWidget);
    expect(find.byTooltip('Mono indicator: 2 source channels; inactive'),
        findsOneWidget);
    final indicator = tester.widget<Semantics>(find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'Stereo source indicator'));
    expect(indicator.properties.button, isNull);
    expect(tester.takeException(), isNull);
  });
  testWidgets('marquee follows rendered title width for default and skin fonts',
      (tester) async {
    final image = atlas(400, 450, const []);
    for (final skin in [playlistSkin(image), null]) {
      for (final input in [
        ('Track', false),
        (List.filled(30, 'W').join(), skin == null),
        (List.filled(40, 'W').join(), true),
        ('Track', false),
      ]) {
        await tester.pumpWidget(host(mainPanel(skin: skin, title: input.$1)));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.hasRunningAnimations, input.$2,
            reason:
                '${skin == null ? 'Default' : 'TEXT.BMP'} title ${input.$1.length} characters');
      }
    }
    await tester.pumpWidget(const SizedBox());
    image.dispose();
  });
  testWidgets('default marquee repeats with a fixed 25 pixel gap',
      (tester) async {
    final boundary = GlobalKey();
    // Ahem renders the test font's W as a solid block, so the visible blank run
    // between copies measures the gap without reading marquee implementation.
    await tester.pumpWidget(host(mainPanel(title: List.filled(30, 'W').join()),
        boundary: boundary));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = render.toImageSync(pixelRatio: 1);
    final bytes = (await tester
        .runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    final ink = [
      for (var x = 111; x < 265; x++)
        bytes.getUint8((30 * image.width + x) * 4) == 0xa7 &&
            bytes.getUint8((30 * image.width + x) * 4 + 1) == 0xef &&
            bytes.getUint8((30 * image.width + x) * 4 + 2) == 0x74
    ];
    image.dispose();
    expect(ink.first, isTrue);
    expect(ink.last, isTrue);
    var gap = 0, longestGap = 0;
    for (final painted in ink) {
      gap = painted ? 0 : gap + 1;
      if (gap > longestGap) longestGap = gap;
    }
    expect(longestGap, 25);
    await tester.pumpWidget(const SizedBox());
  });
  for (final scale in [1, 2]) {
    testWidgets(
        'timer and source overlays preserve skin background at ${scale}x',
        (tester) async {
      final image = atlas(400, 450, [
        (const Rect.fromLTWH(0, 0, 155, 18), Colors.orange),
      ]);
      final boundary = GlobalKey();
      for (final skin in [playlistSkin(image), null]) {
        await tester.pumpWidget(host(
            FittedBox(
                child: SizedBox(
                    width: 275,
                    height: 116,
                    child: mainPanel(skin: skin, live: true))),
            size: Size(275.0 * scale, 116.0 * scale),
            boundary: boundary));
        await tester.pump();
        final expected = Color(skin == null ? 0xff151c22 : 0xff080b08);
        for (final sample in [const Offset(39, 27), const Offset(125, 44)]) {
          expect(
              await pixel(tester, boundary, sample.dx.toInt() * scale,
                  sample.dy.toInt() * scale),
              expected,
              reason:
                  '${skin == null ? 'Default' : 'Skin'} overlay at $sample');
        }
        if (skin != null) {
          expect(await pixel(tester, boundary, 112 * scale, 44 * scale),
              const Color(0xffff9800),
              reason: 'The synthetic TEXT.BMP glyph must remain visible.');
        }
      }
      await tester.pumpWidget(const SizedBox());
      image.dispose();
    });
  }
  testWidgets('source values preserve skin unit pixels at both classic scales',
      (tester) async {
    final base = atlas(400, 450, [
      (const Rect.fromLTWH(127, 43, 18, 6), Colors.pink),
      (const Rect.fromLTWH(167, 43, 18, 6), Colors.cyan),
    ]);
    final font = atlas(155, 18, [
      (const Rect.fromLTWH(0, 6, 50, 6), Colors.green),
      (const Rect.fromLTWH(75, 6, 5, 6), Colors.grey), // Minus / unknown.
      (const Rect.fromLTWH(95, 6, 5, 6), Colors.orange), // Plus / overflow.
    ]);
    final skin = SkinImageCache(
        mainBmp: base,
        cbuttons: base,
        titleBar: base,
        posBar: base,
        numbers: base,
        playPaus: base,
        shufRep: base,
        volume: base,
        balance: base,
        eqMain: base,
        pledit: base,
        monoster: base,
        text: font);
    final boundary = GlobalKey();
    for (final scale in [1, 2]) {
      for (final input in [
        (null, null, Colors.grey, Colors.grey),
        (44100, 192, Colors.green, Colors.green),
        (48000, 320, Colors.green, Colors.green),
        (96000, 999, Colors.green, Colors.green),
        (192000, 1411, Colors.orange, Colors.orange),
      ]) {
        await tester.pumpWidget(host(
            FittedBox(
                child: SizedBox(
                    width: 275,
                    height: 116,
                    child: mainPanel(
                        skin: skin,
                        sampleRate: input.$1,
                        bitrateKbps: input.$2))),
            size: Size(275.0 * scale, 116.0 * scale),
            boundary: boundary));
        await tester.pump();
        expect(
            (await pixel(tester, boundary, 112 * scale, 44 * scale)).toARGB32(),
            input.$4.toARGB32());
        expect(
            (await pixel(tester, boundary, 157 * scale, 44 * scale)).toARGB32(),
            input.$3.toARGB32());
        // These MAIN.BMP pixels belong to kbps/kHz, outside numeric fields.
        for (final x in [127, 133, 144]) {
          expect(
              (await pixel(tester, boundary, x * scale, 44 * scale)).toARGB32(),
              Colors.pink.toARGB32());
        }
        for (final x in [167, 173, 184]) {
          expect(
              (await pixel(tester, boundary, x * scale, 44 * scale)).toARGB32(),
              Colors.cyan.toARGB32());
        }
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpWidget(const SizedBox());
    base.dispose();
    font.dispose();
  });
  testWidgets('compact source fields retain exact values in accessible details',
      (tester) async {
    for (final input in [(44100, '44.1'), (44101, '44.101'), (192000, '192')]) {
      await tester
          .pumpWidget(host(mainPanel(sampleRate: input.$1, bitrateKbps: 1411)));
      final rate = find.byTooltip('Source sample rate: ${input.$2} kHz');
      expect(rate, findsOneWidget);
      expect(tester.getRect(rate), const Rect.fromLTWH(156, 43, 10, 6));
      expect(tester.getRect(find.byTooltip('Source bitrate: 1411 kbps')),
          const Rect.fromLTWH(111, 43, 15, 6));
      final semantics = tester.widget<Semantics>(find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Source sample rate'));
      expect(semantics.properties.value, '${input.$2} kHz');
    }
  });
  testWidgets('loaded skin composes digits and pressed transport independently',
      (tester) async {
    final base =
        atlas(400, 450, [(const Rect.fromLTWH(72, 26, 3, 13), Colors.purple)]);
    final numbers = atlas(99, 13, [
      for (var i = 0; i < 10; i++)
        (
          Rect.fromLTWH(i * 9.0, 0, 9, 13),
          Color(0xff000000 | ((i + 1) * 20 << 16))
        )
    ]);
    final buttons = atlas(136, 36, [
      (const Rect.fromLTWH(23, 0, 23, 18), Colors.blue),
      (const Rect.fromLTWH(23, 18, 23, 18), Colors.yellow)
    ]);
    final skin = SkinImageCache(
        mainBmp: base,
        cbuttons: buttons,
        titleBar: base,
        posBar: base,
        numbers: numbers,
        playPaus: base,
        shufRep: base,
        volume: base,
        balance: base,
        eqMain: base,
        pledit: base,
        monoster: base,
        text: base);
    final boundary = GlobalKey();
    await tester.pumpWidget(host(mainPanel(skin: skin), boundary: boundary));
    await tester.pump();
    expect(await pixel(tester, boundary, 49, 27), const Color(0xff280000));
    expect(await pixel(tester, boundary, 61, 27), const Color(0xff3c0000));
    expect(await pixel(tester, boundary, 79, 27), const Color(0xff500000));
    expect(await pixel(tester, boundary, 91, 27), const Color(0xff640000));
    expect(await pixel(tester, boundary, 73, 30), const Color(0xff9c27b0),
        reason: 'colon pixels belong to main.bmp');
    expect(await pixel(tester, boundary, 45, 94), const Color(0xff2196f3));
    final gesture = await tester.startGesture(const Offset(45, 94));
    await tester.pump(const Duration(milliseconds: 120));
    expect(await pixel(tester, boundary, 45, 94), const Color(0xffffeb3b));
    await gesture.up();
    await tester.pump();
    expect(await pixel(tester, boundary, 45, 94), const Color(0xff2196f3));
    await tester.pumpWidget(const SizedBox());
    base.dispose();
    numbers.dispose();
    buttons.dispose();
  });
  testWidgets('EQ sliders clamp to real gain endpoints', (tester) async {
    double? gain;
    int? changedBand;
    bool? enabled;
    await tester.pumpWidget(host(ClassicEqualizerPanel(
        bands: List.filled(10, 0),
        preamp: 0,
        enabled: false,
        shaded: false,
        onDrag: noop,
        onClose: noop,
        onToggleShade: noop,
        onReset: noop,
        onEnabledChanged: (v) => enabled = v,
        onPreampChanged: (_) {},
        onBandChanged: (i, v) {
          changedBand = i;
          gain = v;
        })));
    await tester.tap(find.byTooltip('Enable equalizer'));
    expect(enabled, true);
    await tester.tapAt(const Offset(84, 39));
    await tester.pump();
    expect(changedBand, 0);
    expect(gain, 12);
    await tester.tapAt(const Offset(84, 99));
    await tester.pump();
    expect(gain, -12);
    expect(tester.takeException(), isNull);
  });
  for (final fixture in ['sprite', 'built-in']) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('EQ ON, AUTO and preset targets: $fixture ${scale}x',
          (tester) async {
        tester.view.physicalSize = const Size(275, 116) * scale;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const on = Rect.fromLTWH(14, 18, 26, 12);
        const auto = Rect.fromLTWH(40, 18, 32, 12);
        const presets = Rect.fromLTWH(217, 18, 44, 12);
        const onColor = Color(0xfff000cc);
        const autoColor = Color(0xff00ccee);
        const presetColor = Color(0xffcc7700);
        final image = fixture == 'sprite'
            ? atlas(280, 320, [
                (const Rect.fromLTWH(10, 119, 26, 12), onColor),
                (const Rect.fromLTWH(36, 119, 32, 12), autoColor),
                (const Rect.fromLTWH(224, 164, 44, 12), presetColor),
              ])
            : null;
        final boundary = GlobalKey();
        final enabled = <bool>[];
        final applied = <String>[];
        String? saved;
        bool? overwrite;
        var resets = 0;
        Widget panel({bool callbacks = true}) => host(
            FittedBox(
                child: SizedBox(
                    width: 275,
                    height: 116,
                    child: ClassicEqualizerPanel(
                        skin: image == null ? null : playlistSkin(image),
                        bands: List.filled(10, 0),
                        preamp: 0,
                        enabled: false,
                        presets: const ['Night'],
                        activePreset: 'Custom',
                        shaded: false,
                        onDrag: noop,
                        onClose: noop,
                        onToggleShade: noop,
                        onReset: () => resets++,
                        onEnabledChanged: enabled.add,
                        onPreampChanged: (_) {},
                        onBandChanged: (_, __) {},
                        onApplyPreset: callbacks
                            ? (name) async => applied.add(name)
                            : null,
                        onSavePreset: callbacks
                            ? (name, replace) async {
                                saved = name;
                                overwrite = replace;
                              }
                            : null))),
            size: const Size(275, 116) * scale,
            boundary: boundary);
        await tester.pumpWidget(panel());
        await tester.pump();
        if (image != null) {
          for (final button in [
            (on, onColor),
            (auto, autoColor),
            (presets, presetColor)
          ]) {
            final sample = (button.$1.topLeft + const Offset(1, 1)) * scale;
            expect(
                await pixel(
                    tester, boundary, sample.dx.floor(), sample.dy.floor()),
                button.$2);
          }
        }
        List<Offset> points(Rect rect) => [
              rect.center,
              Offset(rect.left + .5, rect.center.dy),
              Offset(rect.right - .5, rect.center.dy),
              Offset(rect.center.dx, rect.top + .5),
              Offset(rect.center.dx, rect.bottom - .5),
            ];
        for (final point in points(on)) {
          await tester.tapAt(point * scale);
          await tester.pumpAndSettle();
          expect(find.text('  Flat'), findsNothing);
        }
        expect(enabled, List.filled(5, true));
        expect(applied, isEmpty);
        expect(resets, 0);
        for (final point in points(auto)) {
          await tester.tapAt(point * scale);
          await tester.pumpAndSettle();
          expect(find.text('  Flat'), findsNothing);
        }
        const unavailable =
            'Automatic per-track EQ presets are not available yet';
        final mouse =
            await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
        await mouse.addPointer(location: auto.center * scale);
        await mouse.moveTo(auto.center * scale);
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.text(unavailable), findsOneWidget);
        await mouse.removePointer();
        await tester.pumpAndSettle();
        expect(enabled, List.filled(5, true));
        expect(applied, isEmpty);
        expect(resets, 0);

        for (final point in points(presets)) {
          await tester.tapAt(point * scale);
          await tester.pumpAndSettle();
          expect(find.text('  Flat'), findsOneWidget);
          expect(find.text('  Night'), findsOneWidget);
          await tester.tap(find.text('  Night'));
          await tester.pumpAndSettle();
        }
        expect(applied, List.filled(5, 'Night'));
        await tester.tapAt(presets.center * scale);
        await tester.pumpAndSettle();
        await tester.tap(find.text('  Flat'));
        await tester.pumpAndSettle();
        expect(applied.last, 'Flat');
        expect(resets, 0);

        await tester.tapAt(presets.center * scale);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save current…'));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const Key('eq-preset-name')), 'Night');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Replace'));
        await tester.pumpAndSettle();
        expect(saved, 'Night');
        expect(overwrite, isTrue);

        await tester.pumpWidget(panel(callbacks: false));
        await tester.tapAt(presets.center * scale);
        await tester.pumpAndSettle();
        expect(find.text('Save current…'), findsNothing);
        await tester.tap(find.text('  Flat'));
        await tester.pumpAndSettle();
        expect(resets, 1);
        expect(enabled, List.filled(5, true));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        image?.dispose();
      });
    }
  }
  testWidgets('playlist scroll, double click play, add menu and removal',
      (tester) async {
    int? played;
    int? removed;
    var folders = 0;
    await tester.pumpWidget(host(
        ClassicPlaylistPanel(
            entries: [
              for (var i = 0; i < 30; i++)
                PlaylistEntryView(
                    title: 'Track $i', duration: const Duration(seconds: 60))
            ],
            currentIndex: 1,
            shaded: false,
            onDrag: noop,
            onClose: noop,
            onToggleShade: noop,
            onAddFiles: noop,
            onAddFolder: () => folders++,
            onClear: noop,
            onPlayIndex: (v) => played = v,
            onRemoveIndex: (v) => removed = v,
            onReorder: (_, __) {}),
        size: const Size(275, 232)));
    await tester.tap(find.text('1. Track 0'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('1. Track 0'));
    await tester.pump();
    expect(played, 0);
    await tester.tap(find.text('2. Track 1'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Remove from playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove selected'));
    await tester.pumpAndSettle();
    expect(removed, 1);
    await tester.tap(find.byTooltip('Add to playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add folder'));
    await tester.pumpAndSettle();
    expect(folders, 1);
    await tester.drag(find.byType(ReorderableListView), const Offset(0, -160));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });
  testWidgets('playlist list expands with the available vertical space',
      (tester) async {
    final panel = ClassicPlaylistPanel(
        entries: [
          for (var i = 0; i < 30; i++) PlaylistEntryView(title: 'Track $i')
        ],
        currentIndex: -1,
        shaded: false,
        onDrag: noop,
        onClose: noop,
        onToggleShade: noop,
        onAddFiles: noop,
        onAddFolder: noop,
        onClear: noop,
        onPlayIndex: (_) {},
        onRemoveIndex: (_) {},
        onReorder: (_, __) {});

    await tester.pumpWidget(host(panel, size: const Size(275, 116)));
    expect(tester.getSize(find.byType(ReorderableListView)).height, 58);

    await tester.pumpWidget(host(panel, size: const Size(275, 348)));
    expect(tester.getSize(find.byType(ReorderableListView)).height, 290);
    expect(tester.takeException(), isNull);
  });
  testWidgets('playlist track count follows the number of entries',
      (tester) async {
    const entries = [
      PlaylistEntryView(title: 'A'),
      PlaylistEntryView(title: 'B')
    ];
    for (final (count, label) in [
      (0, '0 tracks'),
      (1, '1 track'),
      (2, '2 tracks')
    ]) {
      await tester
          .pumpWidget(host(playlistPanel(entries.take(count).toList())));
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('playlist keyboard ranges, toggles and batch deletion',
      (tester) async {
    final entries = [
      for (var i = 0; i < 8; i++) PlaylistEntryView(id: '$i', title: 'Track $i')
    ];
    List<int>? removed;
    int? played;
    await tester.pumpWidget(host(
        playlistPanel(entries,
            play: (i) => played = i,
            removeBatch: (indices) => removed = indices),
        size: const Size(275, 232)));
    await tester.tap(find.text('1. Track 0'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(find.text('5. Track 4'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(played, 3, reason: 'Ctrl+arrow moves focus while keeping selection');
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(removed, [1, 2, 3, 4]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(removed, List.generate(8, (i) => i));
    expect(tester.takeException(), isNull);
  });
  testWidgets('playlist navigation keeps focused rows visible', (tester) async {
    int? played;
    await tester.pumpWidget(host(playlistPanel([
      for (var i = 0; i < 50; i++)
        PlaylistEntryView(id: '$i', title: 'Track $i')
    ], play: (i) => played = i)));
    await tester.tap(find.text('1. Track 0'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(played, 49);
    expect(find.text('50. Track 49').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(find.text('1. Track 0').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(played, 4);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(played, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('playlist selection follows identities and drops removed entries',
      (tester) async {
    var entries = const [
      PlaylistEntryView(id: 'a', title: 'A'),
      PlaylistEntryView(id: 'b', title: 'B'),
      PlaylistEntryView(id: 'c', title: 'C')
    ];
    late StateSetter update;
    List<int>? removed;
    await tester.pumpWidget(host(StatefulBuilder(builder: (context, setState) {
      update = setState;
      return playlistPanel(entries,
          removeBatch: (indices) => removed = indices);
    }), size: const Size(275, 232)));
    await tester.tap(find.text('2. B'));
    await tester.pump(const Duration(milliseconds: 400));
    update(() => entries = [entries[1], entries[2], entries[0]]);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(removed, [0]);
    removed = null;
    await tester.tap(find.text('2. C'));
    await tester.pump(const Duration(milliseconds: 400));
    update(() => entries = [entries[0], entries[2]]);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(removed, isNull);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'duplicate source occurrence keys stay valid and removal is conservative',
      (tester) async {
    var entries = const [
      PlaylistEntryView(id: 'same', title: 'Same'),
      PlaylistEntryView(id: 'same', title: 'Same'),
      PlaylistEntryView(id: 'other', title: 'Other')
    ];
    late StateSetter update;
    List<int>? removed;
    await tester.pumpWidget(host(StatefulBuilder(builder: (context, setState) {
      update = setState;
      return playlistPanel(entries,
          removeBatch: (indices) => removed = indices);
    }), size: const Size(275, 232)));
    await tester.tap(find.text('2. Same'));
    await tester.pump(const Duration(milliseconds: 400));
    update(() => entries = [entries[1], entries[2]]);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(removed, isNull,
        reason: 'Do not remove a different duplicate occurrence');
    expect(tester.takeException(), isNull);
  });
  testWidgets('playlist menu reorder keeps focus and selected occurrence',
      (tester) async {
    var entries = const [
      PlaylistEntryView(id: 'a', title: 'Same'),
      PlaylistEntryView(id: 'b', title: 'Same'),
      PlaylistEntryView(id: 'c', title: 'C')
    ];
    List<int>? removed;
    int? played;
    await tester.pumpWidget(host(StatefulBuilder(builder: (context, setState) {
      return playlistPanel(entries,
          play: (i) => played = i,
          removeBatch: (indices) => removed = indices,
          reorder: (oldIndex, newIndex) => setState(() {
                final next = List<PlaylistEntryView>.of(entries);
                next.insert(newIndex > oldIndex ? newIndex - 1 : newIndex,
                    next.removeAt(oldIndex));
                entries = next;
              }));
    }), size: const Size(275, 232)));
    await tester.tap(find.text('2. Same'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Reorder focused track'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move up'));
    await tester.pumpAndSettle();
    expect(entries.first.id, 'b');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(played, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(removed, [0]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('legacy removal callback receives batch indices descending',
      (tester) async {
    final removed = <int>[];
    await tester.pumpWidget(host(
        playlistPanel([
          for (var i = 0; i < 3; i++) PlaylistEntryView(id: '$i', title: '$i')
        ], remove: removed.add),
        size: const Size(275, 232)));
    await tester.tap(find.text('1. 0'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(removed, [2, 1, 0]);
    expect(tester.takeException(), isNull);
  });
  for (final fixture in ['sprite', 'built-in', 'local Winamp WSZ']) {
    for (final size in [const Size(275, 232), const Size(425, 290)]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
            'List Ops sprite hit target: $fixture ${size.width} wide ${scale}x',
            (tester) async {
          tester.view.physicalSize = const Size(1100, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          // Independent Winamp/Webamp geometry: bottom-right corner is 150x38;
          // List Ops is 22x18, right 22, bottom 12. The corresponding PLEDIT
          // source is (126 + 106, 72 + 8), not the old displaced hit target.
          // https://github.com/captbaritone/webamp/blob/master/packages/webamp/css/playlist-window.css
          const source = Rect.fromLTWH(232, 80, 22, 18);
          final visibleButton =
              Rect.fromLTWH(size.width - 44, size.height - 30, 22, 18);
          const marker = Color(0xfff000cc);
          const extension = Color(0xff00ccaa);
          const extensionEdge = Color(0xff7755dd);
          final image = fixture == 'sprite'
              ? atlas(280, 186, [
                  (const Rect.fromLTWH(126, 92, 106, 18), Colors.red),
                  (const Rect.fromLTWH(179, 20, 25, 18), extension),
                  (const Rect.fromLTWH(179, 20, 10, 18), extensionEdge),
                  (source, marker),
                ])
              : fixture == 'local Winamp WSZ'
                  ? await localPledit(tester, 'sample/base-2.91.wsz')
                  : null;
          final rgba = image == null
              ? null
              : await tester.runAsync(
                  () => image.toByteData(format: ui.ImageByteFormat.rawRgba));
          var loads = 0, saves = 0, clears = 0, resizes = 0;
          final boundary = GlobalKey();
          await tester.pumpWidget(host(
              FittedBox(
                  child: SizedBox.fromSize(
                      size: size,
                      child: playlistPanel(const [],
                          skin: image == null ? null : playlistSkin(image),
                          load: () => loads++,
                          save: () => saves++,
                          clear: () => clears++,
                          resize: () => resizes++))),
              size: size * scale,
              boundary: boundary));
          await tester.pump();
          final points = [
            const Offset(11, 9), // Center of the drawn button.
            const Offset(.5, 9),
            const Offset(21.5, 9),
            const Offset(11, .5),
            const Offset(11, 17.5),
          ];
          // Verify the actual painted pixels before clicking. The test does not
          // find a tooltip and then use that same implementation's hit bounds.
          if (image != null) {
            for (final point in points) {
              final index =
                  ((source.top.toInt() + point.dy.floor()) * image.width +
                          source.left.toInt() +
                          point.dx.floor()) *
                      4;
              final expected = Color.fromARGB(
                  rgba!.getUint8(index + 3),
                  rgba.getUint8(index),
                  rgba.getUint8(index + 1),
                  rgba.getUint8(index + 2));
              final painted = (visibleButton.topLeft + point) * scale;
              expect(
                  await pixel(
                      tester, boundary, painted.dx.floor(), painted.dy.floor()),
                  expected,
                  reason:
                      'Click point must be inside the visible PLEDIT List Ops sprite.');
              if (fixture == 'sprite') expect(expected, marker);
            }
            if (fixture == 'sprite') {
              // Unsupported mini transport/time art is covered with the skin's
              // own 25px extension strip; tile seams and the clipped final tile
              // distinguish tiling from stretching or retaining dead controls.
              for (final x in [0, 9, 10, 24, 25, 49, 50, 99, 100, 105]) {
                for (final y in [0, 17]) {
                  final sample =
                      Offset(size.width - 150 + x, size.height - 18 + y) *
                          scale;
                  expect(
                      await pixel(tester, boundary, sample.dx.floor(),
                          sample.dy.floor()),
                      x % 25 < 10 ? extensionEdge : extension,
                      reason:
                          'Dead mini controls must use the original skin extension tile.');
                }
              }
            }
          } else {
            expect(tester.getCenter(find.text('LIST')),
                visibleButton.center * scale);
            final fill = (visibleButton.topLeft + const Offset(4, 4)) * scale;
            expect(
                await pixel(tester, boundary, fill.dx.floor(), fill.dy.floor()),
                const Color(0xff192128));
          }
          const actions = [
            'Load playlist…',
            'Save playlist…',
            'Clear playlist'
          ];
          for (var i = 0; i < points.length; i++) {
            await tester.tapAt((visibleButton.topLeft + points[i]) * scale);
            await tester.pumpAndSettle();
            for (final action in actions) {
              expect(find.text(action), findsOneWidget,
                  reason:
                      'Visible List Ops center and each edge must open its menu.');
            }
            await tester.tap(find.text(actions[i % actions.length]));
            await tester.pumpAndSettle();
          }
          expect((loads, saves, clears), (2, 2, 1));
          expect(resizes, 0);
          // The old target's center was six pixels left of the real button.
          await tester.tapAt(
              Offset(visibleButton.left - 6, visibleButton.center.dy) * scale);
          await tester.pumpAndSettle();
          expect(find.text('Load playlist…'), findsNothing);
          expect((loads, saves, clears), (2, 2, 1));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          image?.dispose();
        },
            skip: fixture == 'local Winamp WSZ' &&
                !File('sample/base-2.91.wsz').existsSync());
      }
    }
  }
  for (final shaded in [false, true]) {
    for (final width in [275.0, 425.0]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
            'playlist title sprites align with targets: shaded=$shaded $width wide ${scale}x',
            (tester) async {
          tester.view.physicalSize = const Size(1100, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          const shadeNormal = Color(0xfff000cc);
          const closeNormal = Color(0xff00ccee);
          const shadePressed = Color(0xffcc7700);
          const closePressed = Color(0xff55dd00);
          final image = atlas(280, 186, [
            (const Rect.fromLTWH(157, 5, 9, 9), shadeNormal),
            (const Rect.fromLTWH(167, 5, 9, 9), closeNormal),
            (const Rect.fromLTWH(128, 45, 9, 9), shadeNormal),
            (const Rect.fromLTWH(138, 45, 9, 9), closeNormal),
            (const Rect.fromLTWH(62, 42, 9, 9), shadePressed),
            (const Rect.fromLTWH(150, 42, 9, 9), shadePressed),
            (const Rect.fromLTWH(52, 42, 9, 9), closePressed),
          ]);
          final boundary = GlobalKey();
          var shades = 0, closes = 0;
          final size = Size(width, shaded ? 14 : 232);
          await tester.pumpWidget(host(
              FittedBox(
                  child: SizedBox.fromSize(
                      size: size,
                      child: playlistPanel(const [],
                          skin: playlistSkin(image),
                          shaded: shaded,
                          toggleShade: () => shades++,
                          close: () => closes++))),
              size: size * scale,
              boundary: boundary));
          await tester.pump();
          for (final button in [
            (width - 21, shadeNormal, shadePressed, true),
            (width - 11, closeNormal, closePressed, false)
          ]) {
            final origin = Offset(button.$1, shaded ? 3 : 5);
            const points = [
              Offset(4.5, 4.5),
              Offset(.5, 4.5),
              Offset(8.5, 4.5),
              Offset(4.5, .5),
              Offset(4.5, 8.5)
            ];
            for (final point in points) {
              final painted = (origin + point) * scale;
              expect(
                  await pixel(
                      tester, boundary, painted.dx.floor(), painted.dy.floor()),
                  button.$2);
              final before = (shades, closes);
              final gesture = await tester.startGesture(painted,
                  kind: ui.PointerDeviceKind.mouse);
              await tester.pump(const Duration(milliseconds: 150));
              final pressed = (origin + const Offset(4, 8)) * scale;
              expect(
                  await pixel(
                      tester, boundary, pressed.dx.floor(), pressed.dy.floor()),
                  button.$3,
                  reason: 'Pressed art must cover the visible button bottom.');
              expect((shades, closes), before);
              await gesture.up();
              await tester.pump();
              expect(
                  (shades, closes),
                  button.$4
                      ? (before.$1 + 1, before.$2)
                      : (before.$1, before.$2 + 1));
            }
          }
          expect((shades, closes), (5, 5));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          image.dispose();
        });
      }
    }
  }
  testWidgets('playlist width, resize grip and file menu work together',
      (tester) async {
    var resized = 0;
    var loaded = 0;
    var saved = 0;
    await tester.pumpWidget(host(
        playlistPanel(const [],
            resize: () => resized++, load: () => loaded++, save: () => saved++),
        size: const Size(425, 290)));
    expect(tester.getSize(find.byType(ClassicPlaylistPanel)),
        const Size(425, 290));
    await tester.drag(find.byTooltip('Resize playlist'), const Offset(20, 20));
    expect(resized, 1);
    await tester.tap(find.byTooltip('Playlist file options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load playlist…'));
    await tester.pumpAndSettle();
    expect(loaded, 1);
    await tester.tap(find.byTooltip('Playlist file options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save playlist…'));
    await tester.pumpAndSettle();
    expect(saved, 1);
    await tester.pumpWidget(
        host(playlistPanel(const [], shaded: true), size: const Size(425, 14)));
    expect(
        tester.getSize(find.byType(ClassicPlaylistPanel)), const Size(425, 14));
    expect(tester.takeException(), isNull);
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('playlist resize pointer survives moving grip at ${scale}x',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const origin = Offset(37, 29);
      const initialSize = Size(275, 232);
      var panelSize = initialSize;
      var resizeBase = initialSize;
      Offset? resizeOrigin;
      late StateSetter resizeLayout;
      final events = <(String, Offset?)>[];
      final sizes = <Size>[];
      var legacyResizeCalls = 0;
      await tester.pumpWidget(MaterialApp(
          builder: (_, child) =>
              CrossAmpFeatureScope(mobile: false, child: child!),
          home: Scaffold(
              body: Padding(
                  padding: const EdgeInsets.only(left: 37, top: 29),
                  child: Align(
                      alignment: Alignment.topLeft,
                      child: StatefulBuilder(builder: (context, setState) {
                        resizeLayout = setState;
                        return Transform.scale(
                            scale: scale,
                            alignment: Alignment.topLeft,
                            child: SizedBox.fromSize(
                                size: panelSize,
                                child: playlistPanel(const [],
                                    resize: () => legacyResizeCalls++,
                                    resizeStart: (position) {
                                      events.add(('start', position));
                                      resizeOrigin = position;
                                      resizeBase = panelSize;
                                    },
                                    resizeUpdate: (position) {
                                      events.add(('update', position));
                                      final delta =
                                          (position - resizeOrigin!) / scale;
                                      resizeLayout(() => panelSize = Size(
                                          resizeBase.width + delta.dx,
                                          resizeBase.height + delta.dy));
                                      sizes.add(panelSize);
                                    },
                                    resizeEnd: () =>
                                        events.add(('end', null)))));
                      }))))));
      final grip = find.byTooltip('Resize playlist');
      final down = origin +
          Offset(initialSize.width - 9.5, initialSize.height - 9.5) * scale;
      expect(tester.getCenter(grip), down);
      final gesture = await tester.startGesture(down,
          pointer: 7, kind: ui.PointerDeviceKind.mouse);
      expect(events, [('start', down)],
          reason: 'Start at down before drag slop');
      final firstMove = down + const Offset(3, 4) * scale;
      await gesture.moveTo(firstMove);
      await tester.pump();
      expect(events.last, ('update', firstMove));
      expect(panelSize, const Size(278, 236),
          reason: 'Keep the entire movement below drag slop');
      expect(tester.getCenter(grip), firstMove);
      final secondMove = down + const Offset(48, 31) * scale;
      await gesture.moveTo(secondMove);
      await tester.pump();
      expect(tester.getCenter(grip), secondMove);
      final lastMove = down + const Offset(96, 64) * scale;
      await gesture.moveTo(lastMove);
      await tester.pump();
      await gesture.up();
      expect(events, [
        ('start', down),
        ('update', firstMove),
        ('update', secondMove),
        ('update', lastMove),
        ('end', null)
      ]);
      expect(sizes,
          [const Size(278, 236), const Size(323, 263), const Size(371, 296)]);
      expect(tester.getSize(find.byType(ClassicPlaylistPanel)),
          const Size(371, 296));
      expect(legacyResizeCalls, 0);

      final cancelDown = tester.getCenter(grip);
      final cancelMove = cancelDown + const Offset(5, 7) * scale;
      final canceledGesture = await tester.startGesture(cancelDown,
          pointer: 8, kind: ui.PointerDeviceKind.mouse);
      await canceledGesture.moveTo(cancelMove);
      await tester.pump();
      await canceledGesture.cancel();
      expect(events.sublist(5),
          [('start', cancelDown), ('update', cancelMove), ('end', null)]);
      expect(panelSize, const Size(376, 303));
      expect(legacyResizeCalls, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  }
  testWidgets('pointer resize grip is hidden while shaded', (tester) async {
    await tester.pumpWidget(host(playlistPanel(const [],
        resizeStart: (_) {}, resizeUpdate: (_) {}, resizeEnd: noop)));
    expect(find.byTooltip('Resize playlist'), findsOneWidget);
    await tester.pumpWidget(host(
        playlistPanel(const [],
            shaded: true,
            resizeStart: (_) {},
            resizeUpdate: (_) {},
            resizeEnd: noop),
        size: const Size(275, 14)));
    expect(find.byTooltip('Resize playlist'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('all three shade views fit fourteen logical pixels',
      (tester) async {
    final panels = <Widget>[
      mainPanel(shaded: true),
      ClassicEqualizerPanel(
          bands: List.filled(10, 0),
          preamp: 0,
          enabled: false,
          shaded: true,
          onDrag: noop,
          onClose: noop,
          onToggleShade: noop,
          onReset: noop,
          onEnabledChanged: (_) {},
          onPreampChanged: (_) {},
          onBandChanged: (_, __) {}),
      ClassicPlaylistPanel(
          entries: const [],
          currentIndex: -1,
          shaded: true,
          onDrag: noop,
          onClose: noop,
          onToggleShade: noop,
          onAddFiles: noop,
          onAddFolder: noop,
          onClear: noop,
          onPlayIndex: (_) {},
          onRemoveIndex: (_) {},
          onReorder: (_, __) {}),
    ];
    for (final panel in panels) {
      await tester.pumpWidget(host(panel, size: const Size(275, 14)));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
