import 'dart:ui' as ui;
import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/skin/skin_panels.dart';
import 'package:cross_amp/ui/skin/sprite_atlas.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void noop() {}
ClassicMainPanel mainPanel(
        {SkinImageCache? skin,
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
      title: 'Track',
      transitionStatus: transitionStatus,
      position: const Duration(minutes: 12, seconds: 34),
      duration: duration,
      live: live,
      playback: 'playing',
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
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                    key: boundary,
                    child: SizedBox.fromSize(size: size, child: panel)))));

ClassicPlaylistPanel playlistPanel(List<PlaylistEntryView> entries,
        {ValueChanged<int>? play,
        ValueChanged<int>? remove,
        ValueChanged<List<int>>? removeBatch,
        void Function(int, int)? reorder,
        VoidCallback? resize,
        VoidCallback? load,
        VoidCallback? save,
        bool shaded = false}) =>
    ClassicPlaylistPanel(
        entries: entries,
        currentIndex: -1,
        shaded: shaded,
        onDrag: noop,
        onClose: noop,
        onToggleShade: noop,
        onAddFiles: noop,
        onAddFolder: noop,
        onClear: noop,
        onPlayIndex: play ?? (_) {},
        onRemoveIndex: remove ?? (_) {},
        onRemoveIndices: removeBatch,
        onReorder: reorder ?? (_, __) {},
        onResize: resize,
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
  testWidgets('EQ preset menu applies and saves named presets', (tester) async {
    tester.view.physicalSize = const Size(275, 116);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? applied;
    String? saved;
    bool? overwrite;
    await tester.pumpWidget(host(ClassicEqualizerPanel(
        bands: List.filled(10, 0),
        preamp: 0,
        enabled: false,
        presets: const ['Night'],
        activePreset: 'Custom',
        shaded: false,
        onDrag: noop,
        onClose: noop,
        onToggleShade: noop,
        onReset: noop,
        onEnabledChanged: (_) {},
        onPreampChanged: (_) {},
        onBandChanged: (_, __) {},
        onApplyPreset: (name) async => applied = name,
        onSavePreset: (name, replace) async {
          saved = name;
          overwrite = replace;
        },
        onDeletePreset: (_) async {})));

    await tester.tap(find.byTooltip('EQ presets: Custom'));
    await tester.pumpAndSettle();
    expect(find.text('  Flat'), findsOneWidget);
    expect(find.text('  Night'), findsOneWidget);
    await tester.tap(find.text('  Flat'));
    await tester.pumpAndSettle();
    expect(applied, 'Flat');

    await tester.tap(find.byTooltip('EQ presets: Custom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save current…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('eq-preset-name')), 'Night');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    expect(saved, 'Night');
    expect(overwrite, isTrue);
    expect(tester.takeException(), isNull);
  });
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
