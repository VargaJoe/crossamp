import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('owner and auxiliary menu reflect all three modes and duration choices',
      () {
    for (final mode in TransitionMode.values) {
      for (final kind in ['main', 'playlist', 'equalizer']) {
        final session = PlayerSession(
            kind: kind, window: null, rootId: 'main', owner: null);
        session.data = {
          'transitionMode': mode.wire,
          'transitionDurationMs': 8000
        };
        final submenu = session
            .buildMenu()
            .items!
            .singleWhere((item) => item.label == 'Transition between tracks')
            .submenu!;
        final choices =
            submenu.items!.where((item) => item.type == 'checkbox').toList();
        expect(choices.map((item) => item.label),
            TransitionMode.values.map((mode) => mode.label));
        expect(choices.where((item) => item.checked == true).single.label,
            mode.label);
        final durations = submenu.items!
            .singleWhere((item) => item.label == 'Transition length')
            .submenu!
            .items!;
        expect(durations.length, 6);
        expect(durations.where((item) => item.checked == true).single.label,
            '8 seconds');
        session.dispose();
      }
    }
  });

  test(
      'mode and duration commands use the owner and preserve independent choices',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-menu-test-');
    final backend = FakeAudioBackend();
    final owner = PlayerController(
        backend: backend,
        storage: File('${directory.path}/player.json'),
        poll: false);
    final session =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: owner);
    try {
      await session.start();
      await session.command('transition', {'mode': 'beatSync'});
      await session.command('transition', {'durationMs': 2000});
      expect(owner.transitionMode, TransitionMode.beatSync);
      expect(owner.transitionDurationMs, 2000);
      expect(session.transitionMode, TransitionMode.beatSync);
      expect(session.transitionStatus, contains('otherwise uses crossfade'));
      backend.calls.clear();
      await session.command('transition', {'mode': 'unknown'});
      expect(backend.calls, isEmpty);
      expect(owner.transitionMode, TransitionMode.beatSync);
      await session.command('transition', {'durationMs': 2000.5});
      expect(backend.calls, isEmpty);
    } finally {
      session.dispose();
      owner.dispose();
      await directory.delete(recursive: true);
    }
  });

  test('auxiliary transition command forwards to main without an audio owner',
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
        kind: 'playlist', window: null, rootId: 'main', owner: null);
    try {
      await session.command('transition', {'mode': 'original'});
      expect(calls, hasLength(1));
      final arguments = calls.single.arguments as Map;
      expect(arguments['method'], 'command');
      expect(arguments['arguments'], {
        'op': 'transition',
        'args': {'mode': 'original'}
      });
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      session.dispose();
    }
  });

  test(
      'fallback notices and overlap progress remain available in track tooltip',
      () {
    final session =
        PlayerSession(kind: 'main', window: null, rootId: 'main', owner: null);
    session.data = {
      'transitionMode': 'beatSync',
      'transitionDurationMs': 5000,
      'playback': const Playback(
              transitionMode: 'beatSync',
              transitionNotice: 'Beat timing uncertain; using crossfade.')
          .toJson(),
    };
    expect(session.transitionStatus,
        contains('Beat timing uncertain; using crossfade.'));
    session.data['playback'] =
        const Playback(transitionPhase: 'overlapping', transitionProgress: .65)
            .toJson();
    expect(session.transitionStatus, contains('Transition 65%'));
    session.dispose();
  });
}
