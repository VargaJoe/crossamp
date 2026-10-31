import 'dart:async';

import 'package:cross_amp/services/karaoke/remote_anchor.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> source({
  int sequence = 1,
  int generation = 7,
  String path = 'occurrence-a',
  double position = 1000,
  String status = 'playing',
  bool advancing = true,
  bool valid = true,
  bool active = true,
  int freshFor = 250,
}) =>
    {
      'path': path,
      'active': active,
      'timeline': {
        'sequence': sequence,
        'generation': generation,
        'positionMs': position,
        'status': status,
        'advancing': advancing,
        'valid': valid,
        'freshForMs': freshFor,
        'uncertaintyMs': 3,
      },
    };

void main() {
  test(
      'measured midpoint bounds asymmetric transit without cross-engine epochs',
      () {
    var now = 5000000;
    final clock = RemoteAnchorClock(monotonicMs: () => now);
    clock.updateState(source(), 'occurrence-a');
    final paths = [(1, 1), (2, 18), (30, 4), (49, 1), (10, 70), (1, 99)];
    var sequence = 1;
    for (var i = 0; i < 24000; i++) {
      final (outbound, inbound) = paths[i % paths.length];
      final sent = now;
      final roundTrip = outbound + inbound;
      // The owner's actual handler projects source time at request processing,
      // whose position has no relation to the display's arbitrary clock epoch.
      final handlerPosition = 1000.0 + i * 150 + outbound;
      now += roundTrip;
      expect(
          clock.accept(source(sequence: sequence++, position: handlerPosition),
              sentMs: sent, receivedMs: now, requestEpoch: clock.epoch),
          true);
      now += 16;
      final anchor = clock.toJson();
      final actualSourcePosition = 1000.0 + i * 150 + roundTrip + 16;
      final error =
          ((anchor['positionMs'] as num) - actualSourcePosition).abs();
      expect(error, lessThanOrEqualTo(roundTrip / 2));
      expect(anchor['uncertaintyMs'], 3 + roundTrip / 2);
      expect(anchor['valid'], true);
      now = sent + 150;
    }
  });

  test('ordinary full states preserve a sample without renewing its deadline',
      () {
    var now = 0;
    final clock = RemoteAnchorClock(monotonicMs: () => now);
    clock.updateState(source(), 'occurrence-a');
    now = 20;
    clock.accept(source(freshFor: 100),
        sentMs: 0, receivedMs: now, requestEpoch: clock.epoch);
    final sequence = clock.toJson()['sequence'];
    expect(clock.toJson()['freshForMs'], 80);
    now = 50;
    clock.updateState(source(sequence: 2, position: 900), 'occurrence-a');
    expect(clock.toJson()['sequence'], sequence);
    expect(clock.toJson()['positionMs'], 1040);
    expect(clock.toJson()['freshForMs'], 50);
    now = 100;
    expect(clock.toJson()['valid'], false);
    final expiredSequence = clock.toJson()['sequence'];
    now = 150;
    clock.updateState(source(sequence: 3), 'occurrence-a');
    expect(clock.toJson()['valid'], false);
    expect(clock.toJson()['sequence'], expiredSequence);
  });

  test('new source or transport state rejects an earlier pending query', () {
    var now = 0;
    final clock = RemoteAnchorClock(monotonicMs: () => now);
    clock.updateState(source(), 'occurrence-a');
    final previousEpoch = clock.epoch;
    final next = source(sequence: 3, generation: 8, path: 'occurrence-b');
    clock.updateState(next, 'occurrence-b');
    now = 20;
    expect(
        clock.accept(source(),
            sentMs: 0, receivedMs: now, requestEpoch: previousEpoch),
        false);
    expect(clock.toJson()['generation'], 8);
    expect(clock.toJson()['valid'], false);
    expect(
        clock.accept(next,
            sentMs: 10, receivedMs: now, requestEpoch: clock.epoch),
        true);
    final accepted = clock.toJson();
    // A delayed ordinary state and an old query cannot replace a newer sample.
    clock.updateState(source(sequence: 2, generation: 8, path: 'occurrence-b'),
        'occurrence-b');
    expect(
        clock.accept(source(sequence: 2),
            sentMs: 10, receivedMs: now, requestEpoch: clock.epoch),
        false);
    expect(clock.toJson(), accepted);
    final requestEpoch = clock.epoch;
    clock.updateState(
        source(
            sequence: 4,
            generation: 8,
            path: 'occurrence-b',
            status: 'paused',
            advancing: false),
        'occurrence-b');
    expect(clock.toJson()['valid'], false);
    expect(
        clock.accept(next,
            sentMs: 10, receivedMs: now, requestEpoch: requestEpoch),
        false);
  });

  test(
      'pause and stall freeze source positions and still require owner freshness',
      () {
    for (final status in ['paused', 'playing']) {
      var now = 10;
      final clock = RemoteAnchorClock(monotonicMs: () => now);
      final frozen = source(status: status, advancing: false, position: 1234);
      clock.updateState(frozen, 'occurrence-a');
      clock.accept(frozen,
          sentMs: 0, receivedMs: now, requestEpoch: clock.epoch);
      now = 110;
      expect(clock.toJson()['positionMs'], 1234);
      expect(clock.toJson()['advancing'], false);
      expect(clock.toJson()['valid'], true);
      now = 250;
      expect(clock.toJson()['valid'], false);
    }
  });

  test(
      'long RTT, expired owner data, inactive session and wrong occurrence hide',
      () {
    var now = 0;
    final clock = RemoteAnchorClock(monotonicMs: () => now);
    clock.updateState(source(), 'occurrence-a');
    now = 101;
    expect(
        clock.accept(source(),
            sentMs: 0, receivedMs: now, requestEpoch: clock.epoch),
        false);
    expect(clock.toJson()['valid'], false);
    for (final response in [
      source(freshFor: 20),
      source(valid: false),
      source(active: false),
      source(path: 'occurrence-b'),
    ]) {
      now += 20;
      clock.accept(response,
          sentMs: now - 20, receivedMs: now, requestEpoch: clock.epoch);
      expect(clock.toJson()['valid'], false);
      expect(clock.toJson()['advancing'], false);
    }
  });

  testWidgets('one unresolved query remains bounded through timeout and hiding',
      (tester) async {
    var now = 0, requests = 0;
    final replies = <Completer<Map<String, dynamic>>>[];
    final anchors = <Map<String, dynamic>>[];
    final remote = RemoteKaraokeAnchor(
      monotonicMs: () => now,
      request: () {
        requests++;
        final reply = Completer<Map<String, dynamic>>();
        replies.add(reply);
        return reply.future;
      },
      onChanged: anchors.add,
    );
    remote.updateState(source(), 'occurrence-a');
    remote.setEnabled(true);
    expect(requests, 1);
    now = 300;
    await tester.pump(const Duration(milliseconds: 300));
    expect(requests, 1, reason: 'a timeout does not cancel the unresolved IPC');
    expect(anchors.last['valid'], false);
    replies.first.complete(source());
    await tester.pump();
    now += 50;
    await tester.pump(const Duration(milliseconds: 50));
    expect(requests, 2);
    now += 10;
    replies.last.complete(source(sequence: 2));
    await tester.pump(const Duration(milliseconds: 10));
    expect(anchors.last['valid'], true);
    remote.setEnabled(false);
    expect(anchors.last['valid'], false);
    now += 300;
    await tester.pump(const Duration(milliseconds: 300));
    expect(requests, 2);
    remote.dispose();
  });

  testWidgets(
      'owner failure expires a frozen display and dispose ignores replies',
      (tester) async {
    var now = 0, requests = 0;
    final anchors = <Map<String, dynamic>>[];
    final late = Completer<Map<String, dynamic>>();
    final remote = RemoteKaraokeAnchor(
      monotonicMs: () => now,
      request: () async {
        requests++;
        if (requests == 1) {
          return source(status: 'paused', advancing: false);
        }
        return late.future;
      },
      onChanged: anchors.add,
    );
    remote.updateState(
        source(status: 'paused', advancing: false), 'occurrence-a');
    remote.setEnabled(true);
    await tester.pump();
    expect(anchors.last['valid'], true);
    now = 50;
    await tester.pump(const Duration(milliseconds: 50));
    now = 151;
    await tester.pump(const Duration(milliseconds: 101));
    expect(anchors.last['valid'], false);
    final count = anchors.length;
    remote.dispose();
    late.complete(source());
    await tester.pump();
    expect(anchors, hasLength(count));
  });
}
