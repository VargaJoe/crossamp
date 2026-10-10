import 'dart:math' as math;

import 'package:flutter/material.dart';

/// An auxiliary panel starts fully visible at a uniform fit. Zoom and view
/// movement are optional; reset always restores the complete original panel.
class MobileSkinFocusPage extends StatefulWidget {
  const MobileSkinFocusPage({
    super.key,
    required this.title,
    required this.animation,
    required this.panelBuilder,
    required this.logicalSize,
  });

  final String title;
  final Listenable animation;
  final WidgetBuilder panelBuilder;
  final Size Function() logicalSize;

  @override
  State<MobileSkinFocusPage> createState() => _MobileSkinFocusPageState();
}

class _MobileSkinFocusPageState extends State<MobileSkinFocusPage> {
  final _transform = TransformationController();
  bool _moveView = false, _initialized = false;
  Size _viewport = Size.zero;
  Size? _lastLogicalSize;
  Size? _lastViewport;

  Size get _logicalSize => widget.logicalSize();
  double get _fit => math.min(_viewport.width / _logicalSize.width,
      _viewport.height / _logicalSize.height);

  void _zoom(double scale, {Offset? anchor}) {
    final oldScale = _transform.value.getMaxScaleOnAxis();
    final center = Offset(_viewport.width / 2, _viewport.height / 2);
    final scene = anchor ?? _transform.toScene(center);
    final next = scale.clamp(_fit, math.max(_fit, 12.0)).toDouble();
    _transform.value = Matrix4.identity()
      ..translate(center.dx - scene.dx * next, center.dy - scene.dy * next)
      ..scale(next);
    if (oldScale != next && mounted) setState(() {});
  }

  void _reset() => _zoom(_fit,
      anchor: Offset(_logicalSize.width / 2, _logicalSize.height / 2));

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
                            tooltip: 'Reset to entire panel',
                            onPressed: _reset,
                            icon: const Icon(Icons.center_focus_strong)),
                      ])))),
          body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {
            _viewport = constraints.biggest;
            final size = _logicalSize;
            if ((!_initialized ||
                    _lastLogicalSize != size ||
                    _lastViewport != _viewport) &&
                !_viewport.isEmpty) {
              _initialized = true;
              _lastLogicalSize = size;
              _lastViewport = _viewport;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _logicalSize == size) {
                  _reset();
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
                    minScale: _fit,
                    maxScale: math.max(_fit, 12),
                    panEnabled: _moveView,
                    child: IgnorePointer(
                        ignoring: _moveView,
                        child: MediaQuery.withNoTextScaling(
                            child: SizedBox.fromSize(
                                size: size,
                                child: widget.panelBuilder(context))))));
          }))));
}

/// Only the original main panel occupies the player viewport. The return
/// button has its own header and never covers any sprite or control. If the OS
/// refuses landscape, fit the actual safe viewport without cropping/stretching.
class MobileFullscreenPlayerPage extends StatelessWidget {
  const MobileFullscreenPlayerPage({
    super.key,
    required this.animation,
    required this.panelBuilder,
    required this.logicalSize,
  });

  final Listenable animation;
  final WidgetBuilder panelBuilder;
  final Size Function() logicalSize;

  @override
  Widget build(BuildContext context) => Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
          child: LayoutBuilder(
              builder: (context, safeConstraints) => Column(children: [
                    // Very short windows use system Back rather than squeezing
                    // a 48dp return control over the original artwork.
                    if (safeConstraints.maxHeight >= 96)
                      SizedBox(
                          height: 48,
                          child: Align(
                              alignment: Alignment.centerLeft,
                              child: IconButton(
                                  key: const Key(
                                      'mobile-fullscreen-player-back'),
                                  tooltip: 'Return to player',
                                  color: Colors.white,
                                  onPressed: () => Navigator.of(context).pop(),
                                  icon: const Icon(Icons.arrow_back)))),
                    Expanded(
                        child: LayoutBuilder(
                            key: const Key('mobile-fullscreen-player-viewport'),
                            builder: (context, constraints) => AnimatedBuilder(
                                animation: animation,
                                builder: (context, _) {
                                  final size = logicalSize();
                                  final scale = math.min(
                                      constraints.maxWidth / size.width,
                                      constraints.maxHeight / size.height);
                                  return Center(
                                      child: SizedBox(
                                          key: const Key(
                                              'mobile-fullscreen-player-surface'),
                                          width: size.width * scale,
                                          height: size.height * scale,
                                          child: FittedBox(
                                              fit: BoxFit.contain,
                                              child:
                                                  MediaQuery.withNoTextScaling(
                                                      child: SizedBox.fromSize(
                                                          size: size,
                                                          child: panelBuilder(
                                                              context))))));
                                }))),
                  ]))));
}
