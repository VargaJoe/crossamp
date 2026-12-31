// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/karaoke/lyrics.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _source = '[00:01]<00:01.2>Ősz  <00:01.500>🎵<00:02>\r\n'
    '[00:01]<00:01:35>Fény<00:01.65>\r\n'
    '[00:02]Next\r\n[offset:250]';

LyricSheet _parse(String text) => LyricSheet.parse(utf8.encode(text));

void main() {
  test('explicit boundaries survive UTF-8, document-wide offset and K1 reload',
      () async {
    final root = await Directory.systemTemp.createTemp('crossamp-words-');
    addTearDown(() => root.delete(recursive: true));
    final file = await File('${root.path}/song.wav').writeAsBytes([1, 2, 3]);
    final song = await KaraokeRepository(root)
        .importLyrics(file.path, utf8.encode(_source), 'test.lrc');
    final reloaded = await KaraokeRepository(root).lookup(file.path);
    expect(reloaded!.toJson(), song.toJson());
    final sheet = reloaded.sheet;
    expect(sheet.originalText, _source);
    expect(sheet.warnings, isEmpty);
    final line = sheet.cues.first;
    expect(line.timeMs, 750);
    expect(line.text, 'Ősz  🎵');
    expect(line.words.map((word) => (word.startMs, word.endMs, word.text)),
        [(950, 1250, 'Ősz  '), (1250, 1750, '🎵')]);
    expect(() => line.words.clear(), throwsUnsupportedError);
    expect(sheet.cues.last.words, isEmpty);
    final fromK1 = LyricSheet.fromJson({
      'version': 1,
      'originalText': _source,
      'cues': [
        {'timeMs': -100, 'text': 'stale'}
      ],
    });
    expect(fromK1.toJson(), sheet.toJson());
  });

  test('missing, malformed and ambiguous boundaries stay line-only', () {
    for (final example in [
      '[00:01]<00:01>A<00:02>B',
      '[00:01]A<00:02>B<00:03>',
      '[00:01]<00:01>AB<00:01>',
      '[00:01]<00:02>A<00:01>B<00:03>',
      '[00:01]<00:00>A<00:02>B<00:03>',
      '[00:01]<00:01>A<00:61>B<00:03>',
      '[00:01]<00:01>A<00:01.1234>B<00:03>',
      '[00:01]<00:01>A<00:02><00:03>B<00:04>',
      '[00:01][00:05]<00:01>A<00:02>B<00:03>',
    ]) {
      final sheet = _parse(example);
      expect(sheet.originalText, example);
      expect(sheet.warnings.single, contains('word timing'), reason: example);
      for (final cue in sheet.cues) {
        expect(cue.words, isEmpty, reason: example);
        expect(cue.text, 'AB');
      }
    }
  });

  test('sorted next line bounds all simultaneous parts independently', () {
    final sheet = _parse('[00:02]next\n'
        '[00:01]<00:01>too long<00:02.001>\n'
        '[00:01]<00:01>valid<00:02>\n[offset:1500]');
    expect(sheet.cues.first.words, isEmpty);
    expect(sheet.cues[1].words.single.startMs, -500);
    expect(sheet.cues[1].words.single.endMs, 500);
    expect(sheet.warnings.last, contains('Line 2'));
  });

  test('plain, mixed and ordinary LRC never infer words', () {
    final sheet = _parse('[ar:Band]\nTitle\n\n[00:02]a <chorus>\n'
        '[00:03]two words\n<00:05>untimed<00:06>');
    expect(sheet.untimedText, ['Title', '<00:05>untimed<00:06>']);
    expect(sheet.cues.first.text, 'a <chorus>');
    expect(sheet.cues.every((line) => line.words.isEmpty), isTrue);
    expect(_parse('untimed').cues, isEmpty);
  });

  test('window data must agree with the entire line and its boundaries', () {
    final first = {'startMs': 100, 'endMs': 200, 'text': 'a'};
    final last = {'startMs': 200, 'endMs': 300, 'text': 'b'};
    for (final data in [
      [
        first,
        {...last, 'text': 'c'}
      ],
      [
        first,
        {...last, 'startMs': 190}
      ],
      [
        first,
        {...last, 'endMs': 301}
      ],
      [
        first,
        {...last, 'endMs': '300'}
      ],
      [first],
      [last, first],
    ]) {
      expect(LyricWord.fromSnapshot(data, 'ab', 100, 300), isEmpty);
    }
  });

  for (final fullscreen in [false, true]) {
    testWidgets('source-time word boundaries on stage fullscreen=$fullscreen',
        (tester) async {
      final sheet = jsonDecode(jsonEncode(_parse(_source).toJson()));
      var sequence = 0;
      Future<void> check(int position, List<String> expected,
          {int generation = 1, bool valid = true}) async {
        await tester.pumpWidget(MaterialApp(
            home: Scaffold(
                body: KaraokeContent(
          stageOnly: true,
          fullscreen: fullscreen,
          onCommand: (_, __) async {},
          snapshot: {
            'active': true,
            'track': {'id': 'song', 'title': 'Song'},
            'song': {'assetId': 'lyrics', 'sheet': sheet, 'delayMs': 100},
            'displayDelayMs': -50,
            'timeline': {
              'sequence': ++sequence,
              'generation': generation,
              'valid': valid,
              'positionMs': position,
              'advancing': false,
              'status': 'paused',
            },
          },
        ))));
        final current = find.byKey(const ValueKey('karaoke-current'));
        if (!valid) {
          expect(current, findsNothing);
          return;
        }
        final line = tester.widget<Text>(current);
        final rich = line.textSpan as TextSpan?;
        expect(line.data ?? rich!.toPlainText(),
            position < 1800 ? 'Ősz  🎵\nFény' : 'Next');
        final active = rich?.children
            ?.whereType<TextSpan>()
            .where((s) => s.style?.backgroundColor == CrossAmpTheme.accent)
            .map((s) => s.text);
        expect(active ?? const [], expected, reason: 'position $position');
      }

      await check(999, []);
      await check(1000, ['Ősz']);
      await check(1150, ['Ősz', 'Fény']);
      await check(1300, ['🎵', 'Fény']);
      await check(1450, ['🎵']);
      await check(1800, []);
      await check(1300, [], generation: 2, valid: false);
      await check(1000, ['Ősz'], generation: 3);
    });
  }
}
