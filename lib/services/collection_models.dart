// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

/// User-owned collection data is stored separately from scanner tag snapshots.
class ListeningStats {
  const ListeningStats(
      {this.rating = 0,
      this.playCount = 0,
      this.skipCount = 0,
      this.listenedMs = 0,
      this.lastPlayed});
  final int rating, playCount, skipCount, listenedMs;
  final DateTime? lastPlayed;
  Map<String, dynamic> toJson() => {
        'rating': rating,
        'playCount': playCount,
        'skipCount': skipCount,
        'listenedMs': listenedMs,
        'lastPlayed': lastPlayed?.toIso8601String()
      };
  factory ListeningStats.fromJson(Map<String, dynamic> j) {
    final s = ListeningStats(
        rating: j['rating'] as int,
        playCount: j['playCount'] as int,
        skipCount: j['skipCount'] as int,
        listenedMs: j['listenedMs'] as int,
        lastPlayed: j['lastPlayed'] == null
            ? null
            : DateTime.parse(j['lastPlayed'] as String));
    if (s.rating < 0 ||
        s.rating > 5 ||
        s.playCount < 0 ||
        s.skipCount < 0 ||
        s.listenedMs < 0) {
      throw const FormatException('Invalid collection statistics');
    }
    return s;
  }
  ListeningStats withRating(int value) => ListeningStats(
      rating: value,
      playCount: playCount,
      skipCount: skipCount,
      listenedMs: listenedMs,
      lastPlayed: lastPlayed);
}

class ListeningRecord {
  const ListeningRecord(
      {required this.trackId,
      required this.occurrenceId,
      required this.outcome,
      required this.startedAt,
      required this.endedAt,
      required this.listenedMs});
  static const outcomes = {
    'started',
    'completed',
    'skipped',
    'stopped',
    'changed',
    'error',
    'closed',
    'deviceDeparture'
  };
  final String trackId, occurrenceId, outcome;
  final DateTime startedAt, endedAt;
  final int listenedMs;
  Map<String, dynamic> toJson() => {
        'trackId': trackId,
        'occurrenceId': occurrenceId,
        'outcome': outcome,
        'startedAt': startedAt.toIso8601String(),
        'endedAt': endedAt.toIso8601String(),
        'listenedMs': listenedMs
      };
  factory ListeningRecord.fromJson(Map<String, dynamic> j) {
    final r = ListeningRecord(
        trackId: j['trackId'] as String,
        occurrenceId: j['occurrenceId'] as String,
        outcome: j['outcome'] as String,
        startedAt: DateTime.parse(j['startedAt'] as String),
        endedAt: DateTime.parse(j['endedAt'] as String),
        listenedMs: j['listenedMs'] as int);
    if (!outcomes.contains(r.outcome) ||
        r.listenedMs < 0 ||
        r.endedAt.isBefore(r.startedAt)) {
      throw const FormatException('Invalid listening record');
    }
    return r;
  }
}

enum SmartField {
  title,
  artist,
  album,
  genre,
  year,
  rating,
  playCount,
  skipCount,
  lastPlayedDays,
  favorite,
  available
}

enum SmartOperator { contains, equals, atLeast, atMost, never }

enum SmartOrder { title, rating, playCount, lastPlayed }

class SmartRule {
  const SmartRule(this.field, this.operator, this.value);
  final SmartField field;
  final SmartOperator operator;
  final String value;
  static bool textField(SmartField f) => [
        SmartField.title,
        SmartField.artist,
        SmartField.album,
        SmartField.genre
      ].contains(f);
  static bool booleanField(SmartField f) =>
      f == SmartField.favorite || f == SmartField.available;
  static List<SmartOperator> operators(SmartField f) => textField(f)
      ? [SmartOperator.contains, SmartOperator.equals]
      : booleanField(f)
          ? [SmartOperator.equals]
          : f == SmartField.lastPlayedDays
              ? [
                  SmartOperator.atLeast,
                  SmartOperator.atMost,
                  SmartOperator.never
                ]
              : [
                  SmartOperator.atLeast,
                  SmartOperator.atMost,
                  SmartOperator.equals
                ];
  void validate() {
    if (!operators(field).contains(operator) || value.length > 500) {
      throw const FormatException('Invalid smart-list rule');
    }
    if (textField(field)) {
      if (value.trim().isEmpty) throw const FormatException('Enter rule text.');
    } else if (booleanField(field)) {
      if (value != 'true' && value != 'false') {
        throw const FormatException('Choose true or false.');
      }
    } else if (operator != SmartOperator.never) {
      final n = int.tryParse(value);
      if (n == null ||
          n < 0 ||
          n > 1000000000 ||
          (field == SmartField.rating && n > 5) ||
          (field == SmartField.year && n > 9999)) {
        throw const FormatException(
            'Enter a valid non-negative whole number. Ratings are 0–5.');
      }
    }
  }

  Map<String, dynamic> toJson() =>
      {'field': field.name, 'operator': operator.name, 'value': value};
  factory SmartRule.fromJson(Map<String, dynamic> j) {
    final r = SmartRule(
        SmartField.values.byName(j['field'] as String),
        SmartOperator.values.byName(j['operator'] as String),
        j['value'] as String);
    r.validate();
    return r;
  }
}

class SmartPlaylist {
  SmartPlaylist(
      {required this.id,
      required this.name,
      required Iterable<SmartRule> rules,
      this.matchAll = true,
      this.order = SmartOrder.title,
      this.limit = 1000})
      : rules = List.unmodifiable(rules);
  final String id, name;
  final List<SmartRule> rules;
  final bool matchAll;
  final SmartOrder order;
  final int limit;
  void validate() {
    if (id.isEmpty ||
        name.trim().isEmpty ||
        name.length > 100 ||
        name.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        rules.isEmpty ||
        rules.length > 16 ||
        limit < 1 ||
        limit > 100000) {
      throw const FormatException(
          'Use 1–16 rules, a name and a limit of 1–100000.');
    }
    for (final rule in rules) {
      rule.validate();
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'rules': rules.map((r) => r.toJson()).toList(),
        'matchAll': matchAll,
        'order': order.name,
        'limit': limit
      };
  factory SmartPlaylist.fromJson(Map<String, dynamic> j) {
    final p = SmartPlaylist(
        id: j['id'] as String,
        name: j['name'] as String,
        rules: (j['rules'] as List).map(
            (r) => SmartRule.fromJson(Map<String, dynamic>.from(r as Map))),
        matchAll: j['matchAll'] as bool,
        order: SmartOrder.values.byName(j['order'] as String),
        limit: j['limit'] as int);
    p.validate();
    return p;
  }
}
