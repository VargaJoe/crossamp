// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'mobile_route_guard.dart';

enum MobileNavigationAction {
  home,
  playerFullscreen,
  playlist,
  equalizer,
  visualization,
  visualizationFullscreen,
  karaoke,
  karaokeFullscreen,
}

/// Keeps the root player's toolbar available above ordinary internal pages.
/// The binding stays with the root player, so navigation never creates another
/// player or audio owner.
class MobileNavigationController extends ChangeNotifier {
  MobileNavigationController() {
    _observer = _MobileNavigationObserver(this);
  }

  static const fullscreenRouteName = 'crossamp.mobile.fullscreen';
  static const barHeight = 48.0;

  final navigatorKey = GlobalKey<NavigatorState>();
  late final _MobileNavigationObserver _observer;
  NavigatorObserver get observer => _observer;

  Object? _owner;
  Widget Function(BuildContext, bool)? _buildBar;
  Future<void> Function(MobileNavigationAction, bool)? _onAction;
  Future<void> Function(String)? _onMore;
  MobileRouteGuard? _guard;
  bool _preparing = false, _refreshPending = false, _disposed = false;

  Iterable<PageRoute<dynamic>> get _pages =>
      _observer.routes.whereType<PageRoute<dynamic>>();

  bool get isAwayFromRoot => _pages.length > 1;
  bool get isFullscreen =>
      _pages.lastOrNull?.settings.name == fullscreenRouteName;
  bool get hasModal => _observer.routes.any((route) => route is PopupRoute);
  bool get _hasBinding => _owner != null;

  void attach(Object owner,
      {required Widget Function(BuildContext, bool awayFromRoot) buildBar,
      required Future<void> Function(
              MobileNavigationAction action, bool fromPage)
          onAction,
      required Future<void> Function(String) onMore,
      required MobileRouteGuard guard}) {
    if (_disposed) return;
    _owner = owner;
    _buildBar = buildBar;
    _onAction = onAction;
    _onMore = onMore;
    _guard = guard;
    refresh();
  }

  void detach(Object owner) {
    if (!identical(owner, _owner)) return;
    _owner = null;
    _buildBar = null;
    _onAction = null;
    _onMore = null;
    _guard = null;
    refresh();
  }

