import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/main.dart' as app;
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
