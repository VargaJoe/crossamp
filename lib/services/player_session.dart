import 'dart:ui' as ui;
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'dart:async';
import 'dart:convert';
import 'package:contextual_menu/contextual_menu.dart' as menus;
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'player_controller.dart';
import 'skin_service.dart';
import 'window_layout.dart';
import 'playlist_codec.dart';
import 'visualization_service.dart';
import 'visualization_library.dart';
import 'package:path/path.dart' as path;

/// Every native window has its own engine. Only main owns the audio queue.
class PlayerSession extends ChangeNotifier with WindowListener {
  PlayerSession(
      {required this.kind,
      required this.window,
      required this.rootId,
      required this.owner});
  final String kind, rootId;
  final WindowController? window;
  final PlayerController? owner;
  Future<void> Function(SourceAddMode mode)? onAddStream;
  Future<void> Function()? onChooseSource;
  Future<void> Function()? onVisualizations;
  VisualizationService? visualizations;
  Future<SourceAddMode?> Function()? onChooseAddMode;
  Future<void> Function(String message)? onShowMessage;
  final Map<String, WindowController> panels = {};
  final Map<String, Rect> frames = {};
  final Set<String> _ready = {}, _creating = {};
  final Set<String> _presentable = {};
  final Map<String, bool> _visibility = {};
  bool _minimized = false;
  Map<String, dynamic> data = {};
  final GlobalKey captureKey = GlobalKey();
  SkinImageCache? skin;
  String? _skinError;
  Timer? _skinErrorTimer;
  String? get skinError => _skinError;
  set skinError(String? value) {
    _skinErrorTimer?.cancel();
    _skinError = value;
    if (value != null) {
      _skinErrorTimer = Timer(const Duration(seconds: 12), () {
        _skinError = null;
        _notify();
      });
    }
  }

