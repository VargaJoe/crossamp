import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'mobile_route_guard.dart';
import 'mobile_skin_focus.dart';

/// A phone hosts the original panels in one audio session. Only the enclosing
/// layout and a uniform skin scale change; no control hit regions are inflated.
class MobileSkinComposition extends StatefulWidget {
  const MobileSkinComposition({
    super.key,
    required this.animation,
    required this.playerBuilder,
    required this.equalizerBuilder,
    required this.playlistBuilder,
    required this.visualizationBuilder,
    required this.eqVisible,
    required this.playlistVisible,
    required this.shaded,
    required this.onOpenMenu,
    required this.onToggleEqualizer,
    required this.onTogglePlaylist,
    required this.onHidePanels,
    required this.onOpenVisualization,
    required this.onVisualizationSettings,
    required this.onVisualizationVisibility,
    this.onVisualizationFullscreen,
    this.onOpenKaraoke,
    this.routeGuard,
    this.visualizationReady = true,
    this.loadingSkin = false,
    this.error,
    this.transitionNotice,
    this.onShowError,
    this.onDismissError,
    this.onDismissTransition,
  });

  final Listenable animation;
  final WidgetBuilder playerBuilder, equalizerBuilder, playlistBuilder;
  final WidgetBuilder visualizationBuilder;
  final bool eqVisible,
      playlistVisible,
      shaded,
      loadingSkin,
      visualizationReady;
  final String? error, transitionNotice;
  final Future<void> Function() onOpenMenu;
  final Future<void> Function() onToggleEqualizer,
      onTogglePlaylist,
      onHidePanels;
  final Future<void> Function() onOpenVisualization, onVisualizationSettings;
  final Future<void> Function(bool) onVisualizationVisibility;
  final Future<void> Function(bool)? onVisualizationFullscreen;
  final Future<void> Function()? onOpenKaraoke;
  final MobileRouteGuard? routeGuard;
  final VoidCallback? onShowError, onDismissError, onDismissTransition;

  @override
  State<MobileSkinComposition> createState() => _MobileSkinCompositionState();
}

class _MobileSkinCompositionState extends State<MobileSkinComposition> {
  bool _visualization = false, _opening = false, _covered = false;
  bool _explicitFullscreen = false;
  bool? _landscape;
  int _viewRequest = 0;
  final _ownRouteGuard = MobileRouteGuard();
  MobileRouteGuard get _routeGuard => widget.routeGuard ?? _ownRouteGuard;

