import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A magnified view of the same pixel-art panel. At the initial 6x zoom even
/// the original 8px-wide playlist scrollbar is 48dp wide. Its hit region stays
/// exactly aligned with the visible skin. Move-view mode avoids slider/scroll
/// gesture competition when moving between distant controls.
class MobileSkinFocusPage extends StatefulWidget {
  const MobileSkinFocusPage({
    super.key,
    required this.title,
    required this.animation,
    required this.panelBuilder,
    required this.logicalSize,
    this.initialAnchor,
  });

  final String title;
  final Listenable animation;
  final WidgetBuilder panelBuilder;
  final Size Function() logicalSize;
  final Offset Function()? initialAnchor;

  @override
  State<MobileSkinFocusPage> createState() => _MobileSkinFocusPageState();
}

class _MobileSkinFocusPageState extends State<MobileSkinFocusPage> {
  final _transform = TransformationController();
  bool _moveView = false, _initialized = false;
  Size _viewport = Size.zero;
  Size? _lastLogicalSize;

  Size get _logicalSize => widget.logicalSize();
  double get _fit => math.min(_viewport.width / _logicalSize.width,
      _viewport.height / _logicalSize.height);
  Offset get _initialAnchor =>
      widget.initialAnchor?.call() ??
      Offset(_logicalSize.width / 2, _logicalSize.height / 2);

  void _zoom(double scale, {Offset? anchor}) {
    final oldScale = _transform.value.getMaxScaleOnAxis();
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    final scene = anchor ?? _transform.toScene(center);
    final next = scale.clamp(math.min(_fit, 6), 12.0).toDouble();
    _transform.value = Matrix4.identity()
      ..translate(center.dx - scene.dx * next, center.dy - scene.dy * next)
      ..scale(next);
    if (oldScale != next && mounted) setState(() {});
  }

  void _reset() => _zoom(6, anchor: _initialAnchor);

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: widget.animation,
      builder: (context, _) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
              title: Text(widget.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(48),
                  child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        IconButton(
                            key: const Key('mobile-focus-pan'),
                            tooltip:
                                _moveView ? 'Use skin controls' : 'Move view',
                            isSelected: _moveView,
                            onPressed: () =>
                                setState(() => _moveView = !_moveView),
                            icon: const Icon(Icons.pan_tool_alt)),
                        IconButton(
                            tooltip: 'Zoom out',
                            onPressed: () => _zoom(
                                _transform.value.getMaxScaleOnAxis() / 1.5),
                            icon: const Icon(Icons.zoom_out)),
                        IconButton(
                            tooltip: 'Zoom in',
                            onPressed: () => _zoom(
                                _transform.value.getMaxScaleOnAxis() * 1.5),
                            icon: const Icon(Icons.zoom_in)),
                        IconButton(
                            tooltip: 'Fit entire panel',
                            onPressed: () => _zoom(_fit,
                                anchor: Offset(_logicalSize.width / 2,
                                    _logicalSize.height / 2)),
                            icon: const Icon(Icons.fit_screen)),
                        IconButton(
                            tooltip: 'Reset touch zoom',
                            onPressed: _reset,
                            icon: const Icon(Icons.center_focus_strong)),
                      ])))),
          body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {
            _viewport = constraints.biggest;
            final size = _logicalSize;
            if ((!_initialized || _lastLogicalSize != size) &&
                !_viewport.isEmpty) {
              final scale =
                  _initialized ? _transform.value.getMaxScaleOnAxis() : 6.0;
              _initialized = true;
              _lastLogicalSize = size;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _logicalSize == size) {
                  _zoom(scale, anchor: _initialAnchor);
                }
              });
            }
            return ClipRect(
                child: InteractiveViewer(
                    key: const Key('mobile-focus-viewport'),
                    transformationController: _transform,
                    constrained: false,
                    alignment: Alignment.topLeft,
                    boundaryMargin: const EdgeInsets.all(80),
                    minScale: math.min(_fit, 6),
                    maxScale: 12,
                    panEnabled: _moveView,
                    child: IgnorePointer(
                        ignoring: _moveView,
                        child: MediaQuery.withNoTextScaling(
                            child: SizedBox.fromSize(
                                size: size,
                                child: widget.panelBuilder(context))))));
          }))));
}
