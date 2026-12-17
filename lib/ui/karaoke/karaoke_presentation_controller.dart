// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Mobile routes share presentation preferences, never a widget GlobalKey or
/// an audio owner. Desktop windows keep their independent default controller.
class KaraokePresentationController extends ChangeNotifier {
  double _fontSize = 44;
  double get fontSize => _fontSize;
  bool _playbackControlsVisible = false;
  bool get playbackControlsVisible => _playbackControlsVisible;

  void togglePlaybackControls() {
    _playbackControlsVisible = !_playbackControlsVisible;
    notifyListeners();
  }

  void adjustFont(double delta) {
    final next = (_fontSize + delta).clamp(24.0, 96.0);
    if (next == _fontSize) return;
    _fontSize = next;
    notifyListeners();
  }

  String? _cueContext;
  int _cueIndex = -1;
  bool _clockInvalid = false;

  /// Keep a cue across root/settings/fullscreen reparenting. Source-generation,
  /// lyric asset and calibration changes are part of [context] and reset it.
  (int, bool) retainCue(String context, int index, double position,
      List<double> cueTimes, bool advancingValid) {
    if (_cueContext != context || _cueIndex >= cueTimes.length) {
      _cueContext = context;
      _cueIndex = index;
      _clockInvalid = false;
    } else if (advancingValid) {
      _clockInvalid = index < _cueIndex && cueTimes[_cueIndex] - position > 100;
      if (!_clockInvalid) {
        index = math.max(index, _cueIndex);
        _cueIndex = index;
      }
    }
    return (index, _clockInvalid);
  }
}
