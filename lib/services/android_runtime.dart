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

/// The native owner and platform focus must agree before a start is published.
class AndroidAudioBackend
    implements AudioBackend, BalanceAudioBackend, RemoteSourceAudioBackend {
  AndroidAudioBackend(
      {NativeAudioBackend? nativeBackend,
      MethodChannel channel = AndroidRuntime.channel})
      : _native = nativeBackend ?? NativeAudioBackend(),
        _channel = channel;

  // Injecting the transport lets regressions exercise this same start/cleanup
  // path without opening a test machine's real audio device.
  final NativeAudioBackend _native;
  final MethodChannel _channel;

  @override
  bool get supportsRemoteSources => false;
  @override
  String get remoteSourceUnavailableReason =>
      'HTTP media and live streams are unavailable in this Android release. '
      'Open local audio files or a music folder instead. Remote playlist entries '
      'are kept for use on Windows and skipped by Android playback.';

  bool _remote(String path) {
    if (path.startsWith('crossamp-entry:')) {
      final separator = path.indexOf(':', 'crossamp-entry:'.length);
      if (separator >= 0) path = path.substring(separator + 1);
    }
    return path.startsWith('crossamp-http:') ||
        path.startsWith('crossamp-live:');
  }

  void _requireLocal(String path) {
    if (_remote(path)) throw UnsupportedError(remoteSourceUnavailableReason);
  }

  Future<Playback> _finish(int permit, Playback actual) async {
    final accepted = await _channel.invokeMethod<bool>('finishPlayback', {
          'permit': permit,
          'playback': actual.toJson(),
        }) ??
        false;
    if (accepted) return actual;
    // Focus/noisy loss can pause before a pending native start reaches Play.
    // Pause again after that start has completed, then return the owner state.
    final paused = await _native.pause();
    await _channel.invokeMethod<void>('playback', paused.toJson());
    return paused;
  }

  Future<Playback> _withFocus(Future<Playback> Function() action) async {
    final permit = await _channel.invokeMethod<int>('preparePlayback');
    if (permit == null) {
      throw PlatformException(
          code: 'audio_focus', message: 'Android did not grant audio focus');
    }
    try {
      return await _finish(permit, await action());
    } catch (error, stack) {
      try {
        Playback actual;
        try {
          actual = await _native.snapshot();
        } catch (_) {
          // An unreadable snapshot is not evidence that playback stopped.
          actual = await _native.pause();
        }
        await _finish(permit, actual);
      } catch (_) {
        // If the owner cannot confirm pause either, keep its focus/foreground
        // permit until a successful idle command or another start settles it.
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<Playback> _idle(Future<Playback> Function() action) async {
    final actual = await action();
    await _channel.invokeMethod<void>('cancelPlayback', actual.toJson());
    return actual;
  }

  @override
  Future<Playback> load(String path) async {
    _requireLocal(path);
    return _native.load(path);
  }

  @override
  Future<Playback> play() => _withFocus(() async {
        // Focus denial must still stop before touching the native bridge.
        _requireLocal((await _native.snapshot()).path);
        return _native.play();
      });

  @override
  Future<Playback> next() => _withFocus(_native.next);
  @override
  Future<Playback> previous() => _withFocus(_native.previous);
  @override
  Future<Playback> pause() => _idle(_native.pause);
  @override
  Future<Playback> stop() => _idle(_native.stop);
  @override
  Future<Playback> seek(int ms) => _native.seek(ms);
  @override
  Future<Playback> volume(double value) => _native.volume(value);
  @override
  Future<Playback> balance(double value) => _native.balance(value);
  @override
  Future<Playback> snapshot() => _native.snapshot();
  @override
  Future<Playback> queue(List<String> paths, bool shuffle, bool repeat) =>
      _native.queue(
          paths.where((path) => !_remote(path)).toList(), shuffle, repeat);
  @override
  Future<Playback> equalizer(bool enabled, double preamp, List<double> bands) =>
      _native.equalizer(enabled, preamp, bands);
  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) =>
      _native.transition(mode, durationMs);
  @override
  Future<List<TrackMetadataProbe>> probe(List<String> paths) =>
      _native.probe(paths);
}

bool get androidHost => Platform.isAndroid;
