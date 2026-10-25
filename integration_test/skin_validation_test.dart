import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cross_amp/main.dart' as app;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

class AuditPicker extends FilePicker {
  List<String>? paths;
  @override
  Future<FilePickerResult?> pickFiles(
          {String? dialogTitle,
          String? initialDirectory,
          FileType type = FileType.any,
          List<String>? allowedExtensions,
          Function(FilePickerStatus)? onFileLoading,
          bool allowCompression = true,
          int compressionQuality = 30,
          bool allowMultiple = false,
          bool withData = false,
          bool withReadStream = false,
          bool lockParentWindow = false,
          bool readSequential = false}) async =>
      paths == null
          ? null
          : FilePickerResult(paths!
              .map((path) =>
                  PlatformFile(name: path.split('/').last, size: 0, path: path))
              .toList());
}

Future<void> main([List<String> args = const []]) async {
  if (args.isNotEmpty && args.first == 'multi_window') {
    await app.main(args);
    return;
  }
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const root = String.fromEnvironment('CROSSAMP_AUDIT_ROOT');
  testWidgets('Classic panels, six skins and real local playback',
      (tester) async {
    expect(root, isNotEmpty);
    final output = Directory('$root/build/recovery-validation')
      ..createSync(recursive: true);
    await app.main();
    Future<void> waitUntil(bool Function() condition,
        {String reason = 'operation'}) async {
      for (var i = 0; i < 160; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (condition()) return;
      }
      fail('Timed out: $reason; state=${app.activeSession!.owner!.toJson()}');
    }

    await waitUntil(
        () => app.activeSession?.data.containsKey('playback') ?? false,
        reason: 'startup');
    Object? panelFailure;
    final s = app.activeSession!;
    final model = s.owner!;
    final original = FilePicker.platform;
    final picker = AuditPicker();
    FilePicker.platform = picker;
    addTearDown(() async {
      FilePicker.platform = original;
      await model.stop();
      model.dispose();
      s.dispose();
      for (final panel in s.panels.values) {
        try {
          await panel.hide();
        } catch (e) {
          panelFailure = e;
        }
      }
    });
    await model.clear();
    await model.setVolume(0);
    model.setPanel('equalizer', true);
    model.setPanel('playlist', true);
    await waitUntil(() => s.panels.length == 2, reason: 'create both panels');
    Future<Map> bounds(String kind) async =>
        await s.panels[kind]!.invokeMethod<Map>('bounds') ?? {};
    // Ready handshake completes separately from native window creation.
    Map eq = {};

    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      try {
        eq = await bounds('equalizer');
        if (eq['visible'] == true) break;
      } catch (e) {
        panelFailure = e;
      }
    }
    expect(eq['visible'], true, reason: 'EQ startup: $panelFailure');
    expect((await bounds('playlist'))['visible'], true);
    await s.command('attach');
    expect(find.byTooltip('Play'), findsOneWidget);
    final samples = Directory('$root/sample')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.wsz'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    expect(samples.length, 6);
    final report = <String, dynamic>{
      'skins': <Object>[],
      'windowMode': 'separate native windows'
    };
    for (var i = 0; i < samples.length; i++) {
      final path = samples[i].path;
      picker.paths = [path];
      await s.command('skin');
      await waitUntil(() => !s.loadingSkin && s.skin != null,
          reason: 'skin $path');
      expect(s.skinError, isNull);
      for (final kind in ['equalizer', 'playlist']) {
        var ready = false;
        for (var attempt = 0; attempt < 60; attempt++) {
          final info = await bounds(kind);
          if (info['skinPath'] == path && info['skinError'] == null) {
            ready = true;
            break;
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(ready, true, reason: '$kind loaded matching skin');
      }
      await tester.pump(const Duration(milliseconds: 120));
      await File('${output.path}/$i-main.png').writeAsBytes(await s.capture());
      for (final kind in ['equalizer', 'playlist']) {
        final bytes = await s.panels[kind]!.invokeMethod<Uint8List>('capture');
        await File('${output.path}/$i-$kind.png').writeAsBytes(bytes!);
      }
      (report['skins'] as List)
          .add({'name': samples[i].uri.pathSegments.last, 'index': i});
    }
    final oldSkin = s.skin;
    picker.paths = ['$root/build/missing-skin.wsz'];
    await s.command('skin');
    expect(identical(s.skin, oldSkin), true);
    expect(s.skinError, isNotNull);
    s.skinError = null;
    model.dismissError();
    await s.command('playlist');
    await tester.pump(const Duration(milliseconds: 350));
    expect((await bounds('playlist'))['visible'], false);
    await s.command('playlist');
    await tester.pump(const Duration(milliseconds: 350));
    expect((await bounds('playlist'))['visible'], true);
    picker.paths = [samples.first.path];
    await s.command('skin');
    await s.command('eq', {'enabled': true, 'band': 3, 'gain': 6.0});
    expect(model.error, isNull);
    expect(model.bands[3], 6);
    await s.command('eq', {'reset': true});
    expect(model.bands.every((v) => v == 0), true);
    await s.toggleShade();
    await tester.pump(const Duration(milliseconds: 200));
    expect((await windowManager.getSize()).height, 14 * s.scale);
    await s.toggleShade();
    await s.panels['equalizer']!.invokeMethod('shade');
    expect((await bounds('equalizer'))['h'], 14 * s.scale);
    await s.panels['equalizer']!.invokeMethod('shade');
    await s.command('scale', {'value': 2});
    await tester.pump(const Duration(milliseconds: 600));
    expect((await windowManager.getSize()).width, 550);
    expect((await bounds('equalizer'))['w'], 550);
    await File('${output.path}/double-main.png')
        .writeAsBytes(await s.capture());
    await s.command('scale', {'value': 1});
    await tester.pump(const Duration(milliseconds: 600));
    await s.command('attach');
    final before = await bounds('playlist');
    final mainBefore = await windowManager.getPosition();
    await windowManager.setPosition(mainBefore + const Offset(35, 25));
    // SetWindowPos does not emit WM_MOVING; dispatch the same callback that
    // window_manager sends at the end of an interactive native drag.
    s.onWindowMoved();
    await tester.pump(const Duration(milliseconds: 750));
    final after = await bounds('playlist');
    expect((after['x'] as num) - (before['x'] as num), closeTo(35, 1));
    expect((after['y'] as num) - (before['y'] as num), closeTo(25, 1));
    await File('${output.path}/window-checks.json').writeAsString(jsonEncode({
      'skins': report['skins'],
      'checks': [
        'native hide/show',
        'shade',
        '2x scale',
        'attached group movement'
      ]
    }));
    final fixtureDir = '$root/native/audio_engine/tests/fixtures';
    final formats = <String>[];
    for (final extension in ['mp3', 'flac', 'wav', 'ogg']) {
      picker.paths = ['$fixtureDir/tone.$extension'];
      await tester.tap(find.byTooltip('Open files'));
      await waitUntil(() => model.playback.path.endsWith('tone.$extension'),
          reason: 'play $extension');
      expect(model.error, isNull);
      expect(model.playback.durationMs, greaterThan(0));
      await s.command('pause');
      expect(model.playback.status, 'paused');
      await s.command('seek', {'ms': 50});
      expect(model.playback.positionMs, greaterThanOrEqualTo(40));
      await s.command('stop');
      expect(model.playback.status, 'stopped');
      expect(model.playback.positionMs, 0);
      formats.add(extension);
    }
    // A long generated test track allows state checks without racing EOF.
    final longWav = File('${output.path}/long.wav');
    final samplesCount = 44100 * 6;
    final data = ByteData(44 + samplesCount * 2);
    void text(int start, String s) {
      for (var i = 0; i < s.length; i++) {
        data.setUint8(start + i, s.codeUnitAt(i));
      }
    }

    text(0, 'RIFF');
    data.setUint32(4, 36 + samplesCount * 2, Endian.little);
    text(8, 'WAVEfmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, 1, Endian.little);
    data.setUint32(24, 44100, Endian.little);
    data.setUint32(28, 88200, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    text(36, 'data');
    data.setUint32(40, samplesCount * 2, Endian.little);
    await longWav.writeAsBytes(data.buffer.asUint8List());
    await model.addFiles([longWav.path]);
    expect(model.playback.status, 'playing');
    await s.command('pause');
    final pausedPath = model.playback.path;
    picker.paths = [samples.last.path];
    await s.command('skin');
    expect(model.playback.path, pausedPath);
    expect(model.playback.status, 'paused');
    await s.command('play');
    await tester.pump(const Duration(milliseconds: 750));
    await model.pollNow();
    expect(model.playback.positionMs, greaterThan(200));
    await s.command('pause');
    final position = model.playback.positionMs;
    await tester.pump(const Duration(milliseconds: 350));
    await model.pollNow();
    expect(model.playback.positionMs, closeTo(position, 50));
    await s.command('stop');
    await model.save();
    expect(await model.storage.exists(), true);
    report['formats'] = formats;
    report['queueCount'] = model.tracks.length;
    report['checks'] = [
      'skin error preserves previous',
      'all panels change skin',
      'native panel hide/show',
      'shade',
      '2x scale',
      'attached group movement',
      'local file dialog to playback',
      'pause/seek/stop',
      'real position',
      'skin swap preserves paused track',
      'real EQ update',
      'playlist saved'
    ];
    await File('${output.path}/report.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
