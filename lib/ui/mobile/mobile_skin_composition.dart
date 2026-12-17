// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'mobile_route_guard.dart';
import 'mobile_skin_focus.dart';
import 'mobile_navigation_shell.dart';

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
    this.karaokeBuilder,
    this.karaokeVisible = false,
    this.onKaraokeVisibility,
    this.onKaraokeSettings,
    this.onKaraokeFullscreen,
    this.onMoreAction,
    this.routeGuard,
    this.navigationController,
    this.showNavigation = true,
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
  final WidgetBuilder? karaokeBuilder;
  final bool karaokeVisible;
  final Future<void> Function(bool)? onKaraokeVisibility;
  final Future<void> Function()? onKaraokeSettings, onKaraokeFullscreen;
  final Future<void> Function(String action)? onMoreAction;
  final MobileRouteGuard? routeGuard;
  final MobileNavigationController? navigationController;
  final bool showNavigation;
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
  final _ownNavigation = MobileNavigationController();
  MobileNavigationController get _navigationController =>
      widget.navigationController ?? _ownNavigation;

  @override
  void initState() {
    super.initState();
    _navigationController.attach(this,
        buildBar: (_, away) => _navigation(awayFromRoot: away),
        onAction: _selectNavigation,
        onMore: _more,
        guard: _routeGuard);
  }

  @override
  void dispose() {
    _navigationController.detach(this);
    _ownNavigation.dispose();
    super.dispose();
  }

  void _updateView(VoidCallback update) {
    setState(update);
    _navigationController.refresh();
  }

  @override
  void didUpdateWidget(covariant MobileSkinComposition oldWidget) {
    super.didUpdateWidget(oldWidget);
    _navigationController.refresh();
    if (!oldWidget.karaokeVisible && widget.karaokeVisible && _visualization) {
      _viewRequest++;
      _visualization = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_visualization) {
          widget.onVisualizationVisibility(false);
        }
      });
    }
    if ((_visualization || _opening || widget.karaokeVisible) &&
        ((!oldWidget.eqVisible && widget.eqVisible) ||
            (!oldWidget.playlistVisible && widget.playlistVisible))) {
      // The original skin and toolbar share the same panel state. A skin
      // button must also bring its newly enabled panel out from behind the viz.
      final request = ++_viewRequest;
      _visualization = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && request == _viewRequest && !_covered) {
          widget.onVisualizationVisibility(false);
          if (widget.karaokeVisible) widget.onKaraokeVisibility?.call(false);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _navigationController.refresh();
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
      await widget.onKaraokeVisibility?.call(false);
      if (!mounted || request != _viewRequest || _covered) return;
      _updateView(() => _opening = true);
      try {
        await widget.onOpenVisualization();
        if (!mounted || request != _viewRequest) return;
        await widget.onHidePanels();
      } finally {
        if (mounted) _updateView(() => _opening = false);
      }
    }
    if (!mounted || request != _viewRequest) return;
    _updateView(() => _visualization = value);
    await widget.onVisualizationVisibility(value && !_covered);
  }

  Future<void> _cover(Future<void> Function() action) async {
    if (_covered) return;
    await _routeGuard.run(() async {
      _updateView(() => _covered = true);
      try {
        await widget.onVisualizationVisibility(false);
        if (mounted) await action();
      } finally {
        try {
          if (mounted) {
            await widget.onVisualizationVisibility(_visualization);
          }
        } finally {
          if (mounted) _updateView(() => _covered = false);
        }
      }
    });
  }

  Future<void> _togglePanel(Future<void> Function() toggle) async {
    if (_covered) return;
    final selecting = _setVisualization(false);
    final request = ++_viewRequest;
    await selecting;
    if (!mounted || _covered || request != _viewRequest) return;
    await widget.onKaraokeVisibility?.call(false);
    if (mounted && !_covered && request == _viewRequest) await toggle();
  }

  Future<void> _mainPanels() async {
    await _togglePanel(() async {});
  }

  Future<bool> _setKaraoke(bool value) async {
    if (_covered || widget.onKaraokeVisibility == null) return false;
    final selecting = _setVisualization(false);
    final request = ++_viewRequest;
    await selecting;
    if (!mounted || _covered || request != _viewRequest) return false;
    if (value) await widget.onHidePanels();
    if (!mounted || _covered || request != _viewRequest) return false;
    await widget.onKaraokeVisibility!(value);
    return mounted && !_covered && request == _viewRequest;
  }

  Future<void> _karaokeRoute(Future<void> Function()? action) async {
    if (action == null || _covered) return;
    if (await _setKaraoke(true)) await _cover(action);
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
              settings: const RouteSettings(
                  name: MobileNavigationController.fullscreenRouteName),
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
              settings: const RouteSettings(
                  name: MobileNavigationController.fullscreenRouteName),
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
      case 'settings':
        await _cover(widget.onVisualizationSettings);
      case 'karaokeSettings':
        await _karaokeRoute(widget.onKaraokeSettings);
      default:
        final actionHandler = widget.onMoreAction;
        if (actionHandler != null) await _cover(() => actionHandler(action));
    }
  }

  Future<void> _selectNavigation(
      MobileNavigationAction action, bool fromPage) async {
    switch (action) {
      case MobileNavigationAction.home:
        await _mainPanels();
      case MobileNavigationAction.playerFullscreen:
        await _fullscreenPlayer();
      case MobileNavigationAction.playlist:
        await _togglePanel(fromPage && widget.playlistVisible
            ? () async {}
            : widget.onTogglePlaylist);
      case MobileNavigationAction.equalizer:
        await _togglePanel(fromPage && widget.eqVisible
            ? () async {}
            : widget.onToggleEqualizer);
      case MobileNavigationAction.visualization:
        await _setVisualization(
            fromPage || !_visualization || !widget.visualizationReady);
      case MobileNavigationAction.visualizationFullscreen:
        await _fullscreen();
      case MobileNavigationAction.karaoke:
        await _setKaraoke(fromPage || !widget.karaokeVisible);
      case MobileNavigationAction.karaokeFullscreen:
        await _karaokeRoute(widget.onKaraokeFullscreen);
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

  static const _navigationHeight = 48.0;

  Widget _fullscreenIcon(IconData viewIcon) => SizedBox(
      width: 24,
      height: 24,
      child: Stack(clipBehavior: Clip.none, children: [
        const Icon(Icons.fullscreen),
        Positioned(
            right: -3,
            bottom: -3,
            child: ColoredBox(
                color: Colors.black, child: Icon(viewIcon, size: 14))),
      ]));

  Widget _navigation({bool awayFromRoot = false}) => SizedBox(
      width: double.infinity,
      height: _navigationHeight,
      child: IconButtonTheme(
          data: IconButtonThemeData(
              style: IconButton.styleFrom(
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, _navigationHeight),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap)),
          child: Row(
              children: <Widget>[
            IconButton(
                key: const Key('mobile-player-view'),
                tooltip: 'Main player',
                isSelected:
                    !awayFromRoot && !_visualization && !widget.karaokeVisible,
                color:
                    !awayFromRoot && !_visualization && !widget.karaokeVisible
                        ? Colors.white
                        : Colors.grey,
                onPressed: () =>
                    _navigationController.select(MobileNavigationAction.home),
                icon: const Icon(Icons.view_agenda_outlined)),
            IconButton(
                key: const Key('mobile-focus-player'),
                tooltip: 'Fullscreen player',
                onPressed: () => _navigationController
                    .select(MobileNavigationAction.playerFullscreen),
                icon: const Icon(Icons.fullscreen)),
            Semantics(
                toggled: !awayFromRoot && widget.playlistVisible,
                child: IconButton(
                    key: const Key('mobile-focus-playlist'),
                    tooltip: 'Playlist',
                    isSelected: !awayFromRoot && widget.playlistVisible,
                    color: !awayFromRoot && widget.playlistVisible
                        ? Colors.white
                        : Colors.grey,
                    onPressed: () => _navigationController
                        .select(MobileNavigationAction.playlist),
                    icon: const Icon(Icons.queue_music))),
            Semantics(
                toggled: !awayFromRoot && widget.eqVisible,
                child: IconButton(
                    key: const Key('mobile-focus-equalizer'),
                    tooltip: 'Equalizer',
                    isSelected: !awayFromRoot && widget.eqVisible,
                    color: !awayFromRoot && widget.eqVisible
                        ? Colors.white
                        : Colors.grey,
                    onPressed: () => _navigationController
                        .select(MobileNavigationAction.equalizer),
                    icon: const Icon(Icons.equalizer))),
            IconButton(
                key: const Key('mobile-visualization-view'),
                tooltip: 'Visualization',
                isSelected: !awayFromRoot && _visualization,
                color: !awayFromRoot && _visualization
                    ? Colors.white
                    : Colors.grey,
                onPressed: _opening
                    ? null
                    : () => _navigationController
                        .select(MobileNavigationAction.visualization),
                icon: const Icon(Icons.auto_awesome)),
            IconButton(
                key: const Key('mobile-visualization-fullscreen'),
                tooltip: 'Fullscreen visualizer',
                onPressed: widget.visualizationReady && !_opening
                    ? () => _navigationController
                        .select(MobileNavigationAction.visualizationFullscreen)
                    : null,
                icon: _fullscreenIcon(Icons.auto_awesome)),
            IconButton(
                key: const Key('mobile-karaoke-view'),
                tooltip: 'Karaoke',
                isSelected: !awayFromRoot && widget.karaokeVisible,
                color: !awayFromRoot && widget.karaokeVisible
                    ? Colors.white
                    : Colors.grey,
                onPressed: widget.onKaraokeVisibility == null
                    ? null
                    : () => _navigationController
                        .select(MobileNavigationAction.karaoke),
                icon: const Icon(Icons.lyrics_outlined)),
            IconButton(
                key: const Key('mobile-karaoke-fullscreen'),
                tooltip: 'Fullscreen karaoke',
                onPressed: widget.onKaraokeFullscreen == null
                    ? null
                    : () => _navigationController
                        .select(MobileNavigationAction.karaokeFullscreen),
                icon: _fullscreenIcon(Icons.lyrics_outlined)),
            PopupMenuButton<String>(
                key: const Key('mobile-more'),
                tooltip: 'More',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 200, maxWidth: 300),
                icon: Icon(Icons.more_horiz,
                    color: awayFromRoot ? Colors.white : Colors.grey),
                onSelected: _navigationController.selectMore,
                itemBuilder: (_) => [
                      _moreItem('settings', 'mobile-visualization-settings',
                          'Visualization settings'),
                      _moreItem('karaokeSettings', 'mobile-karaoke-settings',
                          'Karaoke settings',
                          enabled: widget.onKaraokeSettings != null),
                      _moreItem('systemControls', 'mobile-system-controls',
                          'System controls',
                          enabled: widget.onMoreAction != null),
                      _moreItem(
                          'deviceLink', 'mobile-device-link', 'Device link',
                          enabled: widget.onMoreAction != null),
                      _moreItem('transitions', 'mobile-transition-settings',
                          'Transition between tracks',
                          enabled: widget.onMoreAction != null),
                      _moreItem('skins', 'mobile-skin-settings', 'Skins',
                          enabled: widget.onMoreAction != null),
                      const PopupMenuDivider(),
                      _moreItem(
                          'systemLogs', 'mobile-system-logs', 'System logs',
                          enabled: widget.onMoreAction != null),
                      _moreItem('about', 'mobile-about', 'About CrossAmp',
                          enabled: widget.onMoreAction != null),
                    ]),
          ].map((button) => Expanded(child: button)).toList())));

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

  Widget _playerAndKaraoke(BoxConstraints constraints) {
    final logicalHeight = widget.shaded ? 14.0 : 116.0;
    final scale = math.max(
        0.0,
        math.min((constraints.maxWidth - 16) / 275,
            constraints.maxHeight * .35 / logicalHeight));
    final routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    return Column(children: [
      _panel(widget.playerBuilder, Size(275, logicalHeight), scale, 'player'),
      Expanded(
          child: !_covered && routeCurrent && widget.karaokeBuilder != null
              ? KeyedSubtree(
                  key: const Key('mobile-karaoke-surface'),
                  child: widget.karaokeBuilder!(context))
              : const SizedBox.shrink()),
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
    final labelStyle = Theme.of(context).textTheme.labelLarge;
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(labelStyle?.fontSize ?? 14) *
            (labelStyle?.height ?? 1.4);
    // Keep a usable player area below the complete toolbar. Error details are
    // still available from the menu when a short viewport cannot fit a banner.
    return constraints.maxHeight >=
        (widget.showNavigation ? _navigationHeight : 0) +
            math.max(48, lineHeight * 2 + 16) +
            48;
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
                        if (widget.showNavigation &&
                            safeConstraints.maxHeight >= 96)
                          _navigation(),
                        if (widget.loadingSkin)
                          const LinearProgressIndicator(minHeight: 2),
                        Expanded(
                            child: LayoutBuilder(
                                builder: (context, constraints) => widget
                                        .karaokeVisible
                                    ? _playerAndKaraoke(constraints)
                                    : _visualization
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
