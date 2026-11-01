import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../services/skin_service.dart';
import '../crossamp_theme.dart';
import 'sprite_atlas.dart';

/// Border sizes scale with the skin. Footer height is in actual logical pixels,
/// and content remains at its normal readable size.
EdgeInsets classicAuxiliaryInsets(double scale, {double footerHeight = 0}) =>
    EdgeInsets.fromLTRB(
        12 * scale, 20 * scale, 20 * scale, 18 * scale + footerHeight);

/// A resizable classic module whose size is supplied by its parent/window.
/// Resize callbacks use global Flutter logical coordinates, like the playlist.
class ClassicAuxiliaryPanel extends StatefulWidget {
  const ClassicAuxiliaryPanel({
    super.key,
    required this.title,
    required this.child,
    required this.onClose,
    this.skin,
    this.scale = 1,
    this.onDrag,
    this.footer,
    this.footerHeight = 36,
    this.onResizeStart,
    this.onResizeUpdate,
    this.onResizeEnd,
    this.showClose = true,
    this.shrinkWrap = false,
  })  : assert(scale == 1 || scale == 2),
        assert(footerHeight >= 0);

  final String title;
  final Widget child;
  final SkinImageCache? skin;
  final double scale;
  final VoidCallback onClose;
  final VoidCallback? onDrag;
  final Widget? footer;
  final double footerHeight;
  final ValueChanged<Offset>? onResizeStart, onResizeUpdate;
  final VoidCallback? onResizeEnd;
  final bool showClose;

  /// Lets dialogs size to their constrained content instead of filling a route.
  final bool shrinkWrap;

  @override
  State<ClassicAuxiliaryPanel> createState() => _ClassicAuxiliaryPanelState();
}

class _ClassicAuxiliaryPanelState extends State<ClassicAuxiliaryPanel> {
  int? _resizePointer;
  Offset? _lastResizePosition;