  bool loadingSkin = false, shaded = false, remaining = false;
  String? _loadedPath, _requestedPath, _failedPath;
  int _skinTicket = 0;
  int _stateRevision = -1;
  double _appliedScale = 0;
  Size? _appliedPlaylistSize;
  int _dialogDepth = 0;
  Timer? _moveTimer, _resizeTimer;
  Offset? _playlistResizeOrigin, _playlistResizePendingPointer;
  Size? _playlistResizeInitialSize;
  double _playlistResizeScale = 1;
  int _playlistResizeTicket = 0;
  Future<void>? _playlistResizeStarting,
      _playlistResizeApplying,
      _playlistResizeEnding;
  Future<void> _playlistGeometryWrites = Future<void>.value();
  int _playlistGeometryDepth = 0;
  bool _disposed = false,
      _started = false,
      _closing = false,
      _movingGroup = false;
  DateTime _ignoreMovesUntil = DateTime(0);
  bool get minimized => _minimized;
  bool get desktop => window != null;
  bool get isMain => kind == 'main';
  double get scale => (data['scale'] as num?)?.toDouble() ?? 1;
  double get playlistHeight => normalizePlaylistHeight(data['playlistHeight']);
  double get playlistWidth => normalizePlaylistWidth(data['playlistWidth']);
  Playback get playback => Playback.fromJson(
      Map<String, dynamic>.from(data['playback'] as Map? ?? {}));
  List<TrackItem> get tracks => (data['tracks'] as List? ?? [])
      .map((e) => TrackItem.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
  List<String> get eqPresetNames {
    final names = <String>[];
    for (final value in data['eqPresets'] as List? ?? const []) {
      if (value is Map && value['name'] is String) {
        names.add(value['name'] as String);
      }
    }
    return names;
  }

  String get activeEqPreset =>
      data['activeEqPreset'] as String? ?? EqualizerPreset.customName;
  bool flag(String key) => data[key] == true;
  int get currentIndex => (data['currentIndex'] as num?)?.toInt() ?? -1;
  TrackItem? get currentTrack {
    final items = tracks;
    final index = currentIndex;
    return index >= 0 && index < items.length ? items[index] : null;
  }

  TransitionMode get transitionMode =>
      TransitionMode.parse(data['transitionMode']);
  int get transitionDurationMs =>
      restoreTransitionDuration(data['transitionDurationMs']);
  String get transitionStatus {
    final current = playback;
    final setting = transitionMode == TransitionMode.original
        ? transitionMode.label
        : '${transitionMode.label} • ${transitionDurationMs == 0 ? 'Auto' : '${transitionDurationMs ~/ 1000} s'}';
    final description =
        transitionDurationMs == 0 && transitionMode != TransitionMode.original
            ? '${transitionMode.description} $autoTransitionDescription'
            : transitionMode.description;
    final notice = current.transitionNotice;
    if (notice != null && notice.isNotEmpty) {
      return '$setting. $notice $description';
    }
    if (current.transitionPhase == 'overlapping') {
      final progress = current.transitionProgress.isFinite
          ? (current.transitionProgress.clamp(0.0, 1.0) * 100).round()
          : 0;
      return '$setting. Transition $progress%. $description';
    }
    return '$setting. $description';
  }

  Size get logicalSize => Size(
      kind == 'playlist' ? playlistWidth : classicPanelWidth,
      shaded
          ? 14
          : kind == 'playlist'
              ? playlistHeight
              : classicPanelHeight);

  Future<void> start() async {
    if (desktop) {
      await window!.setWindowMethodHandler(_handleMethod);
      windowManager.addListener(this);
    }
    if (isMain) {
      await owner!.initialize();
      if (desktop && Platform.isWindows) {
        final support = owner!.storage.parent;
        visualizations = VisualizationService(
            storage: File(path.join(support.path, 'visualizations.json')),
            library: VisualizationLibrary(
                root: Directory(
                    path.join(support.path, 'visualizations', 'imports')),
                bundledDirectory: Directory(path.join(
                    path.dirname(Platform.resolvedExecutable),
                    'data',
                    'visualizations',
                    'presets'))));
        visualizations!.onError = owner!.reportError;
        await visualizations!.initialize();
      }
      owner!.addListener(_ownerChanged);
      data = owner!.toJson();
      await _applyState(data);
      if (desktop) frames['main'] = await windowManager.getBounds();
      _started = true;
      await _syncPanels();
    } else {
      final reply = await WindowController.fromWindowId(rootId)
          .invokeMethod<Map>('ready', {'kind': kind, 'id': window!.windowId});
      if (reply != null) {
        await _applyState(Map<String, dynamic>.from(reply['state'] as Map));
        await _setPosition(Offset(
            (reply['x'] as num).toDouble(), (reply['y'] as num).toDouble()));
      }
      _started = true;
      // Main serializes initial visibility with dialogs/minimize/preferences.
      await WindowController.fromWindowId(rootId)
          .invokeMethod('presentable', {'kind': kind});
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _ownerChanged() {
    if (_disposed) return;
    data = owner!.toJson();
    unawaited(_applyState(data));
    if (_started) {
      unawaited(_syncPanels());
      _broadcast();
    }
    _notify();
  }

  Future<void> _applyState(Map<String, dynamic> state) async {
    final revision = (state['stateRevision'] as num?)?.toInt();
    if (revision != null) {
      if (revision < _stateRevision) return;
      _stateRevision = revision;
    }
    data = state;
    final playlistSize = Size(playlistWidth, playlistHeight);
    if (desktop &&
        (_appliedScale != scale ||
            (kind == 'playlist' && _appliedPlaylistSize != playlistSize))) {
      _appliedScale = scale;
      _appliedPlaylistSize = playlistSize;
      if (_dialogDepth == 0) {
        await resize();
      }
    }
    // A newer broadcast may arrive while native resizing is pending.
    if (_disposed || !identical(data, state)) return;
    final path = state['skinPath'] as String?;
    if (path != _loadedPath && path != _requestedPath && path != _failedPath) {
      await loadSkin(path, commit: false);
    }
    _notify();
  }

  Future<void> loadSkin(String? path, {bool commit = true}) async {
    final ticket = ++_skinTicket;
    _requestedPath = path;
    _failedPath = null;
    loadingSkin = true;
    skinError = null;
    _notify();
    try {
      if (path == null) {
        SkinService.instance.clear();
        skin = null;
      } else {
        final loaded = await SkinService.instance.loadFromFile(path);
        if (ticket != _skinTicket) return;
        skin = loaded;
      }
      _loadedPath = path;
      if (commit && isMain) owner!.setSkin(path);
    } catch (e) {
      if (ticket == _skinTicket) {
        _failedPath = path;
        skinError = 'Could not load skin: $e';
        if (commit) owner?.reportError(skinError!);
      }
    } finally {
      if (ticket == _skinTicket) {
        loadingSkin = false;
        _requestedPath = null;
        _notify();
      }
    }
  }

  Future<void> resize() => _replacePlaylistGeometry(_resizeWindow);

  Future<void> _resizeWindow() async {
    if (!desktop || _disposed || _closing) return;
    final size = logicalSize * scale;
    final canResizeVertically = kind == 'playlist' && !shaded;
    final minimum = Size(
        (canResizeVertically ? classicPanelWidth : logicalSize.width) * scale,
        (canResizeVertically ? classicPanelHeight : logicalSize.height) *
            scale);
    final maximum = Size(
        (canResizeVertically ? maximumPlaylistWidth : logicalSize.width) *
            scale,
        (canResizeVertically ? maximumPlaylistHeight : logicalSize.height) *
            scale);
    // Release the previous fixed bounds first; otherwise switching from 2x to
    // 1x can leave the old minimum larger than the new maximum.
    await windowManager.setResizable(false);
    await windowManager.setMinimumSize(const Size(1, 1));
    await windowManager.setMaximumSize(
        const Size(maximumPlaylistHeight * 2, maximumPlaylistHeight * 2));
    await windowManager.setSize(size);
    await windowManager.setMinimumSize(minimum);
    await windowManager.setMaximumSize(maximum);
    await windowManager.setResizable(canResizeVertically);
    if (isMain) frames['main'] = await windowManager.getBounds();
  }

  /// Native classic windows are tiny. Give message details a readable surface,
  /// then restore the user's panel geometry without persisting dialog dimensions.
  Future<T> withReadableDialog<T>(Future<T> Function() show) async {
    if (!desktop || _dialogDepth > 0) return show();
    return _replacePlaylistGeometry(() => _showReadableDialog(show));
  }

  Future<T> _showReadableDialog<T>(Future<T> Function() show) async {
    _resizeTimer?.cancel();
    final bounds = await windowManager.getBounds();
    _dialogDepth++;
    await visualizations?.suspend(true);
    try {
      if (isMain) {
        for (final entry in panels.entries.toList()) {
          await entry.value.hide();
          _visibility[entry.key] = false;
        }
      }
      await windowManager.setResizable(false);
      await windowManager.setMinimumSize(const Size(1, 1));
      await windowManager.setMaximumSize(const Size(8192, 8192));
      await windowManager.setSize(const Size(560, 360));
      await windowManager.center();
      return await show();
    } finally {
      _ignoreMovesUntil = DateTime.now().add(const Duration(milliseconds: 300));
      await windowManager.setBounds(bounds);
      _dialogDepth--;
      if (!_disposed && !_closing) await _resizeWindow();
      if (isMain && !_disposed && !_closing) {
        await _syncPanels();
        await windowManager.focus();
      }
    }
  }

  Future<T> _replacePlaylistGeometry<T>(Future<T> Function() action) {
    if (!desktop || kind != 'playlist') return action();
    _playlistGeometryDepth++;
    _resizeTimer?.cancel();
    final starting = _playlistResizeStarting;
    final applying = _playlistResizeApplying;
    // Replacement cancels the uncommitted drag. Never read replacement geometry
    // (a 14px shade or a dialog) back as the expanded playlist preference.
    _playlistResizeTicket++;
    _playlistResizeOrigin = null;
    _playlistResizeInitialSize = null;
    _playlistResizePendingPointer = null;
    final task = _playlistGeometryWrites.then<T>((_) async {
      await Future.wait<void>([
        for (final pending in [starting, applying])
          if (pending != null)
            pending.catchError((Object _) {
              // Failure of a canceled drag must not block replacement geometry.
            }),
      ]);
      return action();
    });
    final completed = task.whenComplete(() => _playlistGeometryDepth--);
    _playlistGeometryWrites =
        completed.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return completed;
  }

  Future<void> beginPlaylistResize(Offset pointer) async {
    if (!desktop ||
        kind != 'playlist' ||
        shaded ||
        _closing ||
        _disposed ||
        _dialogDepth > 0 ||
        _playlistGeometryDepth > 0 ||
        !pointer.dx.isFinite ||
        !pointer.dy.isFinite) {
      return;
    }
    final ticket = ++_playlistResizeTicket;
    final previousApply = _playlistResizeApplying;
    _resizeTimer?.cancel();
    _playlistResizeOrigin = pointer;
    _playlistResizePendingPointer = null;
    _playlistResizeInitialSize = null;
    _playlistResizeScale = scale;
    _playlistResizeEnding = null;
    final starting = _resizePlaylistSafely(() async {
      // Finish any previous native write before reading the next drag's origin.
      try {
        await previousApply;
      } catch (_) {
        // A failed previous gesture must not cancel this new gesture.
      }
      if (_disposed || ticket != _playlistResizeTicket) return;
      final initial = await windowManager.getSize();
      if (_disposed || ticket != _playlistResizeTicket) return;
      _playlistResizeInitialSize = initial;
      await _applyPlaylistResize();
    }());
    _playlistResizeStarting = starting;
    await starting;
    if (identical(_playlistResizeStarting, starting)) {
      _playlistResizeStarting = null;
    }
  }

  Future<void> updatePlaylistResize(Offset pointer) async {
    if (_playlistResizeOrigin == null ||
        !pointer.dx.isFinite ||
        !pointer.dy.isFinite) {
      return;
    }
    _playlistResizePendingPointer = pointer;
    await _resizePlaylistSafely(_applyPlaylistResize());
  }

  Future<void> endPlaylistResize() {
    final ending = _playlistResizeEnding;
    if (ending != null) return ending;
    final task = _endPlaylistResize();
    late final Future<void> completed;
    completed = task.whenComplete(() {
      if (identical(_playlistResizeEnding, completed)) {
        _playlistResizeEnding = null;
      }
    });
    _playlistResizeEnding = completed;
    return completed;
  }

  Future<void> _endPlaylistResize() async {
    final ticket = _playlistResizeTicket;
    await _resizePlaylistSafely(() async {
      await _playlistResizeStarting;
      if (_disposed || ticket != _playlistResizeTicket) return;
      await _applyPlaylistResize();
      if (_disposed ||
          ticket != _playlistResizeTicket ||
          _playlistResizeOrigin == null) {
        return;
      }
      final size = await windowManager.getSize();
      if (_disposed ||
          ticket != _playlistResizeTicket ||
          _playlistResizeOrigin == null) {
        return;
      }
      final logical = size / _playlistResizeScale;
      _playlistResizeOrigin = null;
      _playlistResizeInitialSize = null;
      _playlistResizePendingPointer = null;
      _resizeTimer?.cancel();
      await command(
          'playlistSize', {'width': logical.width, 'height': logical.height});
      await _reportMoved(snap: false);
    }());
  }

  Future<void> _applyPlaylistResize() {
    if (_playlistResizeInitialSize == null) return Future<void>.value();
    final applying = _playlistResizeApplying;
    if (applying != null) return applying;
    final task = () async {
      while (!_disposed &&
          _playlistResizeOrigin != null &&
          _playlistResizeInitialSize != null &&
          _playlistResizePendingPointer != null) {
        final pointer = _playlistResizePendingPointer!;
        _playlistResizePendingPointer = null;
        final size = playlistResizeTarget(_playlistResizeInitialSize!,
            _playlistResizeOrigin!, pointer, _playlistResizeScale);
        // One native write in flight; new movement replaces the pending position.
        await windowManager.setSize(size);
      }
    }();
    final completed = task.whenComplete(() => _playlistResizeApplying = null);
    _playlistResizeApplying = completed;
    return completed;
  }

  Future<void> _resizePlaylistSafely(Future<void> action) async {
    final ticket = _playlistResizeTicket;
    try {
      await action;
    } catch (error) {
      if (ticket != _playlistResizeTicket || _playlistResizeOrigin == null) {
        return;
      }
      _playlistResizeOrigin = null;
      _playlistResizeInitialSize = null;
      _playlistResizePendingPointer = null;
      if (!_disposed && !_closing) {
        try {
          await command(
              'reportError', {'message': 'Could not resize playlist: $error'});
        } catch (_) {
          // The main engine may already be closing.
        }
      }
    }
  }

  Future<void> toggleShade() => _replacePlaylistGeometry(() async {
        shaded = !shaded;
        if (desktop && kind == 'playlist') {
          await _resizeWindow();
        } else {
          await resize();
        }
        _notify();
        if (desktop) await _reportMoved(snap: false);
      });

  Future<void> drag() async {
    if (desktop) await windowManager.startDragging();
  }

  Future<void> _setPosition(Offset position) async {
    _ignoreMovesUntil = DateTime.now().add(const Duration(milliseconds: 200));
    await windowManager.setPosition(position);
  }

  Future<void> _syncPanels() async {
    if (!desktop ||
        !isMain ||
        !_started ||
        _closing ||
        _minimized ||
        _dialogDepth > 0) {
      return;
    }
    await visualizations?.suspend(false);
    for (final panel in ['equalizer', 'playlist']) {
      // Creating/showing another engine yields. A dialog or minimize may have
      // started since this synchronization pass entered.
      if (_closing || _minimized || _dialogDepth > 0) return;
      final visible =
          flag(panel == 'equalizer' ? 'eqVisible' : 'playlistVisible');
      final existing = panels[panel];
      if (existing != null &&
          _presentable.contains(panel) &&
          _visibility[panel] != visible) {
        _visibility[panel] = visible;
        if (visible) {
          await existing.show();
          if (_closing || _minimized || _dialogDepth > 0) {
            await existing.hide();
            _visibility[panel] = false;
          }
        } else {
          await existing.hide();
        }
      } else if (existing == null && visible && _creating.add(panel)) {
        try {
          final child = await WindowController.create(WindowConfiguration(
              hiddenAtLaunch: true,
              arguments:
                  jsonEncode({'kind': panel, 'rootId': window!.windowId})));
          panels.putIfAbsent(panel, () => child);
          _visibility.putIfAbsent(panel, () => false);
        } catch (e) {
          owner!.reportError('Could not open $panel: $e');
        } finally {
          _creating.remove(panel);
        }
      }
    }
  }

  void _broadcast() {
    for (final entry in panels.entries) {
      if (!_ready.contains(entry.key)) continue;
      unawaited(entry.value.invokeMethod('state', data).catchError((Object e) {
        // An auxiliary engine may be closing; the main player remains usable.
        _ready.remove(entry.key);
        _presentable.remove(entry.key);
        return null;
      }));
    }
  }

  Future<dynamic> _handleMethod(MethodCall call) async {
    final args = Map<String, dynamic>.from(call.arguments as Map? ?? {});
    switch (call.method) {
      case 'capture':
        if (!const bool.fromEnvironment('CROSSAMP_TEST')) {
          throw MissingPluginException(call.method);
        }
        return capture();
      case 'testNoticeState':
        if (!const bool.fromEnvironment('CROSSAMP_TEST')) {
          throw MissingPluginException(call.method);
        }
        return {
          'visible': data['visibleTransitionNotice'],
          'latest': data['latestTransitionNotice']
        };
      case 'testTapNotice':
        if (!const bool.fromEnvironment('CROSSAMP_TEST')) {
          throw MissingPluginException(call.method);
        }
        await WidgetsBinding.instance.endOfFrame;
        if (data['visibleTransitionNotice'] == null) {
          throw StateError('No visible transition notice to click');
        }
        final noticeBox =
            captureKey.currentContext!.findRenderObject()! as RenderBox;
        final point =
            noticeBox.localToGlobal(Offset(40, noticeBox.size.height - 7));
        GestureBinding.instance.handlePointerEvent(PointerDownEvent(
            pointer: 8973,
            kind: ui.PointerDeviceKind.mouse,
            position: point,
            buttons: kPrimaryMouseButton));
        GestureBinding.instance.handlePointerEvent(PointerUpEvent(
            pointer: 8973, kind: ui.PointerDeviceKind.mouse, position: point));
        await Future<void>.delayed(const Duration(milliseconds: 350));
        return data['visibleTransitionNotice'] == null;
      case 'testResizeGesture':
        if (!const bool.fromEnvironment('CROSSAMP_TEST') ||
            kind != 'playlist') {
          throw MissingPluginException(call.method);
        }
        // AOT regression: route mouse events through the rendered resize grip,
        // rather than calling the resize controller or setting size directly.
        await WidgetsBinding.instance.endOfFrame;
        final box = captureKey.currentContext!.findRenderObject()! as RenderBox;
        final start = box.localToGlobal(
            Offset(box.size.width - 4 * scale, box.size.height - 4 * scale));
        final delta = Offset(
            (args['dx'] as num).toDouble(), (args['dy'] as num).toDouble());
        const pointer = 8972;
        GestureBinding.instance.handlePointerEvent(PointerDownEvent(
            pointer: pointer,
            kind: ui.PointerDeviceKind.mouse,
            position: start,
            buttons: kPrimaryMouseButton));
        try {
          if (_playlistResizeOrigin == null) {
            throw StateError(
                'Rendered playlist resize grip did not receive down');
          }
          await _playlistResizeStarting;
          GestureBinding.instance.handlePointerEvent(PointerMoveEvent(
              pointer: pointer,
              kind: ui.PointerDeviceKind.mouse,
              position: start + delta,
              delta: delta,
              buttons: kPrimaryMouseButton));
          await _playlistResizeApplying;
          await WidgetsBinding.instance.endOfFrame;
          GestureBinding.instance.handlePointerEvent(PointerUpEvent(
              pointer: pointer,
              kind: ui.PointerDeviceKind.mouse,
              position: start + delta));
          await _playlistResizeEnding;
        } finally {
          GestureBinding.instance.handlePointerEvent(PointerCancelEvent(
              pointer: pointer,
              kind: ui.PointerDeviceKind.mouse,
              position: start + delta));
        }
        final resized = await windowManager.getSize();
        return {'width': resized.width, 'height': resized.height};
      case 'state':
        await _applyState(args);
        return true;
      case 'ready':
        final panel = args['kind'] as String;
        panels[panel] = WindowController.fromWindowId(args['id'] as String);
        _ready.add(panel);
        _visibility.putIfAbsent(panel, () => false);
        final main = frames['main'] ?? await windowManager.getBounds();
        final top = panel == 'equalizer'
            ? main.bottom
            : main.bottom + (flag('eqVisible') ? 116 * scale : 0);
        frames[panel] = Rect.fromLTWH(
            main.left,
            top,
            (panel == 'playlist' ? playlistWidth : classicPanelWidth) * scale,
            (panel == 'playlist' ? playlistHeight : classicPanelHeight) *
                scale);
        return {'state': owner!.toJson(), 'x': main.left, 'y': top};
      case 'presentable':
        final panel = args['kind'] as String;
        _presentable.add(panel);
        if (_closing || _minimized || _dialogDepth > 0) {
          await panels[panel]?.hide();
          _visibility[panel] = false;
        }
        await _syncPanels();
        return true;
      case 'command':
        await command(args['op'] as String,
            Map<String, dynamic>.from(args['args'] as Map? ?? {}));
        return true;
      case 'position':
        await _setPosition(Offset(
            (args['x'] as num).toDouble(), (args['y'] as num).toDouble()));
        return true;
      case 'bounds':
        final bounds = await windowManager.getBounds();
        return {
          'x': bounds.left,
          'y': bounds.top,
          'w': bounds.width,
          'h': bounds.height,
          'shaded': shaded,
          'skinPath': _loadedPath,
          'skinError': skinError,
          'visible': await windowManager.isVisible()
        };
      case 'moved':
        await _acceptMoved(args['kind'] as String, _rect(args),
            snap: args['snap'] == true);
        return true;
      case 'shade':
        await toggleShade();
        return true;
      case 'message':
        await onShowMessage?.call(args['text'] as String);
        return true;
      case 'shutdown':
        await windowManager.destroy();
        return true;
      default:
        throw MissingPluginException(call.method);
    }
  }

  Rect _rect(Map<String, dynamic> args) => Rect.fromLTWH(
      (args['x'] as num).toDouble(),
      (args['y'] as num).toDouble(),
      (args['w'] as num).toDouble(),
      (args['h'] as num).toDouble());
  Future<void> _reportMoved({required bool snap}) async {
    if (!desktop ||
        !_started ||
        _dialogDepth > 0 ||
        DateTime.now().isBefore(_ignoreMovesUntil)) {
      return;
    }
    final bounds = await windowManager.getBounds();
    if (isMain) {
      await _acceptMoved(kind, bounds, snap: snap);
    } else {
      await WindowController.fromWindowId(rootId).invokeMethod('moved', {
        'kind': kind,
        'x': bounds.left,
        'y': bounds.top,
        'w': bounds.width,
        'h': bounds.height,
        'snap': snap
      });
    }
  }

  Future<void> _acceptMoved(String panel, Rect bounds,
      {required bool snap}) async {
    if (_movingGroup) return;
    final old = frames[panel];
    final active = <String, Rect>{
      for (final e in frames.entries)
        if (e.key == 'main' ||
            flag(e.key == 'equalizer' ? 'eqVisible' : 'playlistVisible'))
          e.key: e.value
    };
    if (panel == 'main' && old != null) {
      final delta = bounds.topLeft - old.topLeft;
      if (delta.distance > 0) {
        _movingGroup = true;
        try {
          for (final key
              in connectedPanels(active, 'main').where((k) => k != 'main')) {
            final next = frames[key]!.shift(delta);
            frames[key] = next;
            await panels[key]
                ?.invokeMethod('position', {'x': next.left, 'y': next.top});
          }
        } finally {
          _movingGroup = false;
        }
      }
    }
    frames[panel] = bounds;
    if (snap && panel != 'main') {
      final target = snapPanel(bounds,
          active.entries.where((e) => e.key != panel).map((e) => e.value),
          distance: 12 * scale);
      if (target.topLeft != bounds.topLeft) {
        frames[panel] = target;
        await panels[panel]
            ?.invokeMethod('position', {'x': target.left, 'y': target.top});
      }
    }
  }

  @override
  void onWindowMove() {
    _moveTimer?.cancel();
    _moveTimer =
        Timer(const Duration(milliseconds: 70), () => _reportMoved(snap: true));
  }

  @override
  void onWindowMoved() {
    _moveTimer?.cancel();
    unawaited(_reportMoved(snap: true));
  }

  @override
  void onWindowResized() {
    if (kind == 'playlist' &&
        !shaded &&
        _dialogDepth == 0 &&
        _playlistGeometryDepth == 0 &&
        _playlistResizeOrigin == null) {
      _resizeTimer?.cancel();
      _resizeTimer = Timer(const Duration(milliseconds: 120),
          () => unawaited(_persistPlaylistHeight()));
    }
  }

  Future<void> _persistPlaylistHeight() async {
    if (!desktop ||
        !_started ||
        _closing ||
        shaded ||
        _dialogDepth > 0 ||
        _playlistGeometryDepth > 0 ||
        _playlistResizeOrigin != null) {
      return;
    }
    final ticket = _playlistResizeTicket;
    final persistenceScale = scale;
    final bounds = await windowManager.getBounds();
    if (_dialogDepth > 0 ||
        _closing ||
        _disposed ||
        shaded ||
        _playlistGeometryDepth > 0 ||
        _playlistResizeOrigin != null ||
        persistenceScale != scale ||
        ticket != _playlistResizeTicket) {
      return;
    }
    await command('playlistSize', {
      'width': bounds.width / persistenceScale,
      'height': bounds.height / persistenceScale
    });
    await _reportMoved(snap: false);
  }

  @override
  void onWindowClose() {
    unawaited(close());
  }

  @override
  void onWindowMinimize() {
    if (isMain) {
      _minimized = true;
      unawaited(visualizations?.suspend(true));
      _notify();
      _visibility.clear();
      for (final panel in panels.values) {
        unawaited(panel.hide());
      }
    }
  }

  @override
  void onWindowRestore() {
    if (isMain) {
      _minimized = false;
      _notify();
      unawaited(_syncPanels());
    }
  }

  @override
  void onWindowFocus() {
    if (isMain &&
        desktop &&
        Platform.isWindows &&
        _started &&
        !_closing &&
        !_minimized) {
      unawaited(const MethodChannel('crossamp/lifecycle')
          .invokeMethod('raiseOwnedWindows'));
    }
  }

  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    if (!isMain) {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('command', {'op': op, 'args': args});
      return;
    }
    try {
      if ((op == 'files' ||
              op == 'folder' ||
              op == 'stream' ||
              op == 'loadPlaylist') &&
          !args.containsKey('addMode') &&
          !args.containsKey('autoplay')) {
        await _chooseAddMode(op);
        return;
      }
      switch (op) {
        case 'visualization':
          await visualizations?.open();
          break;
        case 'visualizationSettings':
          await onVisualizations?.call();
          break;
        case 'menu':
          await openMenu();
          break;
        case 'sources':
          await openSourceMenu();
          break;
        case 'exit':
          await closeAll();
          break;
        case 'play':
          if (owner!.tracks.isEmpty) {
            await openSourceMenu();
          } else {
            await owner!.play();
          }
          break;
        case 'pause':
          await owner!.pause();
          break;
        case 'stop':
          await owner!.stop();
          break;
        case 'previous':
          await owner!.previous();
          break;
        case 'next':
          await owner!.next();
          break;
        case 'seek':
          await owner!
              .seek(Duration(milliseconds: (args['ms'] as num).toInt()));
          break;
        case 'volume':
          await owner!.setVolume((args['value'] as num).toDouble());
          break;
        case 'balance':
          await owner!.setBalance((args['value'] as num).toDouble());
          break;
        case 'loadPlaylist':
          final picked = await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['m3u', 'm3u8', 'pls'],
              dialogTitle: 'Open Winamp playlist');
          final path = picked?.files.single.path;
          if (path != null) {
            final imported = await const PlaylistCodec().read(File(path));
            await owner!.importTracks(imported,
                mode: SourceAddMode.fromArguments(args));
          }
          break;
        case 'savePlaylist':
          final format = args['format'] as String?;
          if (format == null && desktop) {
            await menus.popUpContextualMenu(menus.Menu(items: [
              for (final extension in ['m3u8', 'm3u', 'pls'])
                menus.MenuItem(
                    label: extension == 'm3u8'
                        ? 'M3U8 · Unicode'
                        : '${extension.toUpperCase()} · Windows-1250',
                    onClick: (_) =>
                        command('savePlaylist', {'format': extension}))
            ]));
            break;
          }
          final extension = format ?? 'm3u8';
          if (!['m3u8', 'm3u', 'pls'].contains(extension)) {
            throw const FormatException('Unknown playlist format.');
          }
          final path = await FilePicker.platform.saveFile(
              dialogTitle: 'Save Winamp playlist',
              fileName: 'playlist.$extension',
              type: FileType.custom,
              allowedExtensions: [extension]);
          if (path != null) {
            final destination =
                RegExp(r'\.(m3u8|m3u|pls)$', caseSensitive: false)
                        .hasMatch(path)
                    ? path
                    : '$path.$extension';
            final bytes = const PlaylistCodec().encode(
                List<TrackItem>.of(owner!.tracks),
                destinationPath: destination);
            final temporary = File(
                '$destination.crossamp-${DateTime.now().microsecondsSinceEpoch}.tmp');
            try {
              await temporary.writeAsBytes(bytes, flush: true);
              await temporary.rename(destination);
            } catch (_) {
              if (await temporary.exists()) await temporary.delete();
              rethrow;
            }
          }
          break;
        case 'files':
          await _pickFiles(mode: SourceAddMode.fromArguments(args));
          break;
        case 'stream':
          if (onAddStream == null) {
            throw StateError('The Add stream dialog is not available yet.');
          }
          await onAddStream!(SourceAddMode.fromArguments(args));
          break;
        case 'addStream':
          final kind = args['kind'];
          if (kind != SourceKind.httpMedia.name &&
              kind != SourceKind.liveStream.name) {
            throw const FormatException('Unknown remote source kind.');
          }
          await owner!.addSource(
              MediaSource.remote(args['url'] as String,
                  kind: kind == SourceKind.httpMedia.name
                      ? SourceKind.httpMedia
                      : SourceKind.liveStream),
              mode: SourceAddMode.fromArguments(args));
          break;
        case 'folder':
          final mode = SourceAddMode.fromArguments(args);
          final path = await FilePicker.platform
              .getDirectoryPath(dialogTitle: 'Add music folder');
          if (path != null) await owner!.addFolder(path, mode: mode);
          break;
        case 'skin':
          final picked = await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['wsz'],
              dialogTitle: 'Open Winamp skin');
          if (picked?.files.single.path != null) {
            await loadSkin(picked!.files.single.path!);
          }
          break;
        case 'defaultSkin':
          await loadSkin(null);
          break;
        case 'playlist':
          owner!.setPanel('playlist', !owner!.playlistVisible);
          break;
        case 'equalizer':
          owner!.setPanel('equalizer', !owner!.eqVisible);
          break;
        case 'hide':
          owner!.setPanel(args['panel'] as String, false);
          break;
        case 'playIndex':
          await owner!.playIndex((args['index'] as num).toInt());
          break;
        case 'remove':
          await owner!.remove((args['index'] as num).toInt());
          break;
        case 'removeIndices':
          await owner!.removeIndices((args['indices'] as List).cast<int>(),
              expectedPaths: (args['paths'] as List?)?.cast<String>());
          break;
        case 'reorder':
          await owner!.reorder(
              (args['old'] as num).toInt(), (args['new'] as num).toInt());
          break;
        case 'clear':
          await owner!.clear();
          break;
        case 'shuffle':
          await owner!.toggleShuffle();
          break;
        case 'repeat':
          await owner!.toggleRepeat();
          break;
        case 'transition':
          final wire = args['mode'];
          if (wire != null &&
              !TransitionMode.values.any((m) => m.wire == wire)) {
            throw ArgumentError('Unknown transition mode');
          }
          final duration = args['durationMs'];
          if (duration != null && duration is! int) {
            throw ArgumentError('Invalid transition duration');
          }
          await owner!.setTransition(
              mode: wire == null ? null : TransitionMode.parse(wire),
              durationMs: duration as int?);
          break;
        case 'scale':
          owner!.setScale((args['value'] as num).toDouble());
          break;
        case 'playlistHeight':
          owner!.setPlaylistHeight((args['value'] as num).toDouble());
          break;
        case 'playlistSize':
          owner!.setPlaylistSize((args['width'] as num).toDouble(),
              (args['height'] as num).toDouble());
          break;
        case 'reportError':
          owner!.reportError(args['message'] as String);
          break;
        case 'eq':
          await owner!.setEqualizer(
              enabled: args['enabled'] as bool?,
              gain: (args['gain'] as num?)?.toDouble(),
              band: (args['band'] as num?)?.toInt(),
              preampDb: (args['preamp'] as num?)?.toDouble(),
              reset: args['reset'] == true);
          break;
        case 'eqPresetApply':
          await owner!.applyEqualizerPreset(args['name'] as String);
          break;
        case 'eqPresetSave':
          await owner!.saveEqualizerPreset(args['name'] as String,
              overwrite: args['overwrite'] == true);
          break;
        case 'eqPresetDelete':
          await owner!.deleteEqualizerPreset(args['name'] as String);
          break;
        case 'dismiss':
          owner!.dismissError();
          break;
        case 'dismissTransitionNotice':
          owner!.dismissTransitionNotice(
              expectedRevision: (args['revision'] as num?)?.toInt());
          break;
        case 'messageDetails':
          await onShowMessage?.call(args['text'] as String);
          break;
        case 'lastTransitionNotice':
          final message = owner!.latestTransitionNotice;
          if (message != null) await onShowMessage?.call(message);
          break;
        case 'lastError':
          final message = owner!.latestError;
          if (message != null) await onShowMessage?.call(message);
          break;
        case 'attach':
          await attachPanels();
          break;
      }
    } catch (e) {
      owner!.reportError(e);
    }
  }

