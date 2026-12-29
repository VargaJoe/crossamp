import 'dart:async';

import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:cross_amp/ui/karaoke/karaoke_presentation_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'karaoke_content_test.dart' show fixture;

Finder _control(String label) => find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == label);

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
    await tester.tap(find.byTooltip('Show playback controls'));
    await tester.pump();
    expect(controller.fontSize, 48);
    expect(controller.playbackControlsVisible, true);
    await host(2, fixture(sequence: 2, position: 1995));
    expect(find.text('Lead\nHarmony'), findsOneWidget,
        reason:
            'A remounted stage must not flash the prior cue at a block edge.');
    expect(controller.fontSize, 48);
    expect(find.byTooltip('Hide playback controls'), findsOneWidget);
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
    testWidgets(
        'optional stage $status transport works without lyrics during lookup',
        (tester) async {
      final commands = <String>[];
      final snapshot = fixture(active: false, status: status)
        ..['busy'] = true
        ..['song'] = null
        ..['canPlay'] = true;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: KaraokeContent(
                  snapshot: snapshot,
                  stageOnly: true,
                  fullscreen: true,
                  onCommand: (_, __) async => fail('Used karaoke Start path'),
                  onTransportCommand: (op, args) async {
                    expect(args['_karaokeTransport'], true);
                    commands.add(op);
                  }))));
      expect(find.byKey(const ValueKey('karaoke-stage-playback-controls')),
          findsNothing);
      await tester.tap(find.byTooltip('Show playback controls'));
      await tester.pump();
      for (final label in [
        'Previous track',
        status == 'playing' ? 'Pause' : 'Play',
        'Next track'
      ]) {
        await tester.ensureVisible(find.byTooltip(label));
        await tester.pump();
        await tester.tap(find.byTooltip(label));
        await tester.pump();
      }
      expect(commands, ['previous', 'playPause', 'next']);
      await tester.tap(find.byTooltip('Hide playback controls'));
      await tester.pump();
      expect(find.byKey(const ValueKey('karaoke-stage-playback-controls')),
          findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('empty queue disables stage transport even with a retained track',
      (tester) async {
    final snapshot = fixture(active: false)..['canPlay'] = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: KaraokeContent(
                snapshot: snapshot,
                stageOnly: true,
                compactStage: true,
                onCommand: (_, __) async =>
                    fail('Empty queue issued transport')))));
    await tester.tap(find.byTooltip('Show playback controls'));
    await tester.pump();
    for (final label in ['Previous track', 'Play', 'Next track']) {
      expect(tester.widget<IconButton>(_control(label)).onPressed, isNull);
    }
  });

  testWidgets('pending stage transport rejects repeated activation',
      (tester) async {
    final completed = Completer<void>();
    final commands = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: KaraokeContent(
                snapshot: fixture(),
                stageOnly: true,
                compactStage: true,
                onCommand: (_, __) async {},
                onTransportCommand: (op, _) async {
                  commands.add(op);
                  await completed.future;
                }))));
    await tester.tap(find.byTooltip('Show playback controls'));
    await tester.pump();
    final play = tester.widget<IconButton>(_control('Play')).onPressed!;
    play();
    play();
    await tester.pump();
    expect(commands, ['playPause']);
    expect(tester.widget<IconButton>(_control('Play')).onPressed, isNull);
    completed.complete();
    await tester.pump();
    expect(tester.widget<IconButton>(_control('Play')).onPressed, isNotNull);
  });
}
