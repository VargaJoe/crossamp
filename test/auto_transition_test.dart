import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Auto reaches the backend and survives JSON restore without autoplay',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-auto-test-');
    final storage = File('${directory.path}/player.json');
    final backend = FakeAudioBackend();
    final owner =
        PlayerController(backend: backend, storage: storage, poll: false);
    try {
      await owner.initialize();
      expect(owner.transitionDurationMs, 5000);
      for (final mode in [TransitionMode.crossfade, TransitionMode.beatSync]) {
        await owner.setTransition(mode: mode, durationMs: 0);
        expect(backend.calls.last, 'transition:${mode.wire}:0');
        expect(owner.transitionDurationMs, 0);
        await owner.save();
        final saved = jsonDecode(await storage.readAsString()) as Map;
        expect(saved['transitionDurationMs'], 0);
        final restoredBackend = FakeAudioBackend();
        final restored = PlayerController(
            backend: restoredBackend, storage: storage, poll: false);
        try {
          await restored.initialize();
          expect(restored.transitionMode, mode);
          expect(restored.transitionDurationMs, 0);
          expect(restoredBackend.calls.first, 'transition:${mode.wire}:0');
          expect(restoredBackend.calls, isNot(contains('play')));
          expect(restoredBackend.calls.any((call) => call.startsWith('load:')),
              isFalse);
        } finally {
          restored.dispose();
        }
      }
      backend.failTransition = true;
      await owner.setTransition(durationMs: 3000);
      expect(owner.transitionDurationMs, 0);
      expect(owner.error, contains('Transition unavailable'));
    } finally {
      owner.dispose();
      await directory.delete(recursive: true);
    }
  });

  test(
      'Auto is the first checked length in every window and explains its behavior',
      () {
    for (final kind in ['main', 'playlist', 'equalizer']) {
      final session =
          PlayerSession(kind: kind, window: null, rootId: 'main', owner: null);
      session.data = {'transitionMode': 'crossfade', 'transitionDurationMs': 0};
      final durations = session
          .buildMenu()
          .items!
          .singleWhere((item) => item.label == 'Transition between tracks')
          .submenu!
          .items!
          .singleWhere((item) => item.label == 'Transition length')
          .submenu!
          .items!;
      expect(durations.map((item) => item.label), [
        'Auto',
        '1 seconds',
        '2 seconds',
        '3 seconds',
        '5 seconds',
        '8 seconds',
        '10 seconds'
      ]);
      expect(durations.where((item) => item.checked == true).single,
          same(durations.first));
      expect(durations.first.toolTip, contains('sustained quiet ending'));
      expect(durations.first.toolTip,
          contains('quiet passages within a track are preserved'));
      session.dispose();
    }
  });

  test('Auto tooltip keeps its description through overlap and fallback', () {
    final session =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: null);
    try {
      for (final playback in [
        const Playback(),
        const Playback(transitionPhase: 'overlapping', transitionProgress: .5),
        const Playback(
            transitionNotice: 'Beat timing uncertain; using crossfade.'),
      ]) {
        session.data = {
          'transitionMode': 'beatSync',
          'transitionDurationMs': 0,
          'playback': playback.toJson(),
        };
        expect(
            session.transitionStatus, contains('Beat-synced crossfade • Auto'));
        expect(session.transitionStatus, contains('sustained quiet ending'));
        expect(session.transitionStatus,
            contains('quiet passages within a track are preserved'));
        expect(session.transitionStatus, isNot(contains('0 s')));
      }
      session.data['transitionMode'] = 'original';
      expect(session.transitionStatus, isNot(contains('Auto')));
    } finally {
      session.dispose();
    }
  });

  test('auxiliary Auto command forwards zero to the main audio owner',
      () async {
    const channel = MethodChannel('mixin.one/desktop_multi_window/channels');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    final session = PlayerSession(
        kind: 'equalizer', window: null, rootId: 'main', owner: null);
    try {
      await session.command('transition', {'durationMs': 0});
      expect(calls, hasLength(1));
      expect((calls.single.arguments as Map)['arguments'], {
        'op': 'transition',
        'args': {'durationMs': 0}
      });
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      session.dispose();
    }
  });
}
