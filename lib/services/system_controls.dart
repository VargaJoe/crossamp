import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum SystemPlatform { windows, android, other }

/// Platform callbacks enter the same session command lane as the visible UI.
/// Windows timers are session scoped; Android owns its background deadline.
class SystemControls extends ChangeNotifier {
  SystemControls(
      {required this.storage,
      required this.command,
      MethodChannel? channel,
      SystemPlatform? platform})
      : channel = channel ?? const MethodChannel('crossamp/system'),
        platform = platform ??
            (Platform.isWindows
                ? SystemPlatform.windows
                : Platform.isAndroid
                    ? SystemPlatform.android
                    : SystemPlatform.other);

  final File storage;
  final Future<void> Function(String, Map<String, dynamic>) command;
  final MethodChannel channel;
  final SystemPlatform platform;
  bool requestedHotkeys = true, hotkeys = false, available = false;
  List<String> hotkeyErrors = [];
  DateTime? sleepDeadline;
  String? message;
  Timer? _sleepTimer;
  int _timerTicket = 0;
  bool _disposed = false;
  Future<void> _writes = Future.value();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    if (platform == SystemPlatform.other) return;
    try {
      if (await storage.exists()) {
        final saved = jsonDecode(await storage.readAsString()) as Map;
        requestedHotkeys = saved['hotkeys'] != false;
      }
    } catch (error) {
      message = 'Could not read system preferences: $error';
    }
    channel.setMethodCallHandler((call) async {
      if (call.method != 'command' || _disposed) return;
      final values = Map<String, dynamic>.from(call.arguments as Map);
      final op = values['op'] as String;
      await command(op == 'quit' ? 'exit' : op, {
        ...Map<String, dynamic>.from(values['args'] as Map? ?? {}),
        'system': true
      });
    });
    try {
      final state = await channel.invokeMapMethod<String, dynamic>(
          'initialize', {'hotkeys': requestedHotkeys});
      available = true;
      _read(state ?? {});
    } catch (error) {
      message = 'System controls are unavailable: $error';
    }
    _notify();
  }

  void _read(Map<String, dynamic> state) {
    hotkeys = state['hotkeys'] == true;
    hotkeyErrors = (state['hotkeyErrors'] as List? ?? []).cast<String>();
    if (platform == SystemPlatform.android) {
      final epoch = state['deadlineEpochMs'] as num?;
      final remaining = state['remainingMs'] as num?;
      sleepDeadline = epoch == null
          ? null
          : remaining == null
              ? DateTime.fromMillisecondsSinceEpoch(epoch.toInt())
              : DateTime.now().add(Duration(milliseconds: remaining.toInt()));
    }
  }

  Future<void> configureHotkeys(bool enabled) async {
    final result = await channel
        .invokeMapMethod<String, dynamic>('configure', {'hotkeys': enabled});
    requestedHotkeys = enabled;
    _read(result ?? {});
    _notify();
    // Serialize atomic preference replacement independently of transport.
    final payload = jsonEncode({'hotkeys': enabled});
    final write = _writes.catchError((Object _) {}).then((_) async {
      await storage.parent.create(recursive: true);
      final temp = File('${storage.path}.tmp');
      await temp.writeAsString(payload, flush: true);
      await temp.rename(storage.path);
    });
    _writes = write;
    await write;
  }

  Future<void> hideToTray() => channel.invokeMethod<void>('hide');
  Future<void> show() => channel.invokeMethod<void>('show');

  Future<Map<String, dynamic>> androidOutputs() async =>
      await channel.invokeMapMethod<String, dynamic>('outputs') ?? {};
  Future<void> chooseAndroidOutput() async {
    final result =
        await channel.invokeMapMethod<String, dynamic>('chooseOutput');
    message = result?['message'] as String?;
    _notify();
  }

  Future<void> setSleepTimer(Duration duration) async {
    if (duration <= Duration.zero || duration > const Duration(hours: 24)) {
      throw ArgumentError('Choose a timer between 1 second and 24 hours.');
    }
    final ticket = ++_timerTicket;
    _sleepTimer?.cancel();
    if (platform == SystemPlatform.android) {
      final state = await channel.invokeMapMethod<String, dynamic>(
          'setSleepTimer', {'durationMs': duration.inMilliseconds});
      if (!_disposed && ticket == _timerTicket) _read(state ?? {});
    } else {
      sleepDeadline = DateTime.now().add(duration);
      _sleepTimer = Timer(duration, () {
        if (_disposed || ticket != _timerTicket) return;
        sleepDeadline = null;
        _notify();
        unawaited(command('stop', {}).catchError((Object error) {
          message = 'Sleep timer could not stop playback: $error';
          _notify();
        }));
      });
    }
    _notify();
  }

  Future<void> cancelSleepTimer() async {
    ++_timerTicket;
    _sleepTimer?.cancel();
    if (platform == SystemPlatform.android) {
      await channel.invokeMethod<void>('cancelSleepTimer');
    }
    sleepDeadline = null;
    _notify();
  }

  Future<void> refreshTimer() async {
    if (platform != SystemPlatform.android || _disposed) return;
    _read(await channel.invokeMapMethod<String, dynamic>('sleepState') ?? {});
    _notify();
  }

  Future<void> close() async {
    await cancelSleepTimer();
    if (available) await channel.invokeMethod<void>('dispose');
    await _writes;
  }

  @override
  void dispose() {
    _disposed = true;
    ++_timerTicket;
    _sleepTimer?.cancel();
    channel.setMethodCallHandler(null);
    super.dispose();
  }
}
