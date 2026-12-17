import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:cross_amp/ui/skin/spectrum_analyzer.dart';

/// Release-only test helper. It observes the real widget tree and real audio;
/// no instrumentation is shipped in the normal application entry point.
Future<void> verifyVisualizer(
    PlayerSession session, String output, Map<String, dynamic> report) async {
  Element? analyzerElement() {
    Element? found;
    void walk(Element element) {
      if (element.widget is SpectrumAnalyzer) {
        found = element;
        return;
      }
      element.visitChildren(walk);
    }

    WidgetsBinding.instance.rootElement!.visitChildren(walk);
    return found;
  }

  T? descendant<T extends Widget>() {
    T? found;
    void walk(Element element) {
      if (element.widget is T) found = element.widget as T;
      element.visitChildren(walk);
    }

    analyzerElement()?.visitChildren(walk);
    return found;
  }

  SpectrumPainter painter() =>
      descendant<CustomPaint>()!.painter! as SpectrumPainter;
  bool lit() => painter().levels.heights.any((v) => v > 0.1);
  Future<void> until(bool Function() condition, String label) async {
    final watch = Stopwatch()..start();
    while (!condition()) {
      if (watch.elapsedMilliseconds > 3000) {
        throw StateError('Timed out: $label');
      }
      await Future<void>.delayed(const Duration(milliseconds: 4));
    }
  }

  Future<void> screenshot(String label) async {
    Element? boundary;
    void walk(Element element) {
      if (element.widget is RepaintBoundary) boundary = element;
      element.visitChildren(walk);
    }

    analyzerElement()!.visitChildren(walk);
    await WidgetsBinding.instance.endOfFrame;
    final image = await (boundary!.renderObject! as RenderRepaintBoundary)
        .toImage(pixelRatio: 4);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$output.$label.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  }

  void toggle() => descendant<GestureDetector>()!.onTap!();
  final model = session.owner!;
  await model.clear();
  // This latency probe expects the authored 500 ms silence before its first
  // tone. Crossfade deliberately trims that marker; test the fixed baseline.
  await model.setTransition(mode: TransitionMode.original);
  await model.setVolume(0); // Analysis is deliberately before output gain.
  await session.loadSkin(null);
  const rate = 48000, count = rate * 60;
  final data = ByteData(44 + count * 2);
  void text(int at, String value) {
    for (var i = 0; i < value.length; i++) {
      data.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + count * 2, Endian.little);
  text(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, count * 2, Endian.little);
  for (var i = 0; i < count; i++) {
    final t = i / rate;
    // Alternate silence/tone for the first four seconds, then continuous audio.
    final active = t >= 4 || (t * 2).floor().isOdd;
    final v = active
        ? (math.sin(2 * math.pi * 187.5 * t) +
                math.sin(2 * math.pi * 6000 * t)) *
            0.22
        : 0.0;
    data.setInt16(44 + i * 2, (v * 32767).round(), Endian.little);
  }
  final wav = File('$output.wav');
  await wav.writeAsBytes(data.buffer.asUint8List());
  await model.addFiles([wav.path]);
  await until(() => analyzerElement() != null, 'analyzer mount');
  await until(lit, 'real PCM reaches visible bars');
  final firstFrame = await native.playerSnapshot();
  final delay = firstFrame.positionMs.toInt() - 500;
  report['firstFrameVsAudioTimelineMs'] = delay;
  if (delay.abs() >= 100) {
    throw StateError('Spectrum/timeline offset exceeds 100 ms: $delay');
  }
  report['bands'] = painter().levels.heights.length;
  final canvasSize = (analyzerElement()!.findRenderObject()! as RenderBox).size;
  if (canvasSize != const Size(75, 16)) {
    throw StateError('Wrong analyzer size: $canvasSize');
  }
  report['canvas'] = {'width': canvasSize.width, 'height': canvasSize.height};
  await screenshot('default');
  await model.pause();
  await until(() => !lit() && painter().levels.peaks.every((v) => v == 0),
      'pause clear');
  await model.play();
  await until(lit, 'resume');
  toggle();
  await until(() => !lit(), 'toggle off');
  toggle();
  await until(lit, 'toggle on');
  // Analyze CPU in alternating off/on intervals, sampled externally by host.
  await Future<void>.delayed(const Duration(seconds: 4));
  for (final phase in ['off1', 'on1', 'off2', 'on2']) {
    await File('$output.phase').writeAsString('warmup', flush: true);
    toggle();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await File('$output.phase').writeAsString(phase, flush: true);
    await Future<void>.delayed(const Duration(seconds: 5));
  }
  await File('$output.phase').writeAsString('done', flush: true);
  const skinDir = String.fromEnvironment('CROSSAMP_SKIN_DIR');
  final skins = skinDir.isEmpty
      ? <File>[]
      : Directory(skinDir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.wsz'))
          .toList();
  report['skins'] = <String>[];
  for (var i = 0; i < skins.length; i++) {
    await session.loadSkin(skins[i].path);
    await until(
        () => painter().colors == session.skin!.visualizerColors && lit(),
        'skin spectrum and updated palette');
    if (painter().colors != session.skin!.visualizerColors) {
      throw StateError('Wrong palette');
    }
    await screenshot('skin-$i');
    (report['skins'] as List<String>).add(skins[i].uri.pathSegments.last);
  }
  await model.stop();
  await until(() => !lit() && painter().levels.peaks.every((v) => v == 0),
      'stop clear');
  report['visualizerPassed'] = true;
  await session.loadSkin(null);
}
