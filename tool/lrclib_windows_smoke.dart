import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:path/path.dart' as p;

import 'media_library_smoke.dart' show requireLibrarySmokeProfile;

/// Real AOT child-window IPC → owner HTTPS → accepted immutable local LRC.
Future<void> main(List<String> arguments) async {
  final child = arguments.isNotEmpty && arguments.first == 'multi_window';
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  const fixtures = String.fromEnvironment('CROSSAMP_LIBRARY_FIXTURE');
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  await requireLibrarySmokeProfile(support, fixtures,
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'), child: child);
  if (!Platform.isWindows) throw StateError('This probe requires Windows IPC.');
  await app.main(arguments);
  if (child) return;
  final session = app.activeSession!, player = session.owner!;
  final report = <String, dynamic>{
    'passed': false,
    'muted': true,
    'personalLibraryRead': false,
    'source': 'Windows AOT karaoke child-window IPC to real LRCLIB HTTPS'
  };
  try {
    final clock = Stopwatch()..start();
    while (session.data.isEmpty && clock.elapsed.inSeconds < 20) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await player.setVolume(0);
    final recording = p.join(fixtures, 'reference.wav');
    await player.addFiles([recording], autoplay: false);
    await session.showAuxiliary('karaoke');
    final panel = session.panels['karaoke'];
    if (panel == null) throw StateError('Operator engine unavailable.');
    // Native window creation precedes child Dart handler registration.
    // Probe a local read before making the one explicit provider request.
    final readiness = Stopwatch()..start();
    while (true) {
      try {
        await panel.invokeMethod('surfaceInfo');
        break;
      } catch (_) {
        if (readiness.elapsed.inSeconds >= 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    final trackId = (session.karaokeSnapshot['track'] as Map)['id'] as String;
    final args = {'trackId': trackId, 'query': 'twinkle twinkle little star'};
    report['phase'] = 'search';
    final rows = await panel.invokeMethod<List>('lrclibSearch', args);
    final candidate = rows
        ?.cast<Map>()
        .where((row) =>
            row['hasSyncedLyrics'] == true && row['instrumental'] != true)
        .firstOrNull;
    if (candidate == null) {
      throw StateError('Provider returned no timed candidate.');
    }
    report.addAll({'phase': 'preview', 'recordId': candidate['id']});
    final preview = await panel.invokeMethod<Map>('lrclibPreview', {
      'trackId': trackId,
      'id': candidate['id'],
    });
    if (session.karaokeSnapshot['song'] != null ||
        player.playback.status == 'playing') {
      throw StateError('Search or preview changed audio/accepted assets.');
    }
    report['phase'] = 'accept';
    await panel.invokeMethod('lrclibSave', {
      'trackId': trackId,
      'id': candidate['id'],
      'ticket': preview!['ticket'],
      'plain': false,
    });
    final song = await KaraokeRepository(Directory(p.join(support, 'karaoke')))
        .lookup(recording);
    if (song?.sheet.originalText != preview['syncedLyrics'] ||
        song?.sheet.timed != true ||
        player.playback.status == 'playing') {
      throw StateError(
          'Accepted LRC did not survive exact local lookup without autoplay.');
    }
    report.addAll({
      'passed': true,
      'searchResults': rows!.length,
      'recordId': candidate['id'],
      'assetId': song!.assetId,
      'cueCount': song.sheet.cues.length,
      'exactOfflineLookup': true,
      'noAutoplay': true,
      'windowsChildOwnerIpc': true
    });
    report.addAll({'phase': 'complete', 'previewFromSearch': true});
  } catch (error) {
    report['error'] = '$error';
  }
  await File(output).parent.create(recursive: true);
  await File(output).writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
      flush: true);
  await session.closeAll();
}
