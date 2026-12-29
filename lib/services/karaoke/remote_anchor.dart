// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:math' as math;

/// One display's clock mapping. Owner and display epochs are never compared:
/// only the display's request/receipt interval maps an owner-projected position.
class RemoteAnchorClock {
  RemoteAnchorClock({int Function()? monotonicMs})
      : _now = monotonicMs ?? (Stopwatch()..start()).milliseconds;

  final int Function() _now;
  Map<String, dynamic>? _sample;
  Map<String, dynamic> _context = const {};
  String? _displayPath;
  int _rootSequence = -1, _sequence = 0, _epoch = 0;
  int _received = 0, _deadline = 0;
  bool _expired = true;

  int get now => _now();
  int get epoch => _epoch;

  /// Full state carries identities and transport changes, never a new timing
  /// sample. In particular an ordinary 250 ms broadcast cannot renew a lease.
  void updateState(Map<String, dynamic> source, String? displayPath) {
    if (_displayPath != displayPath) {
      _displayPath = displayPath;
      _sequence++;
    }
    final timeline = _map(source['timeline']);
    final rootSequence = (timeline['sequence'] as num?)?.toInt() ?? -1;
    if (rootSequence < _rootSequence) return;
    _rootSequence = rootSequence;
    final context = _sourceContext(source);
    if (!_sameContext(_context, context)) {
      _context = context;
      invalidate();
    }
  }

  void invalidate() {
    _sample = null;
    _expired = true;
    _epoch++;
    _sequence++;
  }

  bool accept(Map<String, dynamic> source,
      {required int sentMs,
      required int receivedMs,
      required int requestEpoch}) {
    if (requestEpoch != _epoch) return false;
    final roundTrip = receivedMs - sentMs;
    if (roundTrip < 0 || roundTrip > 100) {
      invalidate();
      return false;
    }
    final timeline = _map(source['timeline']);
    final rootSequence = (timeline['sequence'] as num?)?.toInt() ?? -1;
    if (rootSequence < _rootSequence) return false;
    _rootSequence = rootSequence;
    final context = _sourceContext(source);
    if (!_sameContext(_context, context)) {
      _context = context;
      _epoch++;
    }
    // The owner supplies its remaining native-sample lifetime. Conservatively
    // allow the entire measured round trip for unknown response transit time.
    final remaining =
        (_number(timeline['freshForMs']).floor() - roundTrip).clamp(0, 250);
    final advancing = context['advancing'] == true;
    final valid = context['valid'] == true && remaining > 0;
    final rate = (timeline['rate'] as num?)?.toDouble() ?? 1.0;
    _sample = {
      ...timeline,
      'path': context['path'],
      'active': context['active'],
      'positionMs': _number(timeline['positionMs']) +
          (advancing ? roundTrip * rate / 2 : 0),
      'uncertaintyMs': _number(timeline['uncertaintyMs']) +
          roundTrip * math.max(1.0, rate) / 2,
      'valid': valid,
      'advancing': valid && advancing,
    };
    _received = receivedMs;
    _deadline = receivedMs + remaining;
    _expired = !valid;
    _sequence++;
    return true;
  }

  Map<String, dynamic> toJson() {
    final sample = _sample;
    final current = now;
    final fresh = sample != null && current < _deadline;
    if (!fresh && !_expired) {
      _expired = true;
      _sequence++;
    }
    final valid = fresh &&
        sample['valid'] == true &&
        sample['active'] == true &&
        sample['path'] == _displayPath;
    final advancing = valid && sample['advancing'] == true;
    final rate = (sample?['rate'] as num?)?.toDouble() ?? 1.0;
    final end = _number(sample?['loopEndMs']);
    final position = _number(sample?['positionMs']) +
        (advancing ? math.max(0, current - _received) * rate : 0);
    return {
      ...?sample,
      'sequence': _sequence,
      'generation': sample?['generation'] ?? _context['generation'] ?? -1,
      'status': sample?['status'] ?? _context['status'] ?? 'stopped',
      'positionMs': end > 0 ? math.min(position, end - 0.001) : position,
      'valid': valid,
      'advancing': advancing,
      'freshForMs': fresh ? math.max(0, _deadline - current) : 0,
    };
  }

