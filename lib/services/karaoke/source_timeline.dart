// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

/// Maps request/response samples onto one Dart monotonic clock. Native and Dart
/// epochs are never subtracted. This estimates source presentation, not speakers.
class SourceTimeline {
  SourceTimeline({int Function()? monotonicMs})
      : _now = monotonicMs ?? (Stopwatch()..start()).elapsedMillisecondsGetter;

  final int Function() _now;
  int _sequence = 0, _generation = -1, _received = 0, _sampled = 0;
  int _position = 0, _duration = 0;
  double _uncertainty = 0;
  double _rate = 1;
  int _loopEndMs = 0;
  bool _valid = false, _advancing = false;
  String _status = 'stopped';

  int get now => _now();
  void invalidate() {
    _valid = false;
    _advancing = false;
    _sequence++;
  }

  void accept(
      {required int sentMs,
      required int receivedMs,
      required int generation,
      required int positionMs,
      required int durationMs,
      required String status,
      required bool advancing,
      required int nativeUncertaintyMs,
      int tempoPercent = 100,
      int loopEndMs = 0,
      bool hasError = false}) {
    final roundTrip = (receivedMs - sentMs).clamp(0, 60000);
    _received = receivedMs;
    _sampled = receivedMs - roundTrip ~/ 2;
    _position = positionMs;
    _duration = durationMs;
    _generation = generation;
    _status = status;
    _rate = tempoPercent / 100;
    _loopEndMs = loopEndMs;
    _uncertainty =
        (nativeUncertaintyMs + roundTrip / 2) * (_rate > 1 ? _rate : 1);
    _valid = !hasError &&
        roundTrip <= 100 &&
        (status == 'playing' || status == 'paused');
    _advancing = _valid && status == 'playing' && advancing;
    _sequence++;
  }

  Map<String, dynamic> toJson() {
    final nowMs = _now();
    final fresh = _status == 'paused' || nowMs - _received <= 250;
    var position = _position.toDouble();
    if (_advancing && fresh) position += (nowMs - _sampled) * _rate;
    if (_loopEndMs > 0) position = position.clamp(0, _loopEndMs - 0.001);
    if (_duration > 0) position = position.clamp(0, _duration.toDouble());
    return {
      'sequence': _sequence,
      'generation': _generation,
      'positionMs': position,
      'rate': _rate,
      'loopEndMs': _loopEndMs,
      'status': _status,
      'advancing': _advancing && fresh,
      'valid': _valid && fresh,
      'uncertaintyMs': _uncertainty,
      'freshForMs':
          _status == 'paused' ? 250 : (250 - (nowMs - _received)).clamp(0, 250),
    };
  }
}

extension on Stopwatch {
  int elapsedMillisecondsGetter() => elapsedMilliseconds;
}
