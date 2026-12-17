import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

class GatedRestoreBackend extends FakeAudioBackend {
  final restoreStarted = Completer<void>();
  final restoreGate = Completer<void>();

  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) async {
    final result = await super.transition(mode, durationMs);
    if (!restoreStarted.isCompleted) {
      restoreStarted.complete();
      await restoreGate.future;
    }
    return result;
  }
}

void main() {
  test('an unexpected startup timer failure does not poison later commands',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-startup-failure-');
    final owner = PlayerController(
        backend: FakeAudioBackend(),
        storage: File('${directory.path}/player.json'));
    try {
      await runZoned(() async {
        await owner.initialize();
        expect(owner.error, contains('Synthetic timer failure'));
        await owner.setTransition(mode: TransitionMode.beatSync, durationMs: 0);
        expect(owner.transitionMode, TransitionMode.beatSync);
        expect(owner.transitionDurationMs, 0);
        expect(owner.error, isNull);
      },
          zoneSpecification: ZoneSpecification(
            createPeriodicTimer: (_, __, ___, ____, _____) =>
                throw StateError('Synthetic timer failure'),
          ));
    } finally {
      owner.dispose();
      await directory.delete(recursive: true);
    }
  });
  test('closing during restore saves settings after queued commands finish',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-close-order-');
    final storage = File('${directory.path}/player.json');
    await storage.writeAsString(jsonEncode({
      'transitionMode': 'beatSync',
      'transitionDurationMs': 0,
      'volume': .25,
    }));
    final backend = GatedRestoreBackend();
    final owner =
        PlayerController(backend: backend, storage: storage, poll: false);
    final session =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: owner);
    try {
      final startup = owner.initialize();
      await backend.restoreStarted.future;
      final closing = session.closeAll();
      await Future<void>.delayed(Duration.zero);
      backend.restoreGate.complete();
      await Future.wait([startup, closing]);
      final saved = jsonDecode(await storage.readAsString()) as Map;
      expect(saved['transitionMode'], 'beatSync');
      expect(saved['transitionDurationMs'], 0);
      expect(saved['volume'], .25);
      expect(backend.calls.last, 'stop');
    } finally {
      if (!backend.restoreGate.isCompleted) backend.restoreGate.complete();
      session.dispose();
      owner.dispose();
      await directory.delete(recursive: true);
    }
  });
  test('startup restoration precedes queued settings and source preparation',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-startup-order-');
    final storage = File('${directory.path}/player.json');
    final path = '${directory.path}/song.wav';
    await storage.writeAsString(jsonEncode({
      'tracks': [
        {'path': path, 'title': 'Song'}
      ],
      'currentIndex': 0,
      'transitionMode': 'crossfade',
      'transitionDurationMs': 5000,
      'volume': .25,
    }));
    final backend = GatedRestoreBackend();
    final owner =
        PlayerController(backend: backend, storage: storage, poll: false);
    try {
      final startup = owner.initialize();
      await backend.restoreStarted.future;
      final change =
          owner.setTransition(mode: TransitionMode.beatSync, durationMs: 0);
      final play = owner.playIndex(0);
      await owner.pollNow();
      await Future<void>.delayed(Duration.zero);
      final callsBeforeRestore = List<String>.of(backend.calls);
      backend.restoreGate.complete();
      await Future.wait([startup, change, play]);
      expect(callsBeforeRestore, ['transition:crossfade:5000']);
      expect(backend.calls.indexOf('queue'),
          lessThan(backend.calls.indexOf('transition:beatSync:0')));
      expect(backend.calls.indexOf('transition:beatSync:0'),
          lessThan(backend.calls.indexOf('load:$path')));
      expect(owner.transitionMode, TransitionMode.beatSync);
      expect(owner.transitionDurationMs, 0);
      expect(owner.playback.volume, .25);
      expect(owner.playback.status, 'playing');
    } finally {
      if (!backend.restoreGate.isCompleted) backend.restoreGate.complete();
      owner.dispose();
      await directory.delete(recursive: true);
    }
  });
}
