// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';

/// A marked fragment between two explicit source times, including spacing.
class LyricWord {
  const LyricWord._(this.startMs, this.endMs, this.text);

  final int startMs, endMs;
  final String text;

  /// Window snapshots carry derived intervals. Reject the entire timing
  /// run if its boundaries or text disagree with the displayed line.
  static List<LyricWord> fromSnapshot(
      Object? data, String text, num lineMs, num? nextMs) {
    if (data is! List || data.isEmpty || data.length > text.length) {
      return const [];
    }
    final words = <LyricWord>[];
    var cursor = 0;
    for (final item in data) {
      if (item is! Map) return const [];
      final start = item['startMs'];
      final end = item['endMs'];
      final part = item['text'];
      if (start is! int ||
          end is! int ||
          start < lineMs ||
          end <= start ||
          (nextMs != null && end > nextMs) ||
          (words.isNotEmpty && start != words.last.endMs) ||
          part is! String ||
          part.trim().isEmpty ||
          !text.startsWith(part, cursor)) {
        return const [];
      }
      words.add(LyricWord._(start, end, part));
      cursor += part.length;
    }
    return cursor == text.length ? List.unmodifiable(words) : const [];
  }
}

/// One lyric line, optionally carrying explicit enhanced LRC boundaries.
class LyricCue {
  const LyricCue(
      {required this.timeMs, required this.text, this.words = const []});

  /// Imported LRC offsets are already applied. This can be negative when an
  /// offset advances a line before the start of the recording.
  final int timeMs;
  final String text;
  final List<LyricWord> words;
}

/// A bounded, UTF-8 plain-text or line-timed LRC document.
class LyricSheet {
  LyricSheet._({
    required this.originalText,
    required List<LyricCue> cues,
    required List<String> untimedText,
    required List<String> warnings,
    required Map<String, String> metadata,
  })  : cues = List.unmodifiable(cues),
        untimedText = List.unmodifiable(untimedText),
        warnings = List.unmodifiable(warnings),
        metadata = Map.unmodifiable(metadata);

  static const maxBytes = 1024 * 1024;
  static const maxCues = 10000;
  static const maxLineBytes = 16 * 1024;
  static const _maxWarnings = 200;

  /// Exact decoded input, including an initial BOM and original line endings.
  final String originalText;
  final List<LyricCue> cues;

  /// Nonblank lines without a line timestamp, in file order, for editing.
  final List<String> untimedText;
  final List<String> warnings;
  final Map<String, String> metadata;
  bool get timed => cues.isNotEmpty;

  /// Accepts strict UTF-8, optionally with a UTF-8 BOM. Supports [mm:ss],
  /// [mm:ss.f], [mm:ss.ff], [mm:ss.fff], and the common colon-fraction variant.
  /// Every leading timestamp makes a separate cue, including duplicates.
  ///
  /// The LRC [offset:N] convention is positive-advances: each normalized cue is
  /// timestamp - N milliseconds. The last valid offset applies to the whole
  /// document, even when it appears after the lyric lines. The repository's
  /// user delay is separate and positive-delays; it never rewrites this text.
  static LyricSheet parse(List<int> bytes) {
    if (bytes.length > maxBytes) {
      throw const FormatException('Lyrics exceed the 1 MiB UTF-8 limit.');
    }
    final hasBom = bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf;
    final decoded = utf8.decode(bytes, allowMalformed: false);
    // Dart's UTF-8 decoder consumes the first BOM. Retain it in the original.
    final original = hasBom ? '\ufeff$decoded' : decoded;
    final lines = const LineSplitter().convert(decoded);
    final warnings = <String>[];
    final metadata = <String, String>{};
    final rawCues = <({
      int timeMs,
      String text,
      int order,
      int line,
      List<LyricWord> words
    })>[];
    final untimedLines = <int>[];
    final untimedText = <String>[];
    var offset = 0;
    var omittedWarnings = false;

    void warn(String message) {
      if (warnings.length < _maxWarnings) {
        warnings.add(message);
      } else {
        omittedWarnings = true;
      }
    }

    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final line = lines[lineIndex];
      if (utf8.encode(line).length + (lineIndex == 0 && hasBom ? 3 : 0) >
          maxLineBytes) {
        throw FormatException('Lyric line ${lineIndex + 1} exceeds 16 KiB.');
      }
      final lineNumber = lineIndex + 1;
      var cursor = 0;
      while (cursor < line.length &&
          (line.codeUnitAt(cursor) == 32 || line.codeUnitAt(cursor) == 9)) {
        cursor++;
      }
      final timestamps = <int>[];
      var sawTag = false;
      while (cursor < line.length && line[cursor] == '[') {
        final end = line.indexOf(']', cursor + 1);
        if (end == -1) {
          warn('Line $lineNumber: unclosed LRC tag.');
          break;
        }
        final tag = line.substring(cursor + 1, end).trim();
        final timestamp = _timestamp(tag);
        if (timestamp != null) {
          timestamps.add(timestamp);
        } else {
          final match = _metadataTag.firstMatch(tag);
          if (match != null) {
            final key = match[1]!.toLowerCase();
            final value = match[2]!;
            if (key == 'offset') {
              final parsedOffset = int.tryParse(value.trim());
              if (parsedOffset == null || parsedOffset.abs() > 86400000) {
                warn('Line $lineNumber: invalid LRC offset.');
              } else {
                offset = parsedOffset;
                metadata[key] = value;
              }
            } else {
              metadata[key] = value;
            }
          } else {
            warn('Line $lineNumber: invalid LRC tag [$tag].');
          }
        }
        sawTag = true;
        cursor = end + 1;
      }
      if (timestamps.isNotEmpty) {
        if (rawCues.length + timestamps.length > maxCues) {
          throw const FormatException('Lyrics exceed the 10,000 cue limit.');
        }
        var text = line.substring(cursor);
        var words = const <LyricWord>[];
        if (_inlineTag.hasMatch(text)) {
          if (timestamps.length == 1) {
            words = _parseWords(text.trim(), timestamps.single);
          }
          if (words.isEmpty) {
            warn('Line $lineNumber: invalid or ambiguous word timing ignored.');
            text = text.replaceAll(_inlineTag, '');
          } else {
            text = words.map((word) => word.text).join();
          }
        }
        for (final time in timestamps) {
          rawCues.add((
            timeMs: time,
            text: text,
            order: rawCues.length,
            line: lineNumber,
            words: words
          ));
        }
      } else {
        final text = sawTag ? line.substring(cursor) : line;
        if (text.trim().isNotEmpty) {
          untimedText.add(text);
          if (untimedLines.length <= _maxWarnings) untimedLines.add(lineNumber);
        }
      }
    }