  @override
  void didUpdateWidget(covariant MobileSkinComposition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((_visualization || _opening) &&
        ((!oldWidget.eqVisible && widget.eqVisible) ||
            (!oldWidget.playlistVisible && widget.playlistVisible))) {
      // The original skin and toolbar share the same panel state. A skin
      // button must also bring its newly enabled panel out from behind the viz.
      final request = ++_viewRequest;
      _visualization = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && request == _viewRequest && !_covered) {
          widget.onVisualizationVisibility(false);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    if (landscape && _landscape == false && !_explicitFullscreen) {
      // Rotating the ordinary phone view starts with the whole original player.
      // An explicit fullscreen route manages its own orientation and visibility.
      _viewRequest++;
      _visualization = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_visualization && !_covered) {
          widget.onVisualizationVisibility(false);
        }
      });
    }
    _landscape = landscape;
  }

  Future<void> _setVisualization(bool value) async {
    if (_covered ||
        (value && _opening) ||
        (value == _visualization &&
            !_opening &&
            (!value || widget.visualizationReady))) {
      return;
    }
    final request = ++_viewRequest;
    if (value) {
      setState(() => _opening = true);
      try {
        await widget.onOpenVisualization();
        if (!mounted || request != _viewRequest) return;
        await widget.onHidePanels();
      } finally {
        if (mounted) setState(() => _opening = false);
      }
    }
    if (!mounted || request != _viewRequest) return;
    setState(() => _visualization = value);
    await widget.onVisualizationVisibility(value && !_covered);
  }

  Future<void> _cover(Future<void> Function() action) async {
    if (_covered) return;
    await _routeGuard.run(() async {
      _covered = true;
      try {
        await widget.onVisualizationVisibility(false);
        if (mounted) await action();
      } finally {
        try {
          if (mounted) {
            await widget.onVisualizationVisibility(_visualization);
          }
        } finally {
          _covered = false;
        }
      }
    });
  }

  Future<void> _togglePanel(Future<void> Function() toggle) async {
    if (_covered) return;
    final selecting = _setVisualization(false);
    final request = _viewRequest;
    await selecting;
    if (mounted && !_covered && request == _viewRequest) await toggle();
  }

  Future<void> _fullscreenPlayer() async {
    if (_covered) return;
    _explicitFullscreen = true;
    try {
      await _cover(() async {
        try {
          await SystemChrome.setPreferredOrientations([
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);
          await SystemChrome.setEnabledSystemUIMode(
              SystemUiMode.immersiveSticky);
          if (!mounted) return;
          final route = MaterialPageRoute<void>(
              builder: (_) => MobileFullscreenPlayerPage(
                    animation: widget.animation,
                    panelBuilder: widget.playerBuilder,
                    logicalSize: () => Size(275, widget.shaded ? 14 : 116),
                  ));
          await _routeGuard.push(context, route);
        } finally {
          await SystemChrome.setPreferredOrientations([]);
          await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        }
      });
    } finally {
      _explicitFullscreen = false;
    }
  }

  Future<void> _fullscreen() async {
    if (_covered || !widget.visualizationReady) return;
    if (!_visualization) await _setVisualization(true);
    if (!mounted || !_visualization || _covered) return;
    await _routeGuard.run(_fullscreenNow);
  }

  Future<void> _fullscreenNow() async {
    // The renderer and audio owner stay attached to this session. Only this
    // route requests landscape; Back restores the player's orientation policy.
    _covered = true;
    _explicitFullscreen = true;
    try {
      await widget.onVisualizationFullscreen?.call(true);
      await SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (!mounted) return;
      await _routeGuard.push<void>(
          context,
          MaterialPageRoute(
              builder: (_) => Scaffold(
                  backgroundColor: Colors.black,
                  body: SafeArea(
                      child: SizedBox.expand(
                          key: const Key(
                              'mobile-fullscreen-visualization-surface'),
                          child: AnimatedBuilder(
                              animation: widget.animation,
                              builder: (context, _) =>
                                  widget.visualizationBuilder(context)))))));
    } finally {
      try {
        await SystemChrome.setPreferredOrientations([]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await widget.onVisualizationFullscreen?.call(false);
        if (mounted) {
          await widget.onVisualizationVisibility(_visualization);
        }
      } finally {
        _explicitFullscreen = false;
        _covered = false;
      }
    }
  }

  Future<void> _more(String action) async {
    switch (action) {
      case 'player':
        await _fullscreenPlayer();
      case 'visualization':
        await _fullscreen();
      case 'settings':
        await _cover(widget.onVisualizationSettings);
      case 'karaoke':
        final open = widget.onOpenKaraoke;
        if (open != null) await _cover(open);
    }
  }

  PopupMenuItem<String> _moreItem(String value, String key, String label,
          {bool enabled = true}) =>
      PopupMenuItem<String>(
          key: ValueKey(key),
          value: value,
          enabled: enabled,
          height: 48,
          child: Text(label));

  Widget _navigation() => SizedBox(
      width: double.infinity,
      child: IconButtonTheme(
          data: IconButtonThemeData(
              style: IconButton.styleFrom(
                  foregroundColor: Colors.white,
                  minimumSize: const Size(48, 48),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap)),
          child: LayoutBuilder(builder: (context, constraints) {
            final maxColumns = (constraints.maxWidth / 48).floor().clamp(1, 6);
            final rows = (6 / maxColumns).ceil();
            final columns = (6 / rows).ceil();
            return Wrap(
                alignment: WrapAlignment.center,
                children: <Widget>[
                  IconButton(
                      key: const Key('mobile-menu'),
                      tooltip: 'Player menu',
                      onPressed: () => _cover(widget.onOpenMenu),
                      icon: const Icon(Icons.tune)),
                  IconButton(
                      key: const Key('mobile-player-view'),
                      tooltip:
                          _landscape == true ? 'Player' : 'Player and panels',
                      isSelected: !_visualization,
                      color: !_visualization ? Colors.white : Colors.grey,
                      onPressed: () => _setVisualization(false),
                      icon: const Icon(Icons.view_agenda_outlined)),
                  Semantics(
                      toggled: widget.eqVisible,
                      child: IconButton(
                          key: const Key('mobile-focus-equalizer'),
                          tooltip: 'Equalizer panel',
                          isSelected: widget.eqVisible,
                          color: widget.eqVisible ? Colors.white : Colors.grey,
                          onPressed: () =>
                              _togglePanel(widget.onToggleEqualizer),
                          icon: const Icon(Icons.equalizer))),
                  Semantics(
                      toggled: widget.playlistVisible,
                      child: IconButton(
                          key: const Key('mobile-focus-playlist'),
                          tooltip: 'Playlist panel',
                          isSelected: widget.playlistVisible,
                          color: widget.playlistVisible
                              ? Colors.white
                              : Colors.grey,
                          onPressed: () =>
                              _togglePanel(widget.onTogglePlaylist),
                          icon: const Icon(Icons.queue_music))),
                  IconButton(
                      key: const Key('mobile-visualization-view'),
                      tooltip: widget.visualizationReady
                          ? (_landscape == true
                              ? 'Visualization'
                              : 'Player and visualization')
                          : 'Start / retry visualization',
                      isSelected: _visualization,
                      color: _visualization ? Colors.white : Colors.grey,
                      onPressed: _opening
                          ? null
                          : () => _setVisualization(
                              !_visualization || !widget.visualizationReady),
                      icon: const Icon(Icons.auto_awesome)),
                  PopupMenuButton<String>(
                      key: const Key('mobile-more'),
                      tooltip: 'More',
                      constraints:
                          const BoxConstraints(minWidth: 200, maxWidth: 300),
                      icon: const Icon(Icons.more_horiz),
                      onSelected: (action) => _more(action),
                      itemBuilder: (_) => [
                            _moreItem('player', 'mobile-focus-player',
                                'Fullscreen player'),
                            _moreItem(
                                'visualization',
                                'mobile-visualization-fullscreen',
                                'Fullscreen visualization',
                                enabled:
                                    widget.visualizationReady && !_opening),
                            _moreItem(
                                'settings',
                                'mobile-visualization-settings',
                                'Visualization settings'),
                            if (widget.onOpenKaraoke != null)
                              _moreItem('karaoke', 'mobile-karaoke', 'Karaoke'),
                          ]),
                ]
                    .map((button) => SizedBox(
                        width: constraints.maxWidth / columns, child: button))
                    .toList());
          })));

  Widget _panel(WidgetBuilder builder, Size size, double scale, String name) =>
      SizedBox(
          key: ValueKey('mobile-$name-surface'),
          width: size.width * scale,
          height: size.height * scale,
          child: FittedBox(
              fit: BoxFit.contain,
              child: MediaQuery.withNoTextScaling(
                  child: SizedBox.fromSize(
                      size: size, child: Builder(builder: builder)))));

  Widget _panels(BoxConstraints constraints) {
    final width = math.max(1.0, constraints.maxWidth - 16);
    final height = math.max(1.0, constraints.maxHeight);
    final landscape = constraints.maxWidth > constraints.maxHeight;
    final logicalMainHeight = widget.shaded ? 14.0 : 116.0;
    final scale = landscape
        ? math.min(width / 275, height / logicalMainHeight)
        : width / 275;
    final fixedHeight = logicalMainHeight * (widget.eqVisible ? 2 : 1);
    final playlistHeight = widget.shaded
        ? 14.0
        : math.max(116.0, (height - 8) / scale - fixedHeight);
    return SingleChildScrollView(
        key: const Key('mobile-panels-scroll'),
        child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          _panel(widget.playerBuilder, Size(275, logicalMainHeight), scale,
              'player'),
          if (widget.eqVisible)
            _panel(widget.equalizerBuilder, Size(275, logicalMainHeight), scale,
                'equalizer'),
          if (widget.playlistVisible)
            _panel(widget.playlistBuilder, Size(275, playlistHeight), scale,
                'playlist'),
        ])));
  }

  Widget _playerAndVisualization(BoxConstraints constraints) {
    if (_landscape == true) {
      return SizedBox.expand(
          key: const Key('mobile-landscape-visualization-surface'),
          child: widget.visualizationBuilder(context));
    }
    final logicalHeight = widget.shaded ? 14.0 : 116.0;
    final scale = math.min((constraints.maxWidth - 16) / 275,
        constraints.maxHeight * .45 / logicalHeight);
    return Column(children: [
      _panel(widget.playerBuilder, Size(275, logicalHeight), scale, 'player'),
      Expanded(
          child: Padding(
              padding: const EdgeInsets.all(8),
              child: widget.visualizationBuilder(context))),
    ]);
  }

  Widget _notice(String label, VoidCallback? action,
          {bool error = false, VoidCallback? dismiss}) =>
      Material(
          color: error ? const Color(0xff651b19) : const Color(0xff343414),
          child: Row(children: [
            Expanded(
                child: TextButton(
                    onPressed: action,
                    child: Text(label,
                        maxLines: 2, overflow: TextOverflow.ellipsis))),
            if (dismiss != null)
              IconButton(
                  tooltip:
                      error ? 'Dismiss error' : 'Dismiss transition notice',
                  onPressed: dismiss,
                  icon: const Icon(Icons.close)),
          ]));

  bool _noticeFits(BoxConstraints constraints) {
    final columns = (constraints.maxWidth / 48).floor().clamp(1, 6);
    final toolbarHeight = (6 / columns).ceil() * 48;
    final labelStyle = Theme.of(context).textTheme.labelLarge;
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(labelStyle?.fontSize ?? 14) *
            (labelStyle?.height ?? 1.4);
    // Keep a usable player area below the complete toolbar. Error details are
    // still available from the menu when a short viewport cannot fit a banner.
    return constraints.maxHeight >=
        toolbarHeight + math.max(48, lineHeight * 2 + 16) + 48;
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !(_landscape == true && _visualization),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _landscape == true && _visualization) {
          _setVisualization(false);
        }
      },
      child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
              child: LayoutBuilder(
                  builder: (context, safeConstraints) => Column(children: [
                        if (safeConstraints.maxHeight >= 96) _navigation(),
                        if (widget.loadingSkin)
                          const LinearProgressIndicator(minHeight: 2),
                        Expanded(
                            child: LayoutBuilder(
                                builder: (context, constraints) =>
                                    _visualization
                                        ? _playerAndVisualization(constraints)
                                        : _panels(constraints))),
                        if (_noticeFits(safeConstraints) &&
                            widget.error != null)
                          _notice('Error · details', widget.onShowError,
                              error: true, dismiss: widget.onDismissError)
                        else if (_noticeFits(safeConstraints) &&
                            widget.transitionNotice?.isNotEmpty == true)
                          _notice(
                              'Track transition · details', widget.onShowError,
                              dismiss: widget.onDismissTransition),
                      ])))));
}
