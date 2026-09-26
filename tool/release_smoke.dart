import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/main.dart' as app;
import 'package:path/path.dart' as p;
import 'visualizer_smoke.dart';
import 'gapless_smoke.dart';
import 'radio_mix_smoke.dart';

/// Standalone AOT check: flutter drive cannot run Windows Release builds.
Future<void> main(List<String> arguments) async {
  await app.main(arguments);
  if (arguments.isNotEmpty && arguments.first == 'multi_window') return;
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  final report = <String, dynamic>{};
  final session = app.activeSession!;
  try {
    for (var i = 0; i < 100 && session.data.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    session.owner!.setPanel('equalizer', true);
    session.owner!.setPanel('playlist', true);
    session.owner!.setPlaylistHeight(348);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (session.panels.length != 2) throw StateError('Both panels must exist');
    for (final entry in session.panels.entries) {
      final bounds = await entry.value
          .invokeMethod<Map>('bounds')
          .timeout(const Duration(seconds: 3));
      if (bounds?['visible'] != true) {
        throw StateError('${entry.key} did not open');
      }
      report[entry.key] = bounds;
      if (entry.key == 'playlist' &&
          (((bounds?['h'] as num?)?.toDouble() ?? 0) - 348).abs() > 2) {
        throw StateError('Playlist height was not applied: ${bounds?['h']}');
      }
      // Exercise the same hide route used by the panel X, then reopen it.
      await entry.value.invokeMethod('command', {
        'op': 'hide',
        'args': {'panel': entry.key}
      }).timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if ((await entry.value.invokeMethod<Map>('bounds'))?['visible'] !=
          false) {
        throw StateError('${entry.key} did not hide');
      }
      session.owner!.setPanel(entry.key, true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if ((await entry.value.invokeMethod<Map>('bounds'))?['visible'] != true) {
        throw StateError('${entry.key} did not reopen');
      }
    }
    await session.owner!.clear();
    final fixture = p.join(Directory.current.path, 'native', 'audio_engine',
        'tests', 'fixtures', 'tone.wav');
    await session.owner!.addFiles([fixture], autoplay: false);
    final track = session.owner!.tracks.single;
    if (track.durationMs <= 0 || track.title.isEmpty) {
      throw StateError('Metadata probe did not populate title and duration');
    }
    await session.owner!
        .setEqualizer(enabled: true, preampDb: 3, band: 4, gain: -5);
    await session.owner!.saveEqualizerPreset('Release smoke', overwrite: true);
    await session.owner!.setEqualizer(reset: true, enabled: false);
    await session.owner!.applyEqualizerPreset('Release smoke');
    if (session.owner!.activeEqPreset != 'Release smoke' ||
        session.owner!.bands[4] != -5) {
      throw StateError('Named EQ preset did not round-trip');
    }
    report['metadata'] = track.toJson();
    report['eqPreset'] = session.owner!.activeEqPreset;
    final library = await Directory.systemTemp.createTemp('crossamp-library-');
    try {
      for (var index = 0; index < 1000; index++) {
        await File(fixture).copy(p.join(
            library.path, 'track-${index.toString().padLeft(4, '0')}.wav'));
      }
      await session.owner!.clear();
      final scan = Stopwatch()..start();
      await session.owner!.addFolder(library.path);
      scan.stop();
      if (session.owner!.tracks.length != 1000) {
        throw StateError(
            'Folder import returned ${session.owner!.tracks.length} tracks');
      }
      if (scan.elapsed >= const Duration(seconds: 5)) {
        throw StateError(
            '1000-file import took ${scan.elapsedMilliseconds} ms');
      }
      report['libraryImportMs'] = scan.elapsedMilliseconds;
    } finally {
      await library.delete(recursive: true);
    }
    if (const bool.fromEnvironment('CROSSAMP_VISUALIZER_SMOKE')) {
      await verifyVisualizer(session, output, report);
    }
    if (const bool.fromEnvironment('CROSSAMP_GAPLESS_SMOKE')) {
      await verifyGapless(session, output, report);
    }
    if (const bool.fromEnvironment('CROSSAMP_RADIO_MIX_SMOKE')) {
      await verifyRadioMix(session, output, report);
    }
    report['passed'] = true;
  } catch (error, stack) {
    report['error'] = '$error';
    report['stack'] = '$stack';
  }
  report['closingAt'] = DateTime.now().toUtc().toIso8601String();
  await File(output).writeAsString(jsonEncode(report), flush: true);
  // Same route as the main window X: the host script verifies process exit.
  final watch = Stopwatch()..start();
  await session.closeAll(trace: (stage) {
    File('$output.close').writeAsStringSync(
        '$stage: ${watch.elapsedMilliseconds} ms\n',
        mode: FileMode.append,
        flush: true);
  });
}
