import 'dart:io';
import 'package:flutter/services.dart';
import 'player_controller.dart';

/// One platform session delegates commands to the same persisted Dart queue.
class AndroidRuntime {
  static const channel = MethodChannel('crossamp/android');
  static final List<Map<String, dynamic>> assetReceipts = [];
  static Future<void> initialize() => channel.invokeMethod<void>('initialize');
  static Future<Map<String, dynamic>?> pick(String kind) async {
    final value = await channel.invokeMethod<Map>('pick', {'kind': kind});
    if (value == null) return null;
    final result = Map<String, dynamic>.from(value);
    for (final item in result['files'] as List? ?? const []) {
      final receipt = Map<String, dynamic>.from(item as Map);
      if (RegExp(r'\.(wsz|milk|png|jpe?g)$', caseSensitive: false)
          .hasMatch(receipt['name'] as String? ?? '')) {
        assetReceipts.add({
          'name': receipt['name'],
          'sha256': receipt['sha256'],
          'bytes': receipt['bytes']
        });
      }
    }
    if (assetReceipts.length > 128) {
      assetReceipts.removeRange(0, assetReceipts.length - 128);
    }
    return result;
  }

  static List<String> paths(Map<String, dynamic>? selection) =>
      (selection?['files'] as List? ?? const [])
          .map((file) => (file as Map)['path'] as String)
          .toList();

  static Future<void> update(Playback playback) =>
      channel.invokeMethod<void>('playback', playback.toJson());

  static void bind(
      Future<void> Function(String, Map<String, dynamic>) command) {
    channel.setMethodCallHandler((call) async {
      if (call.method != 'mediaCommand') return;
      final values = Map<String, dynamic>.from(call.arguments as Map);
      await command(values['op'] as String,
          Map<String, dynamic>.from(values['args'] as Map? ?? {}));
    });
  }
}

/// Focus is granted before any user-driven command can start native audio.
class AndroidAudioBackend extends NativeAudioBackend {
  Future<Playback> _withFocus(Future<Playback> Function() action) async {
    await AndroidRuntime.channel.invokeMethod<void>('preparePlayback');
    try {
      final result = await action();
      if (result.status != 'playing') {
        await AndroidRuntime.update(result);
      }
      return result;
    } catch (_) {
      await AndroidRuntime.channel.invokeMethod<void>('releaseFocus');
      await AndroidRuntime.update(const Playback());
      rethrow;
    }
  }

  @override
  Future<Playback> play() => _withFocus(super.play);
  @override
  Future<Playback> next() => _withFocus(super.next);
  @override
  Future<Playback> previous() => _withFocus(super.previous);
}

bool get androidHost => Platform.isAndroid;
