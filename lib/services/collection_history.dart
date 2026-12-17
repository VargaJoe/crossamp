// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:math' as math;

/// A confirmed playback event. Queue identity is separate from library identity:
/// Android materialization paths must never become collection track IDs.
class CollectionListeningRecord {
  const CollectionListeningRecord({
    required this.trackId,
    required this.occurrenceId,
    required this.outcome,
    required this.startedAt,
    required this.endedAt,
    required this.listenedMs,
  });

  final String trackId, occurrenceId, outcome;
  final DateTime startedAt, endedAt;
  final int listenedMs;
}

class CollectionPlaybackObservation {
  const CollectionPlaybackObservation({
    required this.trackId,
    required this.occurrenceId,
    required this.status,
    required this.positionMs,
    required this.durationMs,
    this.hasError = false,
  });

  final String? trackId, occurrenceId;
  final String status;
  final int positionMs, durationMs;
  final bool hasError;
}

/// Tracks actual playing intervals, independently of scanning and queue edits.
/// Position is only evidence of progress; seeking never adds skipped audio time.
class CollectionHistoryRecorder {
  CollectionHistoryRecorder({
    required void Function(CollectionListeningRecord) onRecord,
    DateTime Function()? clock,
    int Function()? monotonicMs,
  })  : _onRecord = onRecord,
        _clock = clock ?? DateTime.now,
        _monotonicMs = monotonicMs ?? (Stopwatch()..start()).elapsedMs;

  final void Function(CollectionListeningRecord) _onRecord;
  final DateTime Function() _clock;
  final int Function() _monotonicMs;
  CollectionPlaybackObservation? _previous;
  CollectionPlaybackObservation? _active;
  DateTime? _startedAt, _lastStart;
  int? _lastTick;
  int _listenedMs = 0;
  bool _suspended = false;
  bool get isRecording => _active != null;

  /// Freeze accounting while the backend performs a seek/reopen. The caller
  /// first observes a fresh snapshot, then observes the seek result with seek.
  void suspendAccounting() => _suspended = true;

  /// Called only after the owner confirmed an actual device-departure pause.
  /// It closes this listening interval without counting network transfer time.
  void deviceDeparture() {
    if (_active != null && _previous?.status != 'playing') {
      _finish('deviceDeparture', _clock().toUtc());
    }
  }

  void observe(CollectionPlaybackObservation next,
      {String? departure, bool seek = false, bool restart = false}) {
    final tick = _monotonicMs();
    final now = _clock().toUtc();
    final previous = _previous;
    final same = previous != null &&
        previous.trackId == next.trackId &&
        previous.occurrenceId == next.occurrenceId;
    final elapsed = math.max(0, tick - (_lastTick ?? tick));
    // A same-entry repeat has no new queue ID. A substantial backward wrap near
    // the end is its observable boundary; deliberate seeks are excluded.
    final repeated = !seek &&
        !restart &&
        same &&
        previous.status == 'playing' &&
        next.status == 'playing' &&
        previous.durationMs > 0 &&
        previous.positionMs - next.positionMs > 250 &&
        previous.durationMs - previous.positionMs <=
            math.max(1500, elapsed + 5000);

    if (_active != null &&
        previous != null &&
        previous.status == 'playing' &&
        !_suspended &&
        !seek) {
      var audible = elapsed;
      if (same &&
          !restart &&
          !repeated &&
          next.status != 'stopped' &&
          next.positionMs >= previous.positionMs) {
        // Frozen transport/buffering positions do not manufacture listening.
        audible = math.min(audible, next.positionMs - previous.positionMs);
      } else if (previous.durationMs > 0) {
        audible = math.min(
            audible, math.max(0, previous.durationMs - previous.positionMs));
      }
      _listenedMs += audible;
    }

    if (_active != null) {
      String? outcome;
      if (next.hasError) {
        outcome = 'error';
      } else if (!same || restart || repeated) {
        outcome = departure ??
            (repeated || previous?.status == 'playing'
                ? 'completed'
                : 'changed');
      } else if (next.status == 'ended') {
        outcome = seek ? 'changed' : (departure ?? 'completed');
      } else if (next.status == 'stopped') {
        outcome = departure ?? 'stopped';
      }
      if (outcome != null) _finish(outcome, now);
    }

    if (_active == null &&
        next.trackId?.isNotEmpty == true &&
        next.occurrenceId?.isNotEmpty == true &&
        next.status == 'playing' &&
        !next.hasError) {
      _active = next;
      // Distinguish two starts of the same queue entry even when the wall clock
      // has millisecond precision or moves backwards.
      _startedAt = _lastStart != null && !now.isAfter(_lastStart!)
          ? _lastStart!.add(const Duration(microseconds: 1))
          : now;
      _lastStart = _startedAt;
      _listenedMs = 0;
      _emit('started', _startedAt!);
    }
    _previous = next;
    _lastTick = tick;
    _suspended = false;
  }

  void _finish(String outcome, DateTime endedAt) {
    _emit(outcome, endedAt.isBefore(_startedAt!) ? _startedAt! : endedAt);
    _active = null;
    _startedAt = null;
    _listenedMs = 0;
  }

  void _emit(String outcome, DateTime endedAt) {
    _onRecord(CollectionListeningRecord(
        trackId: _active!.trackId!,
        occurrenceId: _active!.occurrenceId!,
        outcome: outcome,
        startedAt: _startedAt!,
        endedAt: endedAt,
        listenedMs: _listenedMs));
  }
}

extension on Stopwatch {
  int elapsedMs() => elapsedMilliseconds;
}