  void _start(PointerDownEvent event) {
    if (_resizePointer != null || (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    _resizePointer = event.pointer;
    _lastResizePosition = event.position;
    widget.onResizeStart?.call(event.position);
  }

  void _move(PointerMoveEvent event) {
    if (_resizePointer != event.pointer) return;
    _lastResizePosition = event.position;
    widget.onResizeUpdate?.call(event.position);
  }

  void _end(PointerUpEvent event) {
    if (_resizePointer != event.pointer) return;
    if (_lastResizePosition != event.position) {
      widget.onResizeUpdate?.call(event.position);
    }
    _finish();
  }

  void _finish() {
    if (_resizePointer == null) return;
    _resizePointer = null;
    _lastResizePosition = null;
    widget.onResizeEnd?.call();
  }

  @override
  void dispose() {
    _finish();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scale;
    final footerHeight = widget.footer == null ? 0.0 : widget.footerHeight;
    final insets = classicAuxiliaryInsets(s, footerHeight: footerHeight);
    final resize = widget.onResizeStart != null ||
        widget.onResizeUpdate != null ||
        widget.onResizeEnd != null;
    return ClipRect(
      child: Stack(children: [
        Positioned.fill(
            child: CustomPaint(
                painter: _AuxiliaryPainter(widget.skin, widget.title, s))),
        Positioned(
          left: 0,
          top: 0,
          right: 16 * s,
          height: 20 * s,
          child: Semantics(
            label: 'Move ${widget.title}',
            child: GestureDetector(
                key: const ValueKey('auxiliary-title-drag'),
                behavior: HitTestBehavior.opaque,
                onPanStart:
                    widget.onDrag == null ? null : (_) => widget.onDrag!()),
          ),
        ),
        if (widget.shrinkWrap)
          Padding(
            padding: insets,
            child: ClipRect(
                key: const ValueKey('auxiliary-viewport'), child: widget.child),
          )
        else
          Positioned(
            left: insets.left,
            top: insets.top,
            right: insets.right,
            bottom: insets.bottom,
            child: ClipRect(
                key: const ValueKey('auxiliary-viewport'), child: widget.child),
          ),
        Positioned(
          left: 24 * s,
          right: 24 * s,
          top: 3 * s,
          height: 13 * s,
          child: IgnorePointer(
              child: Center(
                  child: Container(
                      padding: EdgeInsets.symmetric(horizontal: 4 * s),
                      color: widget.skin == null
                          ? CrossAmpTheme.surface
                          : widget.skin!.playlistBackground,
                      child: Semantics(
                          header: true,
                          child: Text(
                            widget.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color:
                                    CrossAmpPalette.forSkin(widget.skin).accent,
                                fontFamily: 'monospace',
                                fontSize: 8 * s,
                                height: 1,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.4 * s),
                            // The desktop sprite caption follows the skin scale. The page
                            // content and all mobile headers retain the user's text scale.
                            textScaler: TextScaler.noScaling,
                          ))))),
        ),
        if (widget.footer != null)
          Positioned(
            left: 12 * s,
            right: 20 * s,
            bottom: 18 * s,
            height: footerHeight,
            child: ClipRect(child: widget.footer!),
          ),
        if (widget.showClose)
          Positioned(
            right: 4 * s,
            top: 4 * s,
            width: 9 * s,
            height: 9 * s,
            child: Semantics(
              label: 'Close ${widget.title}',
              button: true,
              child: Tooltip(
                message: 'Close ${widget.title}',
                child: GestureDetector(
                  key: const ValueKey('auxiliary-close'),
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onClose,
                  child: CustomPaint(
                      painter: _ClosePainter(
                          s, CrossAmpPalette.forSkin(widget.skin))),
                ),
              ),
            ),
          ),
        Positioned(
          right: 0,
          bottom: 0,
          width: 20 * s,
          height: 18 * s,
          child: Semantics(
            label: 'Resize ${widget.title}',
            child: MouseRegion(
              cursor: resize
                  ? SystemMouseCursors.resizeDownRight
                  : SystemMouseCursors.basic,
              child: Listener(
                key: const ValueKey('auxiliary-resize'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: resize ? _start : null,
                onPointerMove: resize ? _move : null,
                onPointerUp: resize ? _end : null,
                onPointerCancel: resize
                    ? (event) {
                        if (_resizePointer == event.pointer) _finish();
                      }
                    : null,
                child: CustomPaint(
                    painter:
                        _GripPainter(s, CrossAmpPalette.forSkin(widget.skin))),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _AuxiliaryPainter extends CustomPainter {
  const _AuxiliaryPainter(this.skin, this.title, this.scale);
  final SkinImageCache? skin;
  final String title;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final s = scale;
    final w = size.width;
    final h = size.height;
    final palette = CrossAmpPalette.forSkin(skin);
    canvas.drawRect(Offset.zero & size, Paint()..color = palette.background);
    final atlas = skin?.pledit;
    if (atlas != null) {
      void part(Rect source, Rect target) =>
          paintSprite(canvas, atlas, source, target);
      void tile(Rect source, Rect target) {
        if (target.isEmpty) return;
        canvas.save();
        canvas.clipRect(target);
        for (var y = target.top; y < target.bottom; y += source.height * s) {
          for (var x = target.left; x < target.right; x += source.width * s) {
            part(source,
                Rect.fromLTWH(x, y, source.width * s, source.height * s));
          }
        }
        canvas.restore();
      }

      tile(const Rect.fromLTWH(127, 0, 25, 20),
          Rect.fromLTWH(25 * s, 0, math.max(0, w - 50 * s), 20 * s));
      part(const Rect.fromLTWH(0, 0, 25, 20),
          Rect.fromLTWH(0, 0, 25 * s, 20 * s));
      part(const Rect.fromLTWH(153, 0, 25, 20),
          Rect.fromLTWH(w - 25 * s, 0, 25 * s, 20 * s));
      tile(const Rect.fromLTWH(0, 42, 12, 29),
          Rect.fromLTWH(0, 20 * s, 12 * s, math.max(0, h - 38 * s)));
      tile(const Rect.fromLTWH(31, 42, 20, 29),
          Rect.fromLTWH(w - 20 * s, 20 * s, 20 * s, math.max(0, h - 38 * s)));
      // Only the outer edges and empty filler from PLEDIT's lower row.
      // The ADD/REM/SEL/MISC/LIST OPS sprite regions are never sampled.
      tile(const Rect.fromLTWH(179, 20, 25, 18),
          Rect.fromLTWH(12 * s, h - 18 * s, math.max(0, w - 32 * s), 18 * s));
      part(const Rect.fromLTWH(0, 92, 12, 18),
          Rect.fromLTWH(0, h - 18 * s, 12 * s, 18 * s));
      part(const Rect.fromLTWH(256, 92, 20, 18),
          Rect.fromLTWH(w - 20 * s, h - 18 * s, 20 * s, 18 * s));
    } else {
      final frame = Offset.zero & size;
      final edge = Paint()
        ..color = palette.muted
        ..strokeWidth = s;
      canvas.drawRect(
          Rect.fromLTWH(0, 0, w, 20 * s), Paint()..color = palette.surface);
      canvas.drawLine(frame.topLeft, frame.topRight, edge);
      canvas.drawLine(frame.topLeft, frame.bottomLeft, edge);
      edge.color = palette.line;
      canvas.drawLine(frame.bottomLeft, frame.bottomRight, edge);
      canvas.drawLine(frame.topRight, frame.bottomRight, edge);
    }
  }

  @override
  bool shouldRepaint(_AuxiliaryPainter oldDelegate) =>
      oldDelegate.skin != skin ||
      oldDelegate.title != title ||
      oldDelegate.scale != scale;
}

class _ClosePainter extends CustomPainter {
  const _ClosePainter(this.scale, this.palette);
  final double scale;
  final CrossAmpPalette palette;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = palette.surface);
    final light = Paint()..color = palette.muted;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, scale), light);
    canvas.drawRect(Rect.fromLTWH(0, 0, scale, size.height), light);
    final dark = Paint()
      ..color = palette.accent
      ..strokeWidth = scale;
    canvas.drawLine(
        Offset(2 * scale, 2 * scale), Offset(6 * scale, 6 * scale), dark);
    canvas.drawLine(
        Offset(6 * scale, 2 * scale), Offset(2 * scale, 6 * scale), dark);
  }

  @override
  bool shouldRepaint(_ClosePainter oldDelegate) =>
      oldDelegate.scale != scale ||
      oldDelegate.palette.accent != palette.accent ||
      oldDelegate.palette.surface != palette.surface;
}

class _GripPainter extends CustomPainter {
  const _GripPainter(this.scale, this.palette);
  final double scale;
  final CrossAmpPalette palette;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = palette.muted
      ..strokeWidth = scale;
    for (var i = 3.0; i <= 11; i += 4) {
      canvas.drawLine(Offset(size.width - i * scale, size.height - 3 * scale),
          Offset(size.width - 3 * scale, size.height - i * scale), paint);
    }
  }

  @override
  bool shouldRepaint(_GripPainter oldDelegate) =>
      oldDelegate.scale != scale || oldDelegate.palette.muted != palette.muted;
}