  Future<void> _chooseAddMode(String op) async {
    if (desktop) {
      await menus.popUpContextualMenu(menus.Menu(items: [
        menus.MenuItem(label: 'Hozzáadás módja', disabled: true),
        menus.MenuItem.separator(),
        for (final mode in SourceAddMode.values)
          menus.MenuItem(
              label: mode.label,
              onClick: (_) => command(op, {'addMode': mode.name})),
      ]));
    } else {
      final mode = await onChooseAddMode?.call();
      if (mode != null && !_disposed) {
        await command(op, {'addMode': mode.name});
      }
    }
  }

  Future<void> _pickFiles({required SourceAddMode mode}) async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions:
            PlayerController.extensions.map((e) => e.substring(1)).toList(),
        allowMultiple: true,
        dialogTitle: 'Open local audio');
    if (picked != null) {
      await owner!
          .addFiles(picked.paths.whereType<String>().toList(), mode: mode);
    }
  }

  Future<void> attachPanels() async {
    final main = await windowManager.getBounds();
    frames['main'] = main;
    var y = main.bottom;
    for (final kind in ['equalizer', 'playlist']) {
      final panel = panels[kind];
      if (panel == null ||
          !flag(kind == 'equalizer' ? 'eqVisible' : 'playlistVisible')) {
        continue;
      }
      await panel.invokeMethod('position', {'x': main.left, 'y': y});
      final bounds = await panel.invokeMethod<Map>('bounds');
      if (bounds != null) {
        frames[kind] = _rect(Map<String, dynamic>.from(bounds));
        y = frames[kind]!.bottom;
      }
    }
  }

  /// Shared source actions keep the Open button and player menu consistent.
  menus.Menu buildSourceMenu() => menus.Menu(items: [
        menus.MenuItem(
            label: 'Open audio files...  Ctrl+O',
            onClick: (_) => command('files')),
        menus.MenuItem(
            label: 'Add music folder...', onClick: (_) => command('folder')),
        menus.MenuItem(
            label: 'Stream hozzáadása / Add stream...',
            onClick: (_) => command('stream')),
        menus.MenuItem(
            label: 'Open playlist (M3U / M3U8 / PLS)...',
            onClick: (_) => command('loadPlaylist')),
      ]);

  Future<void> openSourceMenu() async {
    if (!isMain) {
      await command('sources');
      return;
    }
    if (!desktop) {
      await onChooseSource?.call();
      return;
    }
    await menus.popUpContextualMenu(buildSourceMenu());
  }

  /// Menu state comes from the owner broadcast, including auxiliary windows.
  menus.Menu buildMenu() {
    item(String label, String op, [Map<String, dynamic> args = const {}]) =>
        menus.MenuItem(label: label, onClick: (_) => command(op, args));
    return menus.Menu(items: [
      ...buildSourceMenu().items!,
      item('Save playlist (M3U8 / M3U / PLS)...', 'savePlaylist'),
      if (Platform.isWindows) ...[
        item('Vizualizációk — ablak', 'visualization'),
        item('Vizualizációk — presetek és beállítások...',
            'visualizationSettings'),
      ],
      if (data['latestError'] != null)
        item('Last error details...', 'lastError'),
      if (data['latestTransitionNotice'] != null)
        item('Last transition details...', 'lastTransitionNotice'),
      menus.MenuItem.separator(),
      menus.MenuItem.submenu(
          label: 'Transition between tracks',
          submenu: menus.Menu(items: [
            for (final mode in TransitionMode.values)
              menus.MenuItem.checkbox(
                  label: mode.label,
                  toolTip: mode.description,
                  checked: transitionMode == mode,
                  onClick: (_) => command('transition', {'mode': mode.wire})),
            menus.MenuItem.separator(),
            menus.MenuItem.submenu(
                label: 'Transition length',
                submenu: menus.Menu(items: [
                  for (final duration in transitionDurationsMs)
                    menus.MenuItem.checkbox(
                        label: duration == 0
                            ? 'Auto'
                            : '${duration ~/ 1000} seconds',
                        toolTip:
                            duration == 0 ? autoTransitionDescription : null,
                        checked: transitionDurationMs == duration,
                        onClick: (_) =>
                            command('transition', {'durationMs': duration})),
                ])),
          ])),
      menus.MenuItem.separator(),
      item('Load Winamp skin...  Ctrl+K', 'skin'),
      item('Use CrossAmp default skin', 'defaultSkin'),
      menus.MenuItem.separator(),
      menus.MenuItem.checkbox(
          label: 'Equalizer',
          checked: flag('eqVisible'),
          onClick: (_) => command('equalizer')),
      menus.MenuItem.checkbox(
          label: 'Playlist',
          checked: flag('playlistVisible'),
          onClick: (_) => command('playlist')),
      item('Attach panels', 'attach'),
      item(scale == 1 ? 'Double size (2x)' : 'Original size (1x)', 'scale',
          {'value': scale == 1 ? 2 : 1}),
      menus.MenuItem.separator(),
      menus.MenuItem(label: 'Exit CrossAmp', onClick: (_) => closeAll()),
    ]);
  }

  Future<void> openMenu() async {
    if (!isMain && desktop) {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('command', {'op': 'menu'});
      return;
    }
    if (!desktop) return;
    await menus.popUpContextualMenu(buildMenu());
  }

  Future<Uint8List> capture() async {
    final boundary =
        captureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> close() async {
    if (isMain) {
      await closeAll();
    } else {
      await command('hide', {'panel': kind});
    }
  }

  Future<void> closeAll({void Function(String)? trace}) async {
    if (!isMain) {
      await WindowController.fromWindowId(rootId)
          .invokeMethod('command', {'op': 'exit'});
      return;
    }
    if (_closing) return;
    _closing = true;
    trace?.call('start');
    // Closing a child through its Dart channel can wait forever if that engine
    // never started. The main native event loop owns process shutdown, so it
    // must not depend on acknowledgements from auxiliary engines.
    // Stop is queued after startup and pending setting changes. Capture the
    // persisted state only after those commands have committed.
    try {
      await owner!
          .stop()
          .then((_) => owner!.save())
          .timeout(const Duration(seconds: 2), onTimeout: () {});
      trace?.call('savedAndStopped');
      await visualizations?.close().timeout(const Duration(seconds: 3));
    } catch (error) {
      trace?.call('saveOrCloseFailed: $error');
    } finally {
      if (desktop && Platform.isWindows) {
        await const MethodChannel('crossamp/lifecycle')
            .invokeMethod('shutdown');
      } else if (desktop) {
        await windowManager.destroy();
      }
    }
    trace?.call('nativeReturned');
  }

  @override
  void dispose() {
    _disposed = true;
    visualizations?.dispose();
    _playlistResizeTicket++;
    _playlistResizeOrigin = null;
    _moveTimer?.cancel();
    _resizeTimer?.cancel();
    _skinErrorTimer?.cancel();
    owner?.removeListener(_ownerChanged);
    if (desktop) windowManager.removeListener(this);
    super.dispose();
  }
}
