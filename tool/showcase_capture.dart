// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
//
// Windows only. Record rendered application panels, never the desktop.
// See extras/showcase/README.md for the isolated build and input files.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:cross_amp/main.dart' as app;
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

Future<void> main(List<String> arguments) async {
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  if (!Platform.isWindows ||
      !const bool.fromEnvironment('CROSSAMP_TEST') ||
      !p.isAbsolute(support)) {
    throw StateError('Set CROSSAMP_TEST and an absolute CROSSAMP_TEST_SUPPORT');
  }
  final root = p.dirname(support);
  final still = arguments.contains('--still');
  final child = arguments.isNotEmpty && arguments.first == 'multi_window';
  if (!child && Directory(support).existsSync()) {
    throw StateError('Capture requires a fresh player profile');
  }
  await app.main(arguments);
  if (child) return;
  final session = app.activeSession!;
  final model = session.owner!;
  final log = <Map<String, dynamic>>[];
  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
  Future<void> shot(String panel, String file) async {
    final bytes = panel == 'main'
        ? await session.capture()
        : await session.panels[panel]!.invokeMethod<Uint8List>('capture');
    await File(p.join(root, '$file.png')).writeAsBytes(bytes!);
  }

  // SetWindowPos doesn't issue interactive WM_MOVING notifications. Feed
  // measured bounds to the same moved protocol as an interactive drag.
  Future<Rect> bounds(String kind) async {
    if (kind == 'main') return windowManager.getBounds();
    final b = (await session.panels[kind]!.invokeMethod<Map>('bounds'))!;
    if (b['visible'] != true || b['skinError'] != null) {
      throw StateError('Panel unavailable: $kind');
    }
    return Rect.fromLTWH(b['x'], b['y'], b['w'], b['h']);
  }

  late Offset origin;
  Future<void> move(String kind, Offset local, {bool snap = false}) async {
    final target = origin + local;
    if (kind == 'main') {
      await windowManager.setPosition(target);
    } else {
      await session.panels[kind]!
          .invokeMethod('position', {'x': target.dx, 'y': target.dy});
    }
    final r = await bounds(kind);
    await session.window!.invokeMethod('moved', {
      'kind': kind,
      'x': r.left,
      'y': r.top,
      'w': r.width,
      'h': r.height,
      'snap': snap
    });
  }

  const keys = ['main', 'equalizer', 'playlist'];
  Future<List<Offset>> positions() async {
    final windows = await Future.wait(keys.map(bounds));
    for (final r in windows) {
      if ((r.width - 275).abs() > 1 || (r.height - 116).abs() > 1) {
        throw StateError('Unexpected window size ${r.size}');
      }
    }
    return windows.map((r) => r.topLeft - origin).toList();
  }

  void checkStack(List<Offset> windows, int count) {
    for (var i = 1; i < count; i++) {
      if ((windows[i] - windows[i - 1] - const Offset(0, 116)).distance > 1.5) {
        throw StateError('Panel $i did not follow: $windows');
      }
    }
  }

  try {
    for (var i = 0; i < 120 && session.data.isEmpty; i++) {
      await wait(100);
    }
    if (session.data.isEmpty) throw StateError('Player initialization timeout');
    await model.setVolume(0);
    model.setScale(1);
    model.setPlaylistHeight(still ? 232 : 116);
    model.setPanel('equalizer', true);
    model.setPanel('playlist', true);
    await session.waitUntilPanelReady('equalizer');
    await session.waitUntilPanelReady('playlist');
    final mixes = ['Overdrive', 'Club Dub', 'Night Bass', 'Drum Track'];
    if (still) {
      mixes.addAll([
        'Electric Keys',
        'Low Tide',
        'Deep Pulse',
        'After Hours',
        'Night Drive',
        'Glass Echo',
        'Blue Hour',
        'Room Tone',
        'Last Train'
      ]);
    }
    await model.addFiles([for (final name in mixes) p.join(root, '$name.mp3')],
        autoplay: false);
    if (model.tracks.length != mixes.length) throw StateError('Missing music');
    await session.loadSkin(p.join(root, 'Night Shift.wsz'));
    if (session.skinError != null || session.skin == null) {
      throw StateError('Could not load Night Shift');
    }
    const gains = [5, 3, 0, -2, -3, -1, 2, 4, 5, 3];
    for (var i = 0; i < gains.length; i++) {
      await session.command(
          'eq', {'enabled': true, 'band': i, 'gain': gains[i].toDouble()});
    }
    await wait(800);
    origin = (await windowManager.getBounds()).center - const Offset(400, 225);
    if (still) {
      const top = Offset(125, 109);
      await move('main', top);
      await move('equalizer', top + const Offset(0, 116), snap: true);
      await move('playlist', top + const Offset(275, 0), snap: true);
      await model.playIndex(0);
      await wait(8250);
      final windows = await Future.wait(keys.map(bounds));
      final player = windows.first;
      final expected = [
        const Rect.fromLTWH(0, 0, 275, 116),
        const Rect.fromLTWH(0, 116, 275, 116),
        const Rect.fromLTWH(275, 0, 275, 232),
      ];
      for (var i = 0; i < keys.length; i++) {
        final actual = windows[i].shift(-player.topLeft);
        if ((actual.topLeft - expected[i].topLeft).distance > 1 ||
            (actual.bottomRight - expected[i].bottomRight).distance > 1) {
          throw StateError('Unexpected still layout: $windows');
        }
        await shot(keys[i], keys[i]);
      }
      if (model.playback.status != 'playing') throw StateError('No playback');
      await model.stop();
      return;
    }
    const start = Offset(109, 44);
    const eq = Offset(62, 247);
    const list = Offset(432, 159);
    const joined = Offset(373, 57);
    await move('main', start);
    await move('equalizer', eq);
    await move('playlist', list);
    await wait(350);
    await model.playIndex(0);
    final watch = Stopwatch()..start();
    await wait(180);
    await shot('equalizer', 'equalizer');
    await shot('playlist', 'playlist');
    var step = 0;
    while (watch.elapsedMilliseconds < 10400) {
      final ms = watch.elapsedMilliseconds;
      Offset tween(Offset a, Offset b, int begin, int duration) {
        final u = ((ms - begin) / duration).clamp(0.0, 1.0);
        return Offset.lerp(a, b, u * u * (3 - 2 * u))!;
      }

      if (step == 0 && ms >= 950) {
        final release = ms >= 1870;
        await move(
            'equalizer', tween(eq, start + const Offset(7, 126), 950, 920),
            snap: release);
        if (release) step++;
      } else if (step == 1 && ms >= 2180) {
        final release = ms >= 3210;
        await move(
            'playlist', tween(list, start + const Offset(-8, 238), 2180, 1030),
            snap: release);
        if (release) step++;
      } else if (step == 2 && ms >= 3730) {
        await move('main', tween(start, joined, 3730, 1210));
        if (ms >= 4940) step++;
      } else if (step == 3 && ms >= 5510) {
        await move(
            'playlist',
            tween(joined + const Offset(0, 232), const Offset(47, 253), 5510,
                820));
        await move(
            'equalizer',
            tween(joined + const Offset(0, 116), const Offset(73, 75), 5510,
                820));
        if (ms >= 6330) step++;
      } else if (step == 4 && ms >= 7300) {
        await session.command('attach', {});
        step++;
      } else if (step == 5 && ms >= 8040) {
        await move('main', tween(joined, const Offset(260, 50), 8040, 1120));
        if (ms >= 9160) step++;
      }
      final windows = await positions();
      if (step == 1) checkStack(windows, 2);
      if (step == 2 || step >= 5) checkStack(windows, 3);
      if (step == 3 && ms < 5510) {
        checkStack(windows, 3);
        if ((windows.first - start).distance < 245) {
          throw StateError('No group move');
        }
      }
      if (step == 4 && (windows[1] - windows.first).distance < 260) {
        throw StateError('Expected separated windows');
      }
      final t = watch.elapsedMilliseconds;
      await shot('main', 'player-$t');
      log.add({
        'ms': t,
        'position': model.playback.positionMs,
        'status': model.playback.status,
        'step': step,
        'windows': [
          for (final point in windows) [point.dx, point.dy]
        ]
      });
      await wait((32 - watch.elapsedMilliseconds + ms).clamp(1, 32));
    }
    if (model.playback.status != 'playing' ||
        model.playback.positionMs < 9200 ||
        model.bands[6] != 2 ||
        step != 6 ||
        !log.any((f) => f['step'] == 4)) {
      throw StateError('Incomplete playback or docking sequence');
    }
    await File(p.join(root, 'frames.json')).writeAsString(jsonEncode(log));
    await model.stop();
  } catch (error, stack) {
    await File(p.join(root, 'error.txt')).writeAsString('$error\n$stack');
  } finally {
    await session.closeAll();
  }
}
