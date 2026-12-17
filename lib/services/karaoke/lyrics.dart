// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:convert';

/// One whole lyric line. K1 deliberately has no inferred word timing.
class LyricCue {
  const LyricCue({required this.timeMs, required this.text});

  /// Imported LRC offsets are already applied. This can be negative when an
  /// offset advances a line before the start of the recording.
  final int timeMs;
  final String text;
}

/// A bounded, UTF-8 plain-text or line-timed LRC document.
class LyricSheet {
  LyricSheet._({
    required this.originalText,
    required List<LyricCue> cues,
    required List<String> warnings,
    required Map<String, String> metadata,
  })  : cues = List.unmodifiable(cues),
        warnings = List.unmodifiable(warnings),
        metadata = Map.unmodifiable(metadata);

  static const maxBytes = 1024 * 1024;
  static const maxCues = 10000;
  static const maxLineBytes = 16 * 1024;
  static const _maxWarnings = 200;

  /// Exact decoded input, including an initial BOM and original line endings.
  final String originalText;
  final List<LyricCue> cues;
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
    final rawCues = <({int timeMs, String text, int order})>[];
    final untimedLines = <int>[];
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
        final text = line.substring(cursor);
        for (final time in timestamps) {
          rawCues.add((timeMs: time, text: text, order: rawCues.length));
        }
      } else if ((!sawTag ? line : line.substring(cursor)).trim().isNotEmpty &&
          untimedLines.length <= _maxWarnings) {
        untimedLines.add(lineNumber);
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
    if (omittedWarnings) warnings.add('Further lyric warnings were omitted.');
    return LyricSheet._(
      originalText: original,
      cues: [
        for (final cue in rawCues)
          LyricCue(timeMs: cue.timeMs - offset, text: cue.text),
      ],
      warnings: warnings,
      metadata: metadata,
    );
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

  Map<String, dynamic> toJson() => {
        'version': 1,
        'originalText': originalText,
        'cues': [
          for (final cue in cues) {'timeMs': cue.timeMs, 'text': cue.text},
        ],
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
