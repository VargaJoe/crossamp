// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';

typedef FeatureRequest = Future<Map<String, dynamic>> Function(
    String operation, Map<String, dynamic> arguments);

/// A child mirrors owner state only while its component is visible. Requests
/// are serialized so a slow scan or IPC reply cannot overwrite newer state.
class FeaturePoller {
  FeaturePoller({
    required this.refresh,
    bool Function()? active,
    Duration interval = const Duration(seconds: 1),
  }) : _active = active ?? (() => true) {
    _timer = Timer.periodic(interval, (_) {
      if (_active()) unawaited(poll().catchError((Object _) {}));
    });
  }

  final Future<void> Function() refresh;
  final bool Function() _active;
  Timer? _timer;
  Future<void>? _pending;
  bool _disposed = false;

  Future<void> poll() {
    if (_disposed) return Future.value();
    return _pending ??= refresh().whenComplete(() => _pending = null);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
