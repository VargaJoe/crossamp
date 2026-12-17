// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';

import 'package:flutter/material.dart';

/// One mobile navigation operation owns each push and policy transition.
/// Once its route is visible, original panel controls may open child routes.
class MobileRouteGuard {
  final Object _zoneKey = Object();
  final Set<_MobileRouteLease> _leases = {};
  Completer<void>? _idle;

  bool get isTransitioning => _leases.any((lease) => lease.blocking);

  Future<void> get whenIdle => _idle?.future ?? Future<void>.value();

  Future<T?> run<T>(Future<T> Function() action) async {
    final current = Zone.current[_zoneKey];
    if (current is _MobileRouteLease && current.active) {
      return await action();
    }
    if (isTransitioning) return null;
    if (_leases.isEmpty) _idle = Completer<void>();
    final lease = _MobileRouteLease();
    _leases.add(lease);
    try {
      return await runZoned(action, zoneValues: {_zoneKey: lease});
    } finally {
      lease.active = false;
      _leases.remove(lease);
      if (_leases.isEmpty) {
        _idle?.complete();
        _idle = null;
      }
    }
  }

  Future<T?> push<T>(BuildContext context, ModalRoute<T> route) async {
    final lease = Zone.current[_zoneKey] as _MobileRouteLease;
    final result = Navigator.of(context).push(route);
    try {
      final animation = route.animation;
      if (animation != null &&
          animation.status != AnimationStatus.completed &&
          route.isActive) {
        final entered = Completer<void>();
        void changed(AnimationStatus status) {
          if (status == AnimationStatus.completed ||
              status == AnimationStatus.dismissed) {
            if (!entered.isCompleted) entered.complete();
          }
        }

        animation.addStatusListener(changed);
        try {
          await Future.any([entered.future, route.completed]);
        } finally {
          animation.removeStatusListener(changed);
        }
      }
      lease.blocking = false;
      return await result;
    } finally {
      lease.blocking = true;
      await route.completed;
    }
  }
}

class _MobileRouteLease {
  bool active = true, blocking = true;
}
