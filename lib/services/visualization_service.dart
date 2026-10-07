import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'visualization_library.dart';

class VisualizationService extends ChangeNotifier {
  VisualizationService(
      {required this.storage,
      required this.library,
      MethodChannel channel = const MethodChannel('crossamp/visualizations')})
      : _channel = channel;
  final File storage;
  final VisualizationLibrary library;
  void Function(Object)? onError;
  Future<void> Function()? beforeOpen;
  final MethodChannel _channel;
  final Random _random = Random();
  List<VisualizationPreset> presets = [];
  final Set<String> favorites = {};
  String selected = '';
  int fps = 30, interval = 30, width = 800, height = 600;
  bool random = false, locked = false, favoritesOnly = false, opened = false;
  bool _polling = false, _disposed = false, _suspended = false;
  int _generation = 0;
  String? error;
  String _lastNativeError = '';
  Map<String, dynamic> state = {};
  Timer? _timer;
  DateTime _switched = DateTime.now();
  Future<void> _pending = Future<void>.value(), _writes = Future<void>.value();
  VisualizationPreset? get current =>
      presets.where((v) => v.id == selected).firstOrNull;
  List<VisualizationPreset> get choices => favoritesOnly
      ? presets.where((v) => favorites.contains(v.id)).toList()
      : presets;
  Future<void> initialize() async {
    presets = (await library.bundledPresets())
        .where((v) => v.warning == null)
        .toList();
    try {
      if (await storage.exists()) {
        if (await storage.length() > 1048576) {
          throw const FormatException('Túl nagy vizualizáció-beállításfájl.');
        }
        final data =
            jsonDecode(await storage.readAsString()) as Map<String, dynamic>;
        for (final value in (data['imports'] as List? ?? []).take(512)) {
          final preset = VisualizationPreset.fromJson(
              Map<String, dynamic>.from(value as Map));
          if (VisualizationLibrary.ownsPath(library.root, preset.path) &&
              !presets.any((v) => v.id == preset.id)) {
            presets.add(preset);
          }
        }
        favorites.addAll(
            (data['favorites'] as List? ?? []).whereType<String>().take(512));
        selected = data['selected'] as String? ?? '';
        fps = [15, 30, 60].contains(data['fps']) ? data['fps'] as int : 30;
        interval = [10, 30, 60, 120, 300].contains(data['interval'])
            ? data['interval'] as int
            : 30;
        random = data['random'] == true;
        locked = data['locked'] == true;
        favoritesOnly = data['favoritesOnly'] == true;
        width = (data['width'] as num? ?? 800).toInt().clamp(275, 4096);
        height = (data['height'] as num? ?? 600).toInt().clamp(160, 4096);
      }
    } catch (e) {
      error = 'A mentett vizualizáció-beállítások nem olvashatók: $e';
    }
    if (current == null && presets.isNotEmpty) selected = presets.first.id;
    _timer = Timer.periodic(
        const Duration(milliseconds: 250), (_) => unawaited(poll()));
    notifyListeners();
  }

  void showError(Object value) {
    if (!_disposed && error != '$value') onError?.call(value);
    error = '$value';
    if (!_disposed) notifyListeners();
  }

  Future<void> _serial(Future<void> Function() action) {
    final result = _pending.then((_) async {
      if (!_disposed) await action();
    });
    _pending = result.catchError((Object e) {
      showError(e);
    });
    return result;
  }

  Future<void> command(int op, {int a = 0, int b = 0, String path = ''}) =>
      _channel.invokeMethod<void>(
          'command', {'op': op, 'a': a, 'b': b, 'path': path});
  Future<void> open() {
    final generation = ++_generation;
    return _serial(() async {
      if (generation != _generation) return;
      await beforeOpen?.call();
      if (_disposed || generation != _generation) return;
      await _channel.invokeMethod<void>('open');
      if (_disposed || generation != _generation) return;
      opened = true;
      error = null;
      await command(3, a: width, b: height);
      if (_disposed || generation != _generation) return;
      await command(5, a: fps);
      if (_disposed || generation != _generation) return;
      if (current != null) await command(1, path: current!.path);
      if (_disposed || generation != _generation) return;
      await command(4, a: _suspended ? 0 : 1);
      _switched = DateTime.now();
      if (!_disposed) notifyListeners();
    });
  }