  /// Root state can publish toolbar changes during its build. Notify listeners
  /// after that frame, coalescing observer and root updates together.
  void refresh() {
    if (_disposed || _refreshPending) return;
    _refreshPending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _refreshPending = false;
      if (!_disposed) notifyListeners();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  Widget buildBar(BuildContext context) =>
      _buildBar?.call(context, isAwayFromRoot) ?? const SizedBox.shrink();

  Future<void> select(MobileNavigationAction action) async {
    final callback = _onAction;
    if (callback == null) return;
    await _select((fromPage) => callback(action, fromPage));
  }

  Future<void> selectMore(String action) async {
    final callback = _onMore;
    if (callback == null) return;
    await _select((_) => callback(action));
  }

  Future<void> _select(Future<void> Function(bool) action) async {
    final guard = _guard;
    if (_disposed ||
        _preparing ||
        hasModal ||
        guard == null ||
        guard.isTransitioning) {
      return;
    }
    final navigator = navigatorKey.currentState;
    final pages = _pages.toList();
    final fromPage = navigator != null && pages.length > 1;
    _preparing = true;
    try {
      if (fromPage) {
        // Imperative pop deliberately bypasses a menu page's local PopScope.
        // Each outgoing lease is released only after its exit transition.
        navigator.popUntil((route) => identical(route, pages.first));
        await Future.wait(pages.skip(1).map((route) => route.completed));
        await guard.whenIdle;
      }
    } finally {
      // A new action can live until its settings/fullscreen route is closed.
      // Home must be usable while that action is awaiting its pushed route.
      _preparing = false;
    }
    if (!_disposed && _guard == guard && _hasBinding) {
      await action(fromPage);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _owner = null;
    _buildBar = null;
    _onAction = null;
    _onMore = null;
    _guard = null;
    super.dispose();
  }
}

class _MobileNavigationObserver extends NavigatorObserver {
  _MobileNavigationObserver(this.controller);

  final MobileNavigationController controller;
  final List<Route<dynamic>> routes = [];
  final Map<TransitionRoute<dynamic>, AnimationStatusListener> _transitions =
      {};

  Iterable<OverlayEntry> get popupEntries sync* {
    // Never retain outgoing route entries: Navigator can already have removed
    // them while their widgets are still mounted awaiting route disposal.
    for (final popup in routes.whereType<PopupRoute<dynamic>>()) {
      yield* popup.overlayEntries;
    }
  }

  void _watchTransition(Route<dynamic> route) {
    if (route is TransitionRoute<dynamic> && route.animation != null) {
      void changed(AnimationStatus _) => controller.refresh();
      _transitions[route] = changed;
      route.animation!.addStatusListener(changed);
      unawaited(route.completed.whenComplete(() {
        final listener = _transitions.remove(route);
        if (listener != null) route.animation?.removeStatusListener(listener);
        controller.refresh();
      }));
    }
  }

  void _removed(Route<dynamic> route) {
    routes.remove(route);
    controller.refresh();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    routes.add(route);
    _watchTransition(route);
    controller.refresh();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _removed(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _removed(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _watchTransition(newRoute);
    final index = oldRoute == null ? -1 : routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        routes.removeAt(index);
      } else {
        routes[index] = newRoute;
      }
    } else if (newRoute != null) {
      routes.add(newRoute);
    }
    controller.refresh();
  }
}

/// Present only around the actual app host, leaving standalone page fixtures
/// and desktop navigation free to retain their own leading controls.
class MobileNavigationScope extends InheritedWidget {
  const MobileNavigationScope(
      {super.key, required this.controller, required super.child});

  final MobileNavigationController controller;

  static MobileNavigationController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MobileNavigationScope>()
      ?.controller;

  @override
  bool updateShouldNotify(MobileNavigationScope oldWidget) =>
      controller != oldWidget.controller;
}

/// Wraps the MaterialApp Navigator from its builder. The bar itself lives in
/// that Navigator's overlay so PopupMenuButton can reach the same Navigator.
class MobileNavigationShell extends StatefulWidget {
  const MobileNavigationShell(
      {super.key, required this.controller, required this.child});

  final MobileNavigationController controller;
  final Widget child;

  @override
  State<MobileNavigationShell> createState() => _MobileNavigationShellState();
}

class _MobileNavigationShellState extends State<MobileNavigationShell> {
  OverlayEntry? _entry;
  OverlayState? _overlay;
  MediaQueryData? _nativeMedia;
  bool _syncPending = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(MobileNavigationShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _removeEntry();
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _syncOverlay();
  }

  void _removeEntry() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
    _overlay = null;
  }

  void _scheduleSync() {
    if (_syncPending) return;
    _syncPending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _syncPending = false;
      if (mounted) _syncOverlay();
    });
  }

  void _syncOverlay() {
    final controller = widget.controller;
    final overlay = controller.navigatorKey.currentState?.overlay;
    if (controller.isFullscreen || !controller._hasBinding || overlay == null) {
      _removeEntry();
      return;
    }
    if (_overlay != overlay) _removeEntry();
    if (_entry == null) {
      _entry = OverlayEntry(builder: _bar);
      _overlay = overlay;
      overlay.insert(_entry!);
    }
    // rearrange's `below` positions OMITTED entries below this entry. The
    // toolbar therefore follows every page but precedes all popup barriers.
    overlay.rearrange([
      _entry!,
      ...controller._observer.popupEntries,
    ], below: _entry);
    _entry!.markNeedsBuild();
  }

  Widget _bar(BuildContext context) {
    final media = _nativeMedia!;
    return Positioned(
        top: media.padding.top,
        left: media.padding.left,
        right: media.padding.right,
        height: MobileNavigationController.barHeight,
        child: MediaQuery(
            data: media,
            child: Material(
                color: Colors.black,
                child: Builder(builder: widget.controller.buildBar))));
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    _nativeMedia = media;
    _scheduleSync();
    return MobileNavigationScope(
        controller: widget.controller,
        child: MediaQuery(
            data: widget.controller.isFullscreen
                ? media
                : media.copyWith(
                    padding: media.padding.copyWith(
                        top: media.padding.top +
                            MobileNavigationController.barHeight)),
            child: widget.child));
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _removeEntry();
    super.dispose();
  }
}
