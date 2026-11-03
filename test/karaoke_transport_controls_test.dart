import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:cross_amp/ui/karaoke/karaoke_presentation_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'karaoke_content_test.dart' show fixture;

void main() {
  testWidgets(
      'shared presentation retains font and cue hysteresis across hosts',
      (tester) async {
    final controller = KaraokePresentationController();
    addTearDown(controller.dispose);
    Future<void> host(int host, Map<String, dynamic> snapshot) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: KaraokeContent(
                  key: ValueKey(host),
                  snapshot: snapshot,
                  stageOnly: true,
                  compactStage: true,
                  presentationController: controller,
                  onCommand: (_, __) async {}))));
      await tester.pump();
    }

    await host(1, fixture(position: 2005));
    await tester.tap(find.byTooltip('Larger lyrics'));
    await tester.pump();
    expect(controller.fontSize, 48);
    await host(2, fixture(sequence: 2, position: 1995));
    expect(find.text('Lead\nHarmony'), findsOneWidget,
        reason:
            'A remounted stage must not flash the prior cue at a block edge.');
    expect(controller.fontSize, 48);
    final calibrated = fixture(sequence: 3, position: 1995)
      ..['displayDelayMs'] = 50;
    await host(3, calibrated);
    expect(find.byKey(const ValueKey('karaoke-current')), findsOneWidget);
    expect(
        tester.widget<Text>(find.byKey(const ValueKey('karaoke-current'))).data,
        'Opening',
        reason: 'Calibration deliberately resets cue hysteresis.');
    await host(4, fixture(sequence: 4, valid: false));
    expect(find.text('Lyrics will appear with the music'), findsOneWidget);
    expect(controller.fontSize, 48);
  });

  for (final status in ['stopped', 'playing']) {
    testWidgets('settings $status transport stays usable during lyric lookup',
        (tester) async {
      final commands = <String>[];
      final snapshot = fixture(active: false)..['busy'] = true;
      (snapshot['track'] as Map)['durationMs'] = 900000;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: KaraokeContent(
                  snapshot: snapshot,
                  settingsOnly: true,
                  useMainPlayerTransport: true,
                  transportSnapshot: {
                    'canPlay': true,
                    'track': {
                      'id': 'actual-playing-track',
                      'durationMs': 10000
                    },
                    'timeline': {'status': status, 'positionMs': 2500},
                  },
                  onCommand: (_, __) async => fail('Used karaoke Start path'),
                  onTransportCommand: (op, args) async => commands.add(op)))));
      final slider =
          tester.widget<Slider>(find.byKey(const ValueKey('karaoke-seek')));
      expect(slider.max, 10000,
          reason: 'Seek duration belongs to the audible track.');
      expect(slider.value, 2500);
      expect(slider.onChanged, isNotNull);
      for (final label in [
        'Previous',
        status == 'playing' ? 'Pause' : 'Play',
        'Stop',
        'Next'
      ]) {
        await tester.ensureVisible(find.text(label));
        await tester.pump();
        await tester.tap(find.text(label));
        await tester.pump();
      }
      expect(commands,
          ['previous', status == 'playing' ? 'pause' : 'play', 'stop', 'next']);
      expect(find.text('Play selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
