// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../crossamp_theme.dart';

/// Rendering state is separate from the queue and only repaints this tiny canvas.
class SpectrumLevels extends ChangeNotifier {
  final heights = List<double>.filled(20, 0);
  final peaks = List<double>.filled(20, 0);
  final _target = List<double>.filled(20, 0);
  final _hold = List<double>.filled(20, 0);

  void accept(List<double> bands) {
    for (var i = 0; i < 20; i++) {
      final value = i < bands.length ? bands[i] : 0.0;
      _target[i] = value.isFinite ? value.clamp(0.0, 1.0) : 0;
    }
  }

  void advance(double seconds) {
    final dt = seconds.clamp(0.0, 0.1);
    var changed = false;
    for (var i = 0; i < 20; i++) {
      final oldHeight = heights[i], oldPeak = peaks[i];
      heights[i] = _target[i] >= heights[i]
          ? _target[i]
          : math.max(_target[i], heights[i] - dt * 2.5);
      if (heights[i] >= peaks[i] && heights[i] > 0) {
        peaks[i] = heights[i];
        _hold[i] = 0.18;
      } else {
        _hold[i] = math.max(0, _hold[i] - dt);
        if (_hold[i] == 0) peaks[i] = math.max(heights[i], peaks[i] - dt * 0.7);
      }
      changed |= heights[i] != oldHeight || peaks[i] != oldPeak;
    }
    if (changed) notifyListeners();
  }

  void clear() {
    heights.fillRange(0, 20, 0);
    peaks.fillRange(0, 20, 0);
    _target.fillRange(0, 20, 0);
    _hold.fillRange(0, 20, 0);
    notifyListeners();
  }
}

class SpectrumAnalyzer extends StatefulWidget {
  const SpectrumAnalyzer(
      {super.key,
      required this.active,
      required this.readBands,
      this.colors = const []});
  final bool active;
  final Future<List<double>> Function() readBands;
  final List<Color> colors;

  @override
  State<SpectrumAnalyzer> createState() => _SpectrumAnalyzerState();
}

class _SpectrumAnalyzerState extends State<SpectrumAnalyzer>
    with SingleTickerProviderStateMixin {
  final _levels = SpectrumLevels();
  late final Ticker _ticker;
  Duration _last = Duration.zero, _lastPoll = const Duration(seconds: -1);
  bool _polling = false, _enabled = true;
  int _generation = 0;
  bool get _active => widget.active && _enabled;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _sync();
  }

  @override
  void didUpdateWidget(covariant SpectrumAnalyzer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) _sync();
  }

  void _sync() {
    _generation++;
    _ticker.stop();
    _last = Duration.zero;
    _lastPoll = const Duration(seconds: -1);
    if (_active) {
      _ticker.start();
    } else {
      _levels.clear();
    }
  }

  void _tick(Duration elapsed) {
    _levels.advance((elapsed - _last).inMicroseconds / 1000000);
    _last = elapsed;
    if (!_polling && elapsed - _lastPoll >= const Duration(milliseconds: 33)) {
      _lastPoll = elapsed;
      _read();
    }
  }

  Future<void> _read() async {
    _polling = true;
    final generation = _generation;
    try {
      final bands = await widget.readBands();
      if (mounted && generation == _generation && _active) {
        _levels.accept(bands);
      }
    } catch (_) {
      if (mounted && generation == _generation) _levels.clear();
    } finally {
      _polling = false;
    }
  }

  @override
  void dispose() {
    _generation++;
    _ticker.dispose();
    _levels.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
      message: _enabled
          ? 'Spectrum analyzer (click to turn off)'
          : 'Spectrum analyzer (click to turn on)',
      child: Semantics(
          label: 'Spectrum analyzer',
          button: true,
          toggled: _enabled,
          child: GestureDetector(
              onTap: () {
                setState(() => _enabled = !_enabled);
                _sync();
              },
              child: RepaintBoundary(
                  child: CustomPaint(
                      size: const Size(75, 16),
                      painter: SpectrumPainter(_levels, widget.colors))))));
}

class SpectrumPainter extends CustomPainter {
  SpectrumPainter(this.levels, this.colors) : super(repaint: levels);
  final SpectrumLevels levels;
  final List<Color> colors;
  Color _color(int index, Color fallback) =>
      index < colors.length ? colors[index] : fallback;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 75, size.height / 16);
    final paint = Paint()..isAntiAlias = false;
    canvas.drawRect(const Rect.fromLTWH(0, 0, 75, 16),
        paint..color = _color(0, CrossAmpTheme.surfaceSoft));
    for (var i = 0; i < 20; i++) {
      final x = (i * 75 / 20).floorToDouble();
      final height = (levels.heights[i] * 16).round();
      for (var row = 0; row < height; row++) {
        // viscolor rows 2..17 run from the top to the bottom of a full bar.
        paint.color = _color(17 - row, CrossAmpTheme.accent);
        canvas.drawRect(Rect.fromLTWH(x, 15.0 - row, 3, 1), paint);
      }
      final peak = (levels.peaks[i] * 16).round();
      if (peak > 0) {
        paint.color = _color(23, CrossAmpTheme.text);
        canvas.drawRect(Rect.fromLTWH(x, 16.0 - peak, 3, 1), paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant SpectrumPainter oldDelegate) =>
      oldDelegate.colors != colors || oldDelegate.levels != levels;
}
