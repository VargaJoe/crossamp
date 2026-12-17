import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_amp/main.dart' as app;
import 'package:path/path.dart' as p;

/// Real Windows AOT panels, isolated from the normal user's saved state.
/// Uses the existing test-only rendered-panel capture, not desktop automation.
Future<void> main(List<String> arguments) async {
  await app.main(arguments);
  if (arguments.isNotEmpty && arguments.first == 'multi_window') return;
  const inputs = String.fromEnvironment('CROSSAMP_SKIN_PAIR_INPUTS');
  final config = jsonDecode(await File(inputs).readAsString()) as Map;
  final root = config['output'] as String;
  final report = <String, dynamic>{'skins': <Map<String, dynamic>>[]};
  final session = app.activeSession!;
  final model = session.owner!;
  Future<void> delay() =>
      Future<void>.delayed(const Duration(milliseconds: 100));
  void require(bool condition, String message) {
    if (!condition) throw StateError(message);
  }

  Future<void> capture(String panel, String filename) async {
    // Allow the real frame and propagated child session to finish painting.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final Uint8List bytes;
    if (panel == 'main') {
      bytes = await session.capture();
    } else {
      bytes =
          (await session.panels[panel]!.invokeMethod<Uint8List>('capture'))!;
    }
    require(bytes.take(8).join(',') == '137,80,78,71,13,10,26,10',
        'Missing rendered PNG: $filename');
    await File(p.join(root, filename)).writeAsBytes(bytes, flush: true);
  }

  try {
    for (var i = 0; i < 100 && session.data.isEmpty; i++) {
      await delay();
    }
    require(session.data.isNotEmpty, 'Player initialization timeout');
    model.setScale(1);
    model.setPanel('equalizer', true);
    model.setPanel('playlist', true);
    model.setPlaylistHeight(348);
    await model.setVolume(0);
    await model.addFiles([config['fixture'] as String], autoplay: false);
    var index = 0;
    for (final path in (config['skins'] as List).cast<String>()) {
      await session.loadSkin(path);
      require(session.skinError == null && session.skin != null,
          'Original skin parser failed: ${p.basename(path)}');
      final panelStates = <String, Map>{};
      for (final panel in ['equalizer', 'playlist']) {
        await session.waitUntilPanelReady(panel);
        Map? bounds;
        for (var i = 0; i < 120; i++) {
          if (session.panels.containsKey(panel)) {
            bounds = await session.panels[panel]!.invokeMethod<Map>('bounds');
            if (bounds?['visible'] == true &&
                bounds?['skinPath'] == path &&
                bounds?['skinError'] == null) {
              break;
            }
          }
          await delay();
        }
        require(
            bounds?['visible'] == true &&
                bounds?['skinPath'] == path &&
                bounds?['skinError'] == null,
            '$panel skin propagation timeout');
        panelStates[panel] = bounds!;
      }
      await session.command('eq', {'enabled': false, 'reset': true});
      for (final panel in ['main', 'equalizer', 'playlist']) {
        await capture(panel, '$index-$panel-flat.png');
      }
      await session.command('eq', {'enabled': true, 'band': 4, 'gain': 6.0});
      require(model.bands[4] == 6, 'Native/model EQ gain was not applied');
      await capture('equalizer', '$index-equalizer-gain.png');
      await session.command('eq', {'enabled': false, 'reset': true});
      require(model.bands.every((gain) => gain == 0), 'EQ did not reset');
      await capture('equalizer', '$index-equalizer-reset.png');
      (report['skins'] as List).add({
        'name': p.basename(path),
        'panelStates': panelStates,
        'eq1kGainDb': 6,
        'eqReset': true,
        'playlistEntries': model.tracks.length,
      });
      index++;
    }
    require(index >= 2, 'At least two original skin files are required');
    report['passed'] = true;
  } catch (error, stack) {
    report['error'] = '$error';
    report['stack'] = '$stack';
  }
  await File(p.join(root, 'result.json'))
      .writeAsString(jsonEncode(report), flush: true);
  await session.closeAll();
}
