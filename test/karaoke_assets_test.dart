import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/karaoke/lyrics.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('bounded UTF-8 and LRC lyrics', () {
    test('positive imported offset advances all timestamps, including below 0',
        () async {
      final source =
          await File('test/fixtures/karaoke/offset-positive-advances.lrc')
              .readAsBytes();
      final sheet = LyricSheet.parse(source);
      expect(sheet.cues.map((cue) => cue.timeMs), [-300, 500, 1500]);
      expect(sheet.cues.map((cue) => cue.text),
          ['Before zero', 'Repeated line', 'Repeated line']);
      expect(sheet.metadata['offset'], '+500');
      expect(sheet.warnings, isEmpty);
    });

    test('BOM, Unicode, line endings and exact originals survive JSON', () {
      const text = '\ufeff[ar:Őrült énekes]\r\n[00:01.2]árvíztűrő 🎵\r\n';
      final sheet = LyricSheet.parse(utf8.encode(text));
      expect(sheet.originalText, text);
      expect(sheet.cues.single.timeMs, 1200);
      expect(sheet.cues.single.text, 'árvíztűrő 🎵');
      expect(sheet.metadata['ar'], 'Őrült énekes');
      final roundTrip = LyricSheet.fromJson(
          jsonDecode(jsonEncode(sheet.toJson())) as Map<String, dynamic>);
      expect(roundTrip.toJson(), sheet.toJson());
      expect(() => sheet.cues.clear(), throwsUnsupportedError);
      expect(() => sheet.metadata.clear(), throwsUnsupportedError);
    });

    test('multiple timestamps, duplicates and ties keep deterministic order',
        () {
      final sheet = LyricSheet.parse(
          utf8.encode('[00:02]second\n[00:01.01][00:02:000]first\n'
              '[00:02.000]second\n[00:02]last\n[offset:-250]'));
      expect(
          sheet.cues.map((cue) => cue.timeMs), [1260, 2250, 2250, 2250, 2250]);
      expect(sheet.cues.map((cue) => cue.text),
          ['first', 'second', 'first', 'second', 'last']);
      expect(sheet.warnings, contains('Out-of-order timestamps were sorted.'));
    });

    test('malformed tags warn without destroying original or valid lines', () {
      const original = '[00:61]bad seconds\n[00:01.1234]bad fraction\n'
          '[00:02.00]valid\n[00:03]next[not a tag]\n'
          '[offset:abc]\n[00:04broken\nplain text';
      final sheet = LyricSheet.parse(utf8.encode(original));
      expect(sheet.originalText, original);
      expect(sheet.cues.map((cue) => cue.timeMs), [2000, 3000]);
      expect(sheet.cues.last.text, 'next[not a tag]');
      expect(
          sheet.warnings.any((warning) => warning.contains('invalid LRC tag')),
          isTrue);
      expect(
          sheet.warnings
              .any((warning) => warning.contains('invalid LRC offset')),
          isTrue);
      expect(
          sheet.warnings.any((warning) => warning.contains('unclosed LRC tag')),
          isTrue);
      expect(sheet.warnings.any((warning) => warning.contains('untimed text')),
          isTrue);
    });

    test('plain lyrics stay untimed, including empty lines and Unicode', () {
      const text = 'Első sor\n\nSecond line 🎶\n';
      final sheet = LyricSheet.parse(utf8.encode(text));
      expect(sheet.timed, isFalse);
      expect(sheet.cues, isEmpty);
      expect(sheet.originalText, text);
      expect(sheet.warnings, isEmpty);
      expect(LyricSheet.parse([]).timed, isFalse);
    });

    test('uses the last valid document-wide offset regardless of position', () {
      final sheet = LyricSheet.parse(utf8.encode(
          '[offset:100]\n[00:01]line\n[offset:-500]\n[offset:invalid]'));
      expect(sheet.cues.single.timeMs, 1500);
      expect(sheet.metadata['offset'], '-500');
      expect(sheet.warnings.single, contains('invalid LRC offset'));
    });

    test('rejects malformed UTF-8 and exceeds byte, line and cue limits', () {
      expect(() => LyricSheet.parse([0xc3, 0x28]), throwsFormatException);
      expect(() => LyricSheet.parse(List.filled(LyricSheet.maxBytes + 1, 10)),
          throwsFormatException);
      expect(
          () => LyricSheet.parse(
              utf8.encode('é' * (LyricSheet.maxLineBytes ~/ 2 + 1))),
          throwsFormatException);
      expect(
          () => LyricSheet.parse(
              utf8.encode('[00:01]x\n' * (LyricSheet.maxCues + 1))),
          throwsFormatException);
      final maximumCues =
          LyricSheet.parse(utf8.encode('[00:01]x\n' * LyricSheet.maxCues));
      expect(maximumCues.cues, hasLength(LyricSheet.maxCues));
      expect(LyricSheet.parse(utf8.encode('a' * LyricSheet.maxLineBytes)).timed,
          isFalse);
    });

    test('untrusted JSON cannot supply fabricated timing', () {
      final sheet = LyricSheet.fromJson({
        'version': 1,
        'originalText': 'plain lyrics',
        'cues': [
          {'timeMs': 1000, 'text': 'invented'},
        ],
      });
      expect(sheet.timed, isFalse);
      expect(() => LyricSheet.fromJson({'version': 2, 'originalText': ''}),
          throwsFormatException);
    });

    test('pathological malformed input has bounded warnings', () {
      final sheet = LyricSheet.parse(utf8.encode('[bad]\n' * 10000));
      expect(sheet.warnings, hasLength(201));
      expect(sheet.warnings.last, 'Further lyric warnings were omitted.');
    });
  });

  group('private karaoke repository', () {
    late Directory temporary;
    late Directory support;
    late File recording;
    late KaraokeRepository repository;
    final original = utf8.encode('\ufeff[00:01]Helló 🎵\r\n');

    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('crossamp-karaoke-');
      support = Directory(p.join(temporary.path, 'private'));
      recording = File(p.join(temporary.path, 'recording.mp3'));
      await recording.writeAsBytes(List.generate(128000, (i) => i % 251));
      repository = KaraokeRepository(support);
    });

    tearDown(() async {
      await temporary.delete(recursive: true);
    });

    Future<List<File>> records() async =>
        Directory(p.join(support.path, 'karaoke-v1', 'recordings'))
            .list()
            .where((entry) => entry is File && entry.path.endsWith('.json'))
            .cast<File>()
            .toList();

    test('offline restart and identical recordings share content identity',
        () async {
      final before = await recording.readAsBytes();
      final song = await repository.importLyrics(
          recording.path, original, 'Lyrics ének.lrc');
      expect(song.recordingId, 'sha256:${sha256.convert(before)}');
      expect(song.assetId, 'sha256:${sha256.convert(original)}');
      final duplicate =
          await recording.copy(p.join(temporary.path, 'copy.mp3'));
      final adjusted = await repository.setDelay(song.recordingId, 126);
      expect(adjusted.delayMs, 150);
      final restarted = KaraokeRepository(support);
      final recovered = await restarted.lookup(duplicate.path);
      expect(recovered!.toJson(), adjusted.toJson());
      expect(await recording.readAsBytes(), before);
      final storedOriginal = File(p.join(support.path, 'karaoke-v1', 'assets',
          '${song.assetId.substring(7)}.utf8'));
      expect(await storedOriginal.readAsBytes(), original);
      expect(await File(p.join(support.path, 'player.json')).exists(), isFalse);
    });

    test('a changed recording does not inherit an old fingerprint or delay',
        () async {
      final previous =
          await repository.importLyrics(recording.path, original, 'a');
      await repository.setDelay(previous.recordingId, 1500);
      final changed = await recording.readAsBytes();
      changed[0] ^= 1;
      await recording.writeAsBytes(changed, flush: true);
      await recording.setLastModified(DateTime.utc(2030));
      expect(await repository.lookup(recording.path), isNull);
      final next = await repository.importLyrics(recording.path, original, 'b');
      expect(next.recordingId, isNot(previous.recordingId));
      expect(next.delayMs, 0);
      expect(next.assetId, previous.assetId);
    });

    test('delays clamp and snap and survive replacement and restart', () async {
      final song = await repository.importLyrics(recording.path, original, 'a');
      expect((await repository.setDelay(song.recordingId, -26)).delayMs, -50);
      expect((await repository.setDelay(song.recordingId, -100001)).delayMs,
          -10000);
      expect(
          (await repository.setDelay(song.recordingId, 100001)).delayMs, 10000);
      final replaced = await repository.importLyrics(
          recording.path, utf8.encode('plain text'), 'plain.txt');
      expect(replaced.sheet.timed, isFalse);
      expect(replaced.delayMs, 10000);
      expect((await KaraokeRepository(support).lookup(recording.path))!.delayMs,
          10000);
      final unchangedCount = (await records()).length;
      await repository.setDelay(song.recordingId, 10000);
      expect((await records()).length, unchangedCount);
    });

    test('incomplete staging and malformed newest revision recover on restart',
        () async {
      final first =
          await repository.importLyrics(recording.path, original, 'a');
      final accepted = await repository.setDelay(first.recordingId, 500);
      final folder = p.join(support.path, 'karaoke-v1', 'recordings');
      final hex = first.recordingId.substring(7);
      await File(p.join(folder, '$hex.3.json')).writeAsString('{incomplete');
      await File(p.join(folder, '$hex.4.json.interrupted.tmp'))
          .writeAsString('{incomplete');
      final restarted = KaraokeRepository(support);
      expect((await restarted.lookup(recording.path))!.toJson(),
          accepted.toJson());
      expect((await restarted.setDelay(first.recordingId, 750)).delayMs, 750);
      expect(await File(p.join(folder, '$hex.4.json')).exists(), isTrue);
      expect((await KaraokeRepository(support).lookup(recording.path))!.delayMs,
          750);
    });

    test('missing newer asset falls back to a previously accepted original',
        () async {
      final first =
          await repository.importLyrics(recording.path, original, 'first');
      final newer = await repository.importLyrics(
          recording.path, utf8.encode('[00:02]new'), 'newer');
      for (var delay = 50; delay <= 500; delay += 50) {
        await repository.setDelay(first.recordingId, delay);
      }
      await File(p.join(support.path, 'karaoke-v1', 'assets',
              '${newer.assetId.substring(7)}.utf8'))
          .delete();
      final recovered = await KaraokeRepository(support).lookup(recording.path);
      expect(recovered!.assetId, first.assetId);
      expect(recovered.sheet.originalText, first.sheet.originalText);
      expect(
          await File(p.join(support.path, 'karaoke-v1', 'assets',
                  '${first.assetId.substring(7)}.utf8'))
              .exists(),
          isTrue);
    });

    test('failed imports leave accepted state and original recording intact',
        () async {
      final accepted =
          await repository.importLyrics(recording.path, original, 'a');
      await expectLater(repository.importLyrics(recording.path, [0xff], 'bad'),
          throwsFormatException);
      await expectLater(
          repository.importLyrics(p.join(temporary.path, 'missing'),
              utf8.encode('text'), 'missing'),
          throwsA(isA<FileSystemException>()));
      expect((await repository.lookup(recording.path))!.toJson(),
          accepted.toJson());
      expect(await records(), hasLength(1));
    });

    test('damaged original is never overwritten by a repeated import',
        () async {
      final accepted =
          await repository.importLyrics(recording.path, original, 'a');
      final asset = File(p.join(support.path, 'karaoke-v1', 'assets',
          '${accepted.assetId.substring(7)}.utf8'));
      await asset.writeAsString('damaged');
      final restarted = KaraokeRepository(support);
      await expectLater(
          restarted.importLyrics(recording.path, original, 'again'),
          throwsFormatException);
      expect(await asset.readAsString(), 'damaged');
      expect(await records(), hasLength(1));
    });

    test(
        'cancellation rejects queued and active work without persisting a song',
        () async {
      final cancelled = KaraokeCancellationToken()..cancel();
      await expectLater(
          repository.lookup(recording.path, cancellation: cancelled),
          throwsA(isA<KaraokeCancelledException>()));
      final large = File(p.join(temporary.path, 'large.mp3'));
      final handle = await large.open(mode: FileMode.write);
      await handle.truncate(128 * 1024 * 1024);
      await handle.close();
      final token = KaraokeCancellationToken();
      final operation = repository
          .importLyrics(large.path, original, 'cancelled', cancellation: token);
      Timer(const Duration(milliseconds: 20), token.cancel);
      await expectLater(operation, throwsA(isA<KaraokeCancelledException>()));
      expect(token.isCancelled, isTrue);
      expect(await records(), isEmpty);
      // A rejected operation does not poison the serialization lane.
      expect(
          (await repository.importLyrics(recording.path, original, 'next'))
              .sheet
              .timed,
          isTrue);
    });

    test('concurrent API callers serialize revisions deterministically',
        () async {
      final song = await repository.importLyrics(recording.path, original, 'a');
      final results = await Future.wait([
        repository.setDelay(song.recordingId, 250),
        repository.setDelay(song.recordingId, 500),
        repository.setDelay(song.recordingId, 750),
      ]);
      expect(results.map((song) => song.delayMs), [250, 500, 750]);
      expect((await KaraokeRepository(support).lookup(recording.path))!.delayMs,
          750);
      expect(await records(), hasLength(3));
    });
  });
}
