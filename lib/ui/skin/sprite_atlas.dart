// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Winamp 2.x sprite geometry, checked against Webamp's skinSprites.ts.
/// https://github.com/captbaritone/webamp/blob/master/packages/webamp/js/skinSprites.ts
abstract final class ClassicSprites {
  static const mainSize = Size(275, 116);
  static const title = Rect.fromLTWH(27, 0, 275, 14);
  static const shadeTitle = Rect.fromLTWH(27, 29, 275, 14);
  static const digitSize = Size(9, 13);
  static const digitPositions = [48.0, 60.0, 78.0, 90.0];
  static Rect digit(int digit) =>
      Rect.fromLTWH(digit.clamp(0, 9) * 9.0, 0, 9, 13);
  static Rect transport(int index, {bool pressed = false}) =>
      Rect.fromLTWH(index * 23.0, pressed ? 18 : 0, index == 4 ? 22 : 23, 18);
  static Rect volumeFrame(double value) =>
      Rect.fromLTWH(0, (value.clamp(0, 1) * 27).round() * 15.0, 68, 13);
  // 28 frames, 14 columns, each 15x65, with two rows in EQMAIN.
  static Rect eqFrame(double value) {
    final frame = ((value.clamp(-12, 12) + 12) / 24 * 27).round();
    return Rect.fromLTWH(
        13 + (frame % 14) * 15.0, 164 + (frame ~/ 14) * 65.0, 14, 63);
  }
}

/// Drawing never filters or stretches a glyph to fit an inferred sheet width.
void paintSprite(Canvas canvas, ui.Image image, Rect source, Rect target) {
  if (source.left < 0 ||
      source.top < 0 ||
      source.right > image.width ||
      source.bottom > image.height) {
    return;
  }
  canvas.drawImageRect(
      image,
      source,
      target,
      Paint()
        ..filterQuality = FilterQuality.none
        ..isAntiAlias = false);
}

class SpriteImage extends StatelessWidget {
  const SpriteImage({super.key, required this.image, required this.source});
  final ui.Image image;
  final Rect source;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _SpritePainter(image, source));
}

class _SpritePainter extends CustomPainter {
  const _SpritePainter(this.image, this.source);
  final ui.Image image;
  final Rect source;
  @override
  void paint(Canvas canvas, Size size) =>
      paintSprite(canvas, image, source, Offset.zero & size);
  @override
  bool shouldRepaint(_SpritePainter oldDelegate) =>
      image != oldDelegate.image || source != oldDelegate.source;
}
