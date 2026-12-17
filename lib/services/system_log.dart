// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

/// A bounded session log. Entries stay in memory and contain caller-provided text.
class SystemLog {
  SystemLog({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const capacity = 200;
  static const maxMessageLength = 4000;
  static const maxSourceLength = 64;

  final DateTime Function() _clock;
  final List<Map<String, dynamic>> _entries = [];

  /// An independent JSON-compatible snapshot, ordered from oldest to newest.
  List<Map<String, dynamic>> get entries => [
        for (final entry in _entries) Map<String, dynamic>.of(entry),
      ];

  void add(String source, String message, {String level = 'info'}) {
    final boundedSource = _truncate(source, maxSourceLength);
    final boundedMessage = _truncate(message, maxMessageLength);
    final time = _clock().toUtc().toIso8601String();
    if (_entries.isNotEmpty) {
      final previous = _entries.last;
      if (previous['source'] == boundedSource &&
          previous['message'] == boundedMessage &&
          previous['level'] == level) {
        // Repeated polling errors occupy one row with their latest occurrence.
        previous['time'] = time;
        return;
      }
    }
    _entries.add({
      'time': time,
      'source': boundedSource,
      'message': boundedMessage,
      'level': level,
    });
    if (_entries.length > capacity) _entries.removeAt(0);
  }

  void clear() => _entries.clear();

  static String _truncate(String value, int limit) {
    if (value.length <= limit) return value;
    var end = limit;
    // Respect the length cap without cutting a UTF-16 surrogate pair in half.
    final last = value.codeUnitAt(end - 1);
    final next = value.codeUnitAt(end);
    if (last >= 0xd800 && last <= 0xdbff && next >= 0xdc00 && next <= 0xdfff) {
      end--;
    }
    return value.substring(0, end);
  }
}
