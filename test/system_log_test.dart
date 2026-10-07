import 'dart:convert';

import 'package:cross_amp/services/system_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('entries contain JSON-compatible text and injected UTC timestamps', () {
    final log = SystemLog(clock: () => DateTime.utc(2026, 10, 4, 12, 30));
    log.add('visualization', 'Shader compilation failed', level: 'error');

    expect(jsonDecode(jsonEncode(log.entries)), [
      {
        'time': '2026-10-04T12:30:00.000Z',
        'source': 'visualization',
        'message': 'Shader compilation failed',
        'level': 'error',
      },
    ]);
  });

  test('capacity keeps only the latest 200 distinct entries in order', () {
    final log = SystemLog();
    for (var index = 0; index < 205; index++) {
      log.add('player', 'Message $index');
    }

    expect(log.entries, hasLength(200));
    expect(log.entries.first['message'], 'Message 5');
    expect(log.entries.last['message'], 'Message 204');
    expect(log.entries.every((entry) => entry['level'] == 'info'), isTrue);
  });

  test('long messages and sources are capped without broken Unicode', () {
    final log = SystemLog();
    log.add('s' * 100, 'm' * 5000);
    expect(log.entries.single['source'], 's' * 64);
    expect(log.entries.single['message'], 'm' * 4000);

    log.add('${'s' * 63}😀tail', '${'m' * 3999}😀tail');
    expect(log.entries.last['source'], 's' * 63);
    expect(log.entries.last['message'], 'm' * 3999);
    expect(jsonDecode(jsonEncode(log.entries)), log.entries);
  });

  test('adjacent duplicates refresh the timestamp without consuming capacity',
      () {
    var now = DateTime.utc(2026, 10, 4);
    final log = SystemLog(clock: () => now);
    log.add('renderer', 'Unavailable', level: 'warning');
    final snapshot = log.entries;
    for (var index = 1; index <= 250; index++) {
      now = now.add(const Duration(seconds: 1));
      log.add('renderer', 'Unavailable', level: 'warning');
    }

    expect(log.entries, hasLength(1));
    expect(log.entries.single['time'], now.toIso8601String());
    expect(snapshot.single['time'], '2026-10-04T00:00:00.000Z');
  });

  test(
      'deduplication compares source, message and level and only adjacent rows',
      () {
    final log = SystemLog();
    log.add('renderer', 'Unavailable');
    log.add('audio', 'Unavailable');
    log.add('audio', 'Recovered');
    log.add('audio', 'Recovered', level: 'warning');
    log.add('renderer', 'Unavailable');
    expect(log.entries, hasLength(5));
  });

  test('snapshot mutations and clearing do not affect other snapshots', () {
    final log = SystemLog();
    log.add('player', 'Started');
    final snapshot = log.entries;
    snapshot.single['message'] = 'Changed externally';
    snapshot.add({'message': 'Injected externally'});
    expect(log.entries.single['message'], 'Started');
    snapshot.clear();
    expect(log.entries, hasLength(1));

    final beforeClear = log.entries;
    log.clear();
    expect(log.entries, isEmpty);
    expect(beforeClear.single['message'], 'Started');
    log.add('player', 'Started');
    expect(log.entries, hasLength(1));
  });
}