  static Map<String, dynamic> _sourceContext(Map<String, dynamic> source) {
    final timeline = _map(source['timeline']);
    return {
      'path': source['path'],
      'active': source['active'] == true,
      'generation': timeline['generation'],
      'status': timeline['status'],
      'valid': timeline['valid'] == true,
      'advancing': timeline['advancing'] == true,
    };
  }

  static bool _sameContext(Map<String, dynamic> a, Map<String, dynamic> b) =>
      b.keys.every((key) => a[key] == b[key]);
  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : const {};
  static double _number(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : 0;
}

/// Bounded Windows IPC transport. There is at most one unresolved request per
/// display, including after a timeout; no request ever polls native playback.
class RemoteKaraokeAnchor {
  RemoteKaraokeAnchor({
    required this.request,
    required this.onChanged,
    int Function()? monotonicMs,
  }) : clock = RemoteAnchorClock(monotonicMs: monotonicMs);

  final Future<Map<String, dynamic>> Function() request;
  final void Function(Map<String, dynamic>) onChanged;
  final RemoteAnchorClock clock;
  Timer? _timer, _deadlineTimer, _timeoutTimer;
  bool _enabled = false, _pending = false, _disposed = false;

  void setEnabled(bool enabled) {
    if (_disposed || enabled == _enabled) return;
    _enabled = enabled;
    _timer?.cancel();
    if (enabled) {
      _timer = Timer.periodic(
          const Duration(milliseconds: 50), (_) => unawaited(pollNow()));
      unawaited(pollNow());
    } else {
      _deadlineTimer?.cancel();
      _timeoutTimer?.cancel();
      clock.invalidate();
      onChanged(clock.toJson());
    }
  }

  void updateState(Map<String, dynamic> source, String? displayPath) {
    final previousEpoch = clock.epoch;
    clock.updateState(source, displayPath);
    if (_enabled) _scheduleDeadline(clock.toJson());
    if (_enabled && previousEpoch != clock.epoch) unawaited(pollNow());
  }

  Future<void> pollNow() async {
    if (_disposed || !_enabled || _pending) return;
    _pending = true;
    final sent = clock.now;
    final epoch = clock.epoch;
    _timeoutTimer = Timer(const Duration(milliseconds: 101), () {
      if (_disposed || !_enabled || epoch != clock.epoch) return;
      clock.invalidate();
      onChanged(clock.toJson());
    });
    try {
      final response = await request();
      if (_disposed || !_enabled) return;
      if (clock.accept(response,
          sentMs: sent, receivedMs: clock.now, requestEpoch: epoch)) {
        final anchor = clock.toJson();
        onChanged(anchor);
        _scheduleDeadline(anchor);
      } else if (clock.epoch != epoch) {
        onChanged(clock.toJson());
      }
    } catch (_) {
      if (!_disposed && _enabled && epoch == clock.epoch) {
        clock.invalidate();
        onChanged(clock.toJson());
      }
    } finally {
      _timeoutTimer?.cancel();
      _timeoutTimer = null;
      _pending = false;
    }
  }

  void _scheduleDeadline(Map<String, dynamic> anchor) {
    _deadlineTimer?.cancel();
    final remaining = (anchor['freshForMs'] as num).toInt();
    if (anchor['valid'] == true && remaining > 0) {
      _deadlineTimer = Timer(Duration(milliseconds: remaining), () {
        if (!_disposed && _enabled) onChanged(clock.toJson());
      });
    }
  }

  void dispose() {
    _disposed = true;
    _enabled = false;
    _timer?.cancel();
    _deadlineTimer?.cancel();
    _timeoutTimer?.cancel();
    clock.invalidate();
  }
}

extension on Stopwatch {
  int milliseconds() => elapsedMilliseconds;
}