    if (rawCues.isNotEmpty) {
      for (final line in untimedLines) {
        warn('Line $line: untimed text is preserved in the original lyrics.');
      }
      var previous = -1;
      var outOfOrder = false;
      for (final cue in rawCues) {
        if (cue.timeMs < previous) outOfOrder = true;
        previous = cue.timeMs;
      }
      if (outOfOrder) warn('Out-of-order timestamps were sorted.');
    }
    rawCues.sort((a, b) {
      final byTime = a.timeMs.compareTo(b.timeMs);
      return byTime != 0 ? byTime : a.order.compareTo(b.order);
    });
    // Validate against the next distinct line after sorting. Simultaneous
    // lines (e.g. harmony) share the same upper bound.
    final cues = <LyricCue>[];
    var next = 0;
    for (final cue in rawCues) {
      while (next < rawCues.length && rawCues[next].timeMs == cue.timeMs) {
        next++;
      }
      var words = const <LyricWord>[];
      if (cue.words.isNotEmpty) {
        if (next < rawCues.length &&
            cue.words.last.endMs > rawCues[next].timeMs) {
          warn(
              'Line ${cue.line}: word timing crosses the next cue and was ignored.');
        } else {
          words = List.unmodifiable([
            for (final word in cue.words)
              LyricWord._(
                  word.startMs - offset, word.endMs - offset, word.text),
          ]);
        }
      }
      cues.add(
          LyricCue(timeMs: cue.timeMs - offset, text: cue.text, words: words));
    }
    if (omittedWarnings) warnings.add('Further lyric warnings were omitted.');
    return LyricSheet._(
      originalText: original,
      cues: cues,
      untimedText: untimedText,
      warnings: warnings,
      metadata: metadata,
    );
  }

  static final _inlineTag = RegExp(r'<(\d+:[^<>]*)>');

  /// Each pair of consecutive marks bounds one nonblank fragment. Neither
  /// the line timestamp nor the following line can supply a missing mark.
  static List<LyricWord> _parseWords(String text, int lineMs) {
    final words = <LyricWord>[];
    var cursor = 0;
    int? previous;
    for (final tag in _inlineTag.allMatches(text)) {
      final time = _timestamp(tag[1]!);
      if (time == null || time < lineMs) return const [];
      if (previous == null) {
        if (tag.start != 0) return const [];
      } else {
        var part = text.substring(cursor, tag.start);
        if (words.isEmpty) part = part.trimLeft();
        if (tag.end == text.length) part = part.trimRight();
        if (time <= previous ||
            part.trim().isEmpty ||
            part.contains('<') ||
            part.contains('>')) {
          return const [];
        }
        words.add(LyricWord._(previous, time, part));
      }
      previous = time;
      cursor = tag.end;
    }
    return cursor == text.length ? words : const [];
  }

  static final _metadataTag = RegExp(r'^([A-Za-z][A-Za-z0-9_-]*):(.*)$');
  static final _timestampTag = RegExp(r'^(\d+):([0-5]?\d)(?:[.:](\d{1,3}))?$');

  static int? _timestamp(String tag) {
    final match = _timestampTag.firstMatch(tag);
    if (match == null) return null;
    final minutes = int.tryParse(match[1]!);
    if (minutes == null || minutes > 1000000) return null;
    final fraction = match[3];
    return minutes * 60000 +
        int.parse(match[2]!) * 1000 +
        (fraction == null ? 0 : int.parse(fraction.padRight(3, '0')));
  }

  // Operator and stage snapshots reuse the same immutable cue data.
  late final _cueData = List<Map<String, dynamic>>.unmodifiable([
    for (final cue in cues)
      Map<String, dynamic>.unmodifiable({
        'timeMs': cue.timeMs,
        'text': cue.text,
        if (cue.words.isNotEmpty)
          'words': List<Map<String, dynamic>>.unmodifiable([
            for (final word in cue.words)
              Map<String, dynamic>.unmodifiable({
                'startMs': word.startMs,
                'endMs': word.endMs,
                'text': word.text,
              }),
          ]),
      }),
  ]);

  Map<String, dynamic> toJson() => {
        'version': 1,
        'originalText': originalText,
        'cues': _cueData,
        'warnings': warnings,
        'metadata': metadata,
      };

  /// Derived fields are recomputed from bounded original text, rather than
  /// trusting persisted cue positions, warnings, or metadata.
  factory LyricSheet.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1 || json['originalText'] is! String) {
      throw const FormatException('Unsupported lyric document.');
    }
    final original = json['originalText'] as String;
    if (original.length > maxBytes) {
      throw const FormatException('Lyrics exceed the 1 MiB UTF-8 limit.');
    }
    return LyricSheet.parse(utf8.encode(original));
  }
}