  Future<void> close() async {
    ++_generation;
    opened = false;
    try {
      await _channel.invokeMethod<void>('close');
      await save();
    } catch (e) {
      showError(e);
      rethrow;
    } finally {
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> select(String id) => _serial(() async {
        final preset = presets.where((v) => v.id == id).firstOrNull;
        if (preset == null) return;
        if (opened) await command(1, path: preset.path);
        selected = id;
        _switched = DateTime.now();
        error = preset.warning;
        await save();
        if (!_disposed) notifyListeners();
      });
  Future<void> next([bool previous = false]) async {
    final values = choices;
    if (values.isEmpty) {
      showError('Nincs preset a kiválasztott listában.');
      return;
    }
    final index = values.indexWhere((v) => v.id == selected);
    await select(values[index < 0
            ? (previous ? values.length - 1 : 0)
            : (index + (previous ? -1 : 1) + values.length) % values.length]
        .id);
  }

  Future<void> randomPreset() async {
    final values = choices.where((v) => v.id != selected).toList();
    if (values.isNotEmpty) {
      await select(values[_random.nextInt(values.length)].id);
    }
  }

  Future<void> favorite() async {
    if (favorites.contains(selected)) {
      favorites.remove(selected);
    } else {
      favorites.add(selected);
    }
    await save();
    if (!_disposed) notifyListeners();
  }

  Future<void> settings(
          {int? frameRate,
          int? seconds,
          bool? shuffle,
          bool? pin,
          bool? onlyFavorites}) =>
      _serial(() async {
        if (frameRate != null && [15, 30, 60].contains(frameRate)) {
          fps = frameRate;
          if (opened) await command(5, a: fps);
        }
        if (seconds != null && [10, 30, 60, 120, 300].contains(seconds)) {
          interval = seconds;
        }
        if (shuffle != null) random = shuffle;
        if (pin != null) locked = pin;
        if (onlyFavorites != null) favoritesOnly = onlyFavorites;
        _switched = DateTime.now();
        await save();
        if (!_disposed) notifyListeners();
      });
  Future<void> importFiles(List<String> paths) => _serial(() async {
        await _import(await library.importFiles(paths));
      });
  Future<void> importFolder(String path) => _serial(() async {
        await _import(await library.importFolder(path));
      });
  Future<void> _import(VisualizationImport result) async {
    for (final preset in result.presets) {
      if (presets.length >= 512) break;
      if (!presets.any((v) => v.id == preset.id)) presets.add(preset);
    }
    error = result.warnings.isEmpty ? null : result.warnings.join('\n');
    await save();
    if (!_disposed) notifyListeners();
  }

  Future<void> suspend(bool value) async {
    if (_suspended == value) return;
    _suspended = value;
    if (opened && state['running'] != false) {
      try {
        await command(4, a: value ? 0 : 1);
      } catch (e) {
        showError(e);
      }
    }
  }

  Future<void> poll() async {
    if (_disposed || _polling || !opened) return;
    _polling = true;
    final generation = _generation;
    try {
      final snapshot = Map<String, dynamic>.from(
          await _channel.invokeMethod<Map>('state') ?? {});
      if (_disposed || !opened || generation != _generation) return;
      state = snapshot;
      final nativeError = state['error'] as String? ?? '';
      if (nativeError.isNotEmpty) {
        showError(nativeError);
      } else if (error == _lastNativeError) {
        error = current?.warning;
      }
      _lastNativeError = nativeError;
      if (state['running'] == false) {
        ++_generation;
        opened = false;
        await _channel.invokeMethod<void>('close');
        await save();
      }
      if (state['outerWidth'] is int &&
          state['embedded'] != true &&
          state['fullscreen'] != true &&
          state['visible'] == true) {
        width = (state['outerWidth'] as int).clamp(320, 4096);
        height = (state['outerHeight'] as int).clamp(240, 4096);
      }
      switch (state['event']) {
        case 1:
          await next();
          break;
        case 2:
          await next(true);
          break;
        case 3:
          await randomPreset();
          break;
        case 4:
          await settings(pin: !locked);
          break;
        case 5:
          await favorite();
          break;
      }
      if (opened &&
          !_suspended &&
          random &&
          !locked &&
          state['visible'] == true &&
          state['audioActive'] == true &&
          DateTime.now().difference(_switched).inSeconds >= interval) {
        await randomPreset();
      }
      if (!_disposed) notifyListeners();
    } catch (e) {
      showError(e);
    } finally {
      _polling = false;
    }
  }

  Future<void> save() {
    final text = jsonEncode({
      'selected': selected,
      'fps': fps,
      'interval': interval,
      'random': random,
      'locked': locked,
      'favoritesOnly': favoritesOnly,
      'favorites': favorites.toList(),
      'width': width,
      'height': height,
      'imports':
          presets.where((v) => !v.bundled).map((v) => v.toJson()).toList()
    });
    _writes = _writes.catchError((Object _) {}).then((_) async {
      await storage.parent.create(recursive: true);
      final temp = File('${storage.path}.tmp');
      await temp.writeAsString(text, flush: true);
      await temp.rename(storage.path);
    });
    return _writes;
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _timer?.cancel();
    super.dispose();
  }
}
