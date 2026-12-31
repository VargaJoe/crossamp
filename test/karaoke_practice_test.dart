import 'package:cross_amp/services/karaoke/practice.dart';
import 'package:cross_amp/services/karaoke/remote_anchor.dart';
import 'package:cross_amp/services/karaoke/source_timeline.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'karaoke_content_test.dart' show fixture, host;

void main() {
  test(
      'practice is scoped to valid source times and survives a window snapshot',
      () {
    const p =
        Practice(startMs: 1250, endMs: 2000, tempoPercent: 75, semitones: 6);
    p.validate(2000);
    for (final invalid in [
      p.withPitch(7),
      p.withPitch(-7),
      p.withTempo(74),
      p.withTempo(126),
      p.withLoop(10, 0),
      p.withLoop(-1, 500),
      p.withLoop(500, 599),
      p.withLoop(0, 2001)
    ]) {
      expect(() => invalid.validate(2000), throwsArgumentError);
    }
    const playback = Playback(practice: p);
    final copy = Playback.fromJson(playback.copyWith(title: 'Other').toJson());
    expect(copy.practice!.toJson(), p.toJson());
    expect(const Playback().toJson(), isNot(contains('practice')));
  });

  test('owner and detached clocks compensate tempo and stop projecting at B',
      () {
    int now = 100;
    final owner = SourceTimeline(monotonicMs: () => now);
    final stage = RemoteAnchorClock(monotonicMs: () => now);
    void sample(int source, int generation, {int rate = 125}) {
      owner.accept(
          sentMs: now,
          receivedMs: now,
          generation: generation,
          positionMs: source,
          durationMs: 6000,
          status: 'playing',
          advancing: true,
          nativeUncertaintyMs: 2,
          tempoPercent: rate,
          loopEndMs: 2000);
      final anchor = {
        'active': true,
        'path': 'song',
        'timeline': owner.toJson()
      };
      stage.updateState(anchor, 'song');
      expect(
          stage.accept(anchor,
              sentMs: now - 16, receivedMs: now, requestEpoch: stage.epoch),
          isTrue);
    }

    sample(1800, 1);
    now += 80;
    expect(owner.toJson()['positionMs'], 1900);
    expect(stage.toJson()['positionMs'], 1910);
    now += 100;
    expect(owner.toJson()['positionMs'], lessThan(2000));
    expect(stage.toJson()['positionMs'], lessThan(2000));
    sample(1000, 2, rate: 75);
    now += 80;
    expect(stage.toJson()['positionMs'], 1066);
    expect(stage.toJson()['generation'], 2);
    now += 240;
    expect(stage.toJson()['valid'], false);
    expect(owner.toJson()['valid'], false);
  });

  testWidgets(
      'a fresh native pass reanchors the rendered cue without showing the following line',
      (tester) async {
    final a = fixture(position: 1950, status: 'playing', advancing: true);
    a['timeline'].addAll(<String, Object>{'rate': 1.25, 'loopEndMs': 2000});
    await tester.pumpWidget(host(a));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    String current() => tester
        .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
        .data!;
    expect(current(), 'Opening');
    await tester
        .pumpWidget(host(fixture(sequence: 2, generation: 2, position: 2900)));
    expect(current(), contains('Lead'));
    await tester
        .pumpWidget(host(fixture(sequence: 3, generation: 3, position: 1000)));
    expect(current(), 'Opening');
  });

  for (final width in [340.0, 720.0]) {
    testWidgets(
        'operator ${width.toInt()} marks A/B and repeats a corrected line with independent resets',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final snap = fixture();
      snap['song']['delayMs'] = 150;
      snap['displayDelayMs'] = 300;
      final practice = <String, dynamic>{
        'durationMs': 10000,
        'positionMs': 2150,
        'available': true
      };
      snap['practice'] = practice;
      final stamps = [500, 1500].iterator;
      final calls = <Map<String, dynamic>>[];
      final widget = MaterialApp(
          theme: CrossAmpTheme.material,
          home: Scaffold(
              body: StatefulBuilder(
                  builder: (context, refresh) => KaraokeContent(
                      snapshot: snap,
                      settingsOnly: true,
                      onReadPosition: (id) async {
                        expect(id, 'local-1');
                        stamps.moveNext();
                        return stamps.current;
                      },
                      onCommand: (op, args) async {
                        expect(op, 'practice');
                        expect(args['id'], 'local-1');
                        calls.add(args);
                        refresh(() => practice['settings'] = args);
                      }))));
      await tester.pumpWidget(widget);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Mark A'));
      await tap(find.text('Mark B'));
      expect(calls.last['startMs'], 500);
      expect(calls.last['endMs'], 1500);
      await tap(find.text('Repeat a line…'));
      await tap(find.textContaining('Lead'));
      expect(calls.last['startMs'], 2150);
      expect(calls.last['endMs'], 3150);
      for (final name in ['tempo', 'key']) {
        final control = find.byKey(ValueKey('practice-$name'));
        await tester.ensureVisible(control);
        await tester.pumpAndSettle();
        await tester.drag(control, const Offset(85, 0));
        await tester.pumpAndSettle();
      }
      expect(calls.last['tempoPercent'], greaterThan(100));
      expect(calls.last['semitones'], greaterThan(0));
      await tap(find.byTooltip('Reset tempo'));
      expect(calls.last['tempoPercent'], 100);
      expect(calls.last['semitones'], greaterThan(0));
      await tap(find.byTooltip('Reset key'));
      expect(calls.last['semitones'], 0);
      expect(calls.last['endMs'], 3150);
      await tap(find.text('Clear loop'));
      expect(calls.last['endMs'], 0);
      expect(tester.takeException(), isNull);
    });
  }
}
