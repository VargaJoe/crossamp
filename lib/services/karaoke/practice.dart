// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

/// Source milliseconds, independent of tempo and presentation latency.
class Practice {
  const Practice(
      {this.startMs = 0,
      this.endMs = 0,
      this.tempoPercent = 100,
      this.semitones = 0});
  final int startMs, endMs, tempoPercent, semitones;
  bool get looping => endMs != 0;

  Practice withLoop(int a, int b) => Practice(
      startMs: a, endMs: b, tempoPercent: tempoPercent, semitones: semitones);
  Practice withTempo(int value) => Practice(
      startMs: startMs,
      endMs: endMs,
      tempoPercent: value,
      semitones: semitones);
  Practice withPitch(int value) => Practice(
      startMs: startMs,
      endMs: endMs,
      tempoPercent: tempoPercent,
      semitones: value);

  void validate(int durationMs) {
    if (tempoPercent < 75 || tempoPercent > 125 || semitones.abs() > 6) {
      throw ArgumentError(
          'Tempo must be 75–125% and key must be within ±6 semitones.');
    }
    if (durationMs <= 0 ||
        startMs < 0 ||
        endMs > durationMs ||
        (looping ? endMs - startMs < 100 : startMs != 0)) {
      throw ArgumentError(
          'Mark A at least 100 ms before B, inside this recording.');
    }
  }

  Map<String, int> toJson() => {
        'startMs': startMs,
        'endMs': endMs,
        'tempoPercent': tempoPercent,
        'semitones': semitones
      };
  factory Practice.fromJson(Map values) => Practice(
      startMs: values['startMs'] as int,
      endMs: values['endMs'] as int,
      tempoPercent: values['tempoPercent'] as int,
      semitones: values['semitones'] as int);
}
