import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/karaoke/lrclib_client.dart';
import 'package:cross_amp/services/karaoke/lyrics.dart';
import 'package:path/path.dart' as p;

/// Explicit opt-in real HTTPS → exact LRC → durable offline lookup proof.
/// Uses a fresh fixture profile and a fixed public query, never the user's library.
Future<void> main(List<String> args) async {
  if (Platform.environment['CROSSAMP_TEST'] != 'true' ||
      args.length != 1 ||
      !p.isAbsolute(args.single)) {
    throw StateError(
        'Set CROSSAMP_TEST=true and supply one fresh absolute output directory.');
  }
  final directory = Directory(args.single);
  if (await directory.exists()) {
    throw StateError('Refusing an existing profile.');
  }
  await directory.create(recursive: true);
  final recording = File(p.join(directory.path, 'owned-reference.wav'));
  // A generated 1-second silent PCM WAV identifies only this disposable fixture.
  final data = List<int>.filled(16000, 0);
  List<int> le(int n, int bytes) =>
      List.generate(bytes, (i) => (n >> (8 * i)) & 255);
  await recording.writeAsBytes([
    ...ascii.encode('RIFF'),
    ...le(36 + data.length, 4),
    ...ascii.encode('WAVEfmt '),
    ...le(16, 4),
    ...le(1, 2),
    ...le(1, 2),
    ...le(8000, 4),
    ...le(16000, 4),
    ...le(2, 2),
    ...le(16, 2),
    ...ascii.encode('data'),
    ...le(data.length, 4),
    ...data,
  ], flush: true);
  final client = LrclibClient();
  final report = <String, dynamic>{
    'passed': false,
    'query': 'twinkle twinkle little star',
    'provider': 'https://lrclib.net',
    'personalLibraryRead': false,
    'audioUploaded': false,
    'physicalUiAcceptance': false
  };
  try {
    final results = await client.search(report['query'] as String);
    final candidate = results
        .where((entry) =>
            entry.hasSyncedLyrics &&
            !entry.instrumental &&
            LyricSheet.parse(utf8.encode(entry.syncedLyrics!)).timed)
        .firstOrNull;
    if (candidate == null) {
      throw StateError('Live provider returned no timed result.');
    }
    final preview = candidate;
    final bytes = utf8.encode(preview.syncedLyrics!);
    final root = Directory(p.join(directory.path, 'karaoke'));
    final saved = await KaraokeRepository(root)
        .importLyrics(recording.path, bytes, 'LRCLIB-${preview.id}.lrc');
    client.dispose();
    final offline = await KaraokeRepository(root).lookup(recording.path);
    if (offline?.sheet.originalText != preview.syncedLyrics ||
        offline?.recordingId != saved.recordingId ||
        offline?.assetId != saved.assetId ||
        offline?.sheet.timed != true) {
      throw StateError(
          'Offline asset did not match the exact downloaded preview.');
    }
    report.addAll({
      'passed': true,
      'searchResults': results.length,
      'recordId': preview.id,
      'lrcBytes': bytes.length,
      'cueCount': offline!.sheet.cues.length,
      'assetId': saved.assetId,
      'offlineExactRestart': true,
      'providerRequests': 1,
      'previewFromSearch': true,
      'completedAtUtc': DateTime.now().toUtc().toIso8601String()
    });
  } catch (error) {
    report['error'] = '$error';
    exitCode = 1;
  } finally {
    client.dispose();
    await File(p.join(directory.path, 'report.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
        flush: true);
    // No downloaded lyric text is printed in build/test logs.
    stdout.writeln(jsonEncode(report));
  }
}
