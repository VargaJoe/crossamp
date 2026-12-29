// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as path;

import 'lyrics.dart';

String lyricTime(int milliseconds) {
  final ms = milliseconds.abs();
  return '${milliseconds < 0 ? '-' : ''}'
      '${(ms ~/ 60000).toString().padLeft(2, '0')}:'
      '${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}.'
      '${(ms % 1000).toString().padLeft(3, '0')}';
}

class DraftLine {
  const DraftLine(this.text, [this.timeMs, this.words = const []]);

  final String text;
  final int? timeMs;
  final List<LyricWord> words;

  DraftLine edit(String text, int? timeMs) =>
      this.text == text && this.timeMs == timeMs
          ? this
          : DraftLine(text, timeMs);
}

/// A mutable working copy, independent of the immutable imported document.
class LyricDraft {
  LyricDraft(LyricSheet? sheet)
      : metadata = sheet?.metadata ?? const {},
        lines = [
          if (sheet != null) ...[
            for (final cue in sheet.cues)
              DraftLine(cue.text, cue.timeMs, cue.words),
            for (final text in sheet.untimedText) DraftLine(text),
          ],
        ];

  final Map<String, String> metadata;
  final List<DraftLine> lines;

  /// Partial drafts can be saved and reopened after timing a prefix of a song.
  /// An exported LRC must have a timestamp on every line.
  String encode({required bool export}) {
    if (lines.isEmpty) throw const FormatException('Add a line first.');
    if (lines.length > LyricSheet.maxCues) {
      throw const FormatException('Lyrics exceed the 10,000 cue limit.');
    }
    final timed = lines.takeWhile((line) => line.timeMs != null).length;
    if ((export && timed != lines.length) ||
        lines.skip(timed).any((line) => line.timeMs != null)) {
      throw FormatException('Set a time for line ${timed + 1} first.');
    }
    // Emit in source order. Equal stamps retain insertion order. A positive
    // file offset keeps negative imported times representable without clipping.
    final indices = List.generate(timed, (i) => i)
      ..sort((a, b) {
        final order = lines[a].timeMs!.compareTo(lines[b].timeMs!);
        return order == 0 ? a.compareTo(b) : order;
      });
    final offset = timed == 0 ? 0 : math.max(0, -lines[indices.first].timeMs!);
    final result = StringBuffer();
    void add(String line) {
      if (line.contains(RegExp(r'[\r\n]')) ||
          utf8.encode(line).length > LyricSheet.maxLineBytes) {
        throw const FormatException(
            'Use one line of at most 16 KiB per entry.');
      }
      result.writeln(line);
      if (result.length > LyricSheet.maxBytes) {
        throw const FormatException('Lyrics exceed the 1 MiB UTF-8 limit.');
      }
    }

    for (final entry in metadata.entries) {
      if (entry.key != 'offset') add('[${entry.key}:${entry.value}]');
    }
    if (offset > 0) add('[offset:$offset]');
    var next = 0;
    for (final index in indices) {
      final line = lines[index];
      final stamp = '[${lyricTime(line.timeMs! + offset)}]';
      final words = line.words;
      while (next < timed && lines[indices[next]].timeMs == line.timeMs) {
        next++;
      }
      final overlaps = words.isNotEmpty &&
          next < timed &&
          words.last.endMs > lines[indices[next]].timeMs!;
      final content = words.isEmpty || overlaps
          ? line.text
          : '${words.map((word) => '<${lyricTime(word.startMs + offset)}>${word.text}').join()}'
              '<${lyricTime(words.last.endMs + offset)}>';
      add('$stamp$content');
    }
    for (final line in lines.skip(timed)) {
      add(line.text);
    }
    final text = result.toString();
    // Catch tag-like text that would silently alter another line or offset.
    final parsed = LyricSheet.parse(utf8.encode(text));
    if (parsed.cues.length != timed ||
        parsed.untimedText.length != lines.length - timed ||
        indices.asMap().entries.any((entry) {
          final line = lines[entry.value];
          final cue = parsed.cues[entry.key];
          return cue.timeMs != line.timeMs || cue.text != line.text;
        }) ||
        parsed.untimedText
            .asMap()
            .entries
            .any((entry) => entry.value != lines[timed + entry.key].text)) {
      throw const FormatException(
          'Check for empty untimed lines or text that looks like an LRC tag.');
    }
    return text;
  }
}

/// The desktop picker only chooses a path. Never grant overwrite permission,
/// even if the native dialog offered an overwrite prompt.
Future<void> writeNewLrc(String destination, String text) async {
  final file = File(path.extension(destination).toLowerCase() == '.lrc'
      ? destination
      : '$destination.lrc');
  if (Platform.isWindows && path.basename(file.path).contains(':')) {
    throw const FormatException('Choose a new LRC filename.');
  }
  await file.create(exclusive: true);
  await file.writeAsBytes(utf8.encode(text), flush: true);
}

Future<bool> exportNewLrc(String text) async {
  // Android uses ACTION_CREATE_DOCUMENT. The provider creates a new document
  // and writes the supplied bytes. Its result is not a writable local path.
  final android = Platform.isAndroid;
  final destination = await FilePicker.platform.saveFile(
      dialogTitle: 'Export a new LRC',
      fileName: 'lyrics-edited.lrc',
      type: android ? FileType.any : FileType.custom,
      allowedExtensions: android ? null : ['lrc'],
      bytes: android ? utf8.encode(text) : null);
  if (destination == null) return false;
  if (!android) await writeNewLrc(destination, text);
  return true;
}
