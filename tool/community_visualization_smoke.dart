import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/visualization_service.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cross_amp/services/visualization_library.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

/// Supplies chosen paths to the production import action. OS-dialog gestures
/// remain manual; copying, validation, persistence and rendering stay real.
class _FixturePicker extends FilePicker {
  _FixturePicker({this.files = const [], this.folder});
  final List<String> files;
  final String? folder;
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
      FilePickerResult([
        for (final path in files)
          PlatformFile(
              name: p.basename(path),
              path: path,
              size: await File(path).length())
      ]);
  @override
  Future<String?> getDirectoryPath(
          {String? dialogTitle,
          bool lockParentWindow = false,
          String? initialDirectory}) async =>
      folder;
}

/// Real production AOT/audio-device/projectM proof. Audio stays muted because
/// the independent PCM lane is after EQ/balance and before player volume.
Future<void> main(List<String> arguments) async {
  await app.main(arguments);
  if (arguments.isNotEmpty && arguments.first == 'multi_window') return;
  const root = String.fromEnvironment('CROSSAMP_COMMUNITY_ROOT');
  const http = String.fromEnvironment('CROSSAMP_COMMUNITY_HTTP');
  const https = String.fromEnvironment('CROSSAMP_COMMUNITY_HTTPS');
  const externalManifest =
      String.fromEnvironment('CROSSAMP_EXTERNAL_PRESET_MANIFEST');
  final restarting = arguments.contains('--verify-library-restart');
  const channel = MethodChannel('crossamp/visualizations');
  final session = app.activeSession!;
  final model = session.owner!;
  final report = <String, dynamic>{'checks': <String, dynamic>{}};
  final checks = report['checks'] as Map<String, dynamic>;
  final helperPids = <int>{};
  late VisualizationService vis;
  late VisualizationPreset libraryGood, libraryDamaged;
  String absentOriginal = '';
  Future<void> delay([int ms = 400]) =>
      Future<void>.delayed(Duration(milliseconds: ms));
  Future<Map<String, dynamic>> state() async {
    final value =
        Map<String, dynamic>.from((await channel.invokeMethod<Map>('state'))!);
    if ((value['pid'] as int) > 0) helperPids.add(value['pid'] as int);
    return value;
  }

  void require(bool condition, String message) {
    if (!condition) throw StateError(message);
  }

  Future<Map<String, dynamic>> waitState(
      bool Function(Map<String, dynamic>) predicate,
      {int timeout = 12000}) async {
    final clock = Stopwatch()..start();
    Map<String, dynamic> value = {};
    while (clock.elapsedMilliseconds < timeout) {
      value = await state();
      if (predicate(value)) return value;
      await delay(50);
    }
    throw StateError('Renderer timeout: $value');
  }

  Future<void> waitModel(bool Function(Playback) predicate) async {
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < 16000) {
      await model.pollNow();
      if (predicate(model.playback)) return;
      await delay(50);
    }
    throw StateError('Audio timeout: ${model.playback.toJson()}');
  }

  Future<Map<String, dynamic>> heard() async {
    final before = await state();
    final result = await waitState((s) =>
        s['pcmFrames'] > before['pcmFrames'] &&
        s['rms'] > 0 &&
        s['frames'] > before['frames']);
    require(result['rate'] == 48000, 'PCM output is not normalized stereo48k');
    require(result['error'] == '', 'Native error: ${result['error']}');
    return result;
  }

  Future<Map<String, dynamic>> idleRendering(String name) async {
    await waitState((s) =>
        s['visible'] == true && s['audioActive'] == false && s['rms'] == 0);
    await delay(500);
    final before = await state();
    require(before['surfaceClipsChildren'] == true,
        'Flutter host can overwrite the native child ($name): $before');
    final file = File(p.join(root, '$name.bmp'));
    if (await file.exists()) await file.delete();
    await vis.command(6, path: file.path);
    var after = before;
    for (var i = 0; i < 12; i++) {
      await delay(100);
      after = await state();
      require(
          after['visible'] == true &&
              after['surfaceClipsChildren'] == true &&
              after['rms'] == 0 &&
              after['audioActive'] == false &&
              after['pcmFrames'] == before['pcmFrames'],
          'Idle visualization consumed audio ($name): $before / $after');
    }
    require(after['frames'] >= before['frames'] + 5,
        'Visible zero-input rendering stopped ($name): $before / $after');
    require(await file.length() > 54,
        'Zero-input framebuffer capture is missing ($name)');
    // An arbitrary preset can be static at zero input. Frame advancement and
    // the separate time-driven preset capture prove different properties.
    return {'before': before, 'after': after};
  }

  bool near(num actual, num expected, [double tolerance = 1]) =>
      (actual - expected).abs() <= tolerance;

  Map<String, double> rectJson(ui.Rect rect) =>
      {'x': rect.left, 'y': rect.top, 'w': rect.width, 'h': rect.height};

  Future<Map<String, dynamic>> panelBounds(String kind) async =>
      Map<String, dynamic>.from(
          (await session.panels[kind]!.invokeMethod<Map>('bounds'))!);

  Future<Map<String, dynamic>> waitPanelBounds(
      String kind, bool Function(Map<String, dynamic>) predicate) async {
    await session.waitUntilPanelReady(kind);
    final clock = Stopwatch()..start();
    Map<String, dynamic> value = {};
    while (clock.elapsedMilliseconds < 12000) {
      if (session.panels.containsKey(kind)) {
        value = await panelBounds(kind);
        if (predicate(value)) return value;
      }
      await delay(50);
    }
    throw StateError('$kind window timeout: $value');
  }

  Future<void> verifyWindowMenu() async {
    const labels = {
      'Equalizer': 'equalizer',
      'Playlist': 'playlist',
      'Visualisation': 'visualization',
      'Visualization Settings': 'visualizationSettings',
      'System Logs': 'systemLogs'
    };
    final items = session.buildMenu().items!;
    final start = items.indexWhere((item) => item.label == labels.keys.first);
    require(start > 0 && start + labels.length < items.length,
        'Window menu group is missing');
    require(
        items[start - 1].type == 'separator' &&
            items[start + labels.length].type == 'separator',
        'Window menu group is not separated');
    for (var i = 0; i < labels.length; i++) {
      require(
          items[start + i].label == labels.keys.elementAt(i) &&
              items[start + i].type == 'checkbox',
          'Window menu group order/type is incorrect');
    }
    menuItem(String label) =>
        session.buildMenu().items!.singleWhere((item) => item.label == label);
    final initial = {
      for (final entry in labels.entries)
        entry.key: session.panelVisible(entry.value)
    };
    final evidence = <String, dynamic>{};
    Future<Map<String, dynamic>> clickAndWait(
        String label, String panel, bool visible) async {
      final item = menuItem(label);
      item.onClick!(item);
      final clock = Stopwatch()..start();
      while (clock.elapsedMilliseconds < 12000 &&
          (session.panelVisible(panel) != visible ||
              (menuItem(label).checked == true) != visible)) {
        await delay(50);
      }
      require(
          session.panelVisible(panel) == visible &&
              (menuItem(label).checked == true) == visible,
          'Menu checkbox did not reflect $panel visibility=$visible');
      if (panel == 'visualization' && visible) {
        await waitState((s) => s['ready'] == true && s['visible'] == true);
      }
      return waitPanelBounds(panel, (b) => b['visible'] == visible);
    }

    for (final entry in labels.entries) {
      if (session.panelVisible(entry.value)) {
        await clickAndWait(entry.key, entry.value, false);
      }
      final opened = await clickAndWait(entry.key, entry.value, true);
      final closed = await clickAndWait(entry.key, entry.value, false);
      evidence[entry.key] = {'opened': opened, 'closed': closed};
    }
    for (final entry in labels.entries) {
      if (initial[entry.key] == true) {
        await clickAndWait(entry.key, entry.value, true);
      }
      require(session.panelVisible(entry.value) == initial[entry.key],
          'Menu smoke changed initial ${entry.key} visibility');
    }
    await waitState((s) => s['ready'] == true && s['visible'] == true);
    checks['windowMenuCheckboxGroupAndToggle'] = evidence;
  }

  Future<ui.Rect> waitMainSize(double width, double height) async {
    final clock = Stopwatch()..start();
    ui.Rect value = ui.Rect.zero;
    while (clock.elapsedMilliseconds < 12000) {
      value = await windowManager.getBounds();
      if (near(value.width, width) && near(value.height, height)) return value;
      await delay(50);
    }
    throw StateError('Main window size timeout: $value');
  }

  Future<void> capturePanel(String kind, String name) async {
    await waitPanelBounds(kind, (b) => b['visible'] == true);
    await delay(200);
    final bytes =
        await session.panels[kind]!.invokeMethod<Uint8List>('capture');
    require(bytes != null && bytes.length > 8, '$kind capture is empty');
    require(bytes!.take(8).join(',') == '137,80,78,71,13,10,26,10',
        '$kind capture is not PNG');
    await File(p.join(root, name)).writeAsBytes(bytes);
  }

  Future<Map<String, dynamic>> viewport() async {
    final bounds = await panelBounds('visualization');
    final ratio = ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    final expectedWidth = ((bounds['w'] - 32 * session.scale) * ratio).round();
    final expectedHeight =
        ((bounds['h'] - 38 * session.scale - 20) * ratio).round();
    final surfaceClock = Stopwatch()..start();
    Map<String, dynamic> surface = {};
    while (surfaceClock.elapsedMilliseconds < 12000) {
      surface = Map<String, dynamic>.from((await session
          .panels['visualization']!
          .invokeMethod<Map>('surfaceInfo'))!);
      if (surface['width'] == expectedWidth &&
          surface['height'] == expectedHeight &&
          surface['x'] == (12 * session.scale * ratio).round() &&
          surface['y'] == (20 * session.scale * ratio).round()) {
        break;
      }
      await delay(50);
    }
    require(
        surface['width'] == expectedWidth &&
            surface['height'] == expectedHeight &&
            surface['x'] == (12 * session.scale * ratio).round() &&
            surface['y'] == (20 * session.scale * ratio).round(),
        'Skinned viewport insets do not match actual child bounds: '
        '$bounds / $surface / scale ${session.scale} / DPI $ratio');
    final renderer = await waitState((s) =>
        s['ready'] == true &&
        s['visible'] == true &&
        s['embedded'] == true &&
        s['fullscreen'] == false &&
        s['width'] == expectedWidth &&
        s['height'] == expectedHeight &&
        s['outerWidth'] == expectedWidth &&
        s['outerHeight'] == expectedHeight &&
        s['error'] == '');
    require(renderer['surfaceClipsChildren'] == true,
        'Embedded viewport is not protected from Flutter repaint: $renderer');
    return {
      'bounds': bounds,
      'scale': session.scale,
      'devicePixelRatio': ratio,
      'surface': surface,
      'renderer': renderer
    };
  }

  Future<Map<String, dynamic>> renderContinuously(
      {required bool fullscreen, int milliseconds = 1200}) async {
    final before = await state();
    final clock = Stopwatch()..start();
    Map<String, dynamic> after = before;
    while (clock.elapsedMilliseconds < milliseconds) {
      await delay(100);
      after = await state();
      require(
          after['ready'] == true &&
              after['visible'] == true &&
              after['fullscreen'] == fullscreen &&
              after['error'] == '',
          'Renderer failed during sustained ${fullscreen ? 'fullscreen' : 'embedded'} '
          'playback: $after');
    }
    require(
        after['frames'] > before['frames'] &&
            after['pcmFrames'] > before['pcmFrames'] &&
            after['audioActive'] == true &&
            after['rms'] > 0 &&
            after['rate'] == 48000,
        'Frames or processed PCM stopped during sustained playback: $after');
    return {
      'milliseconds': clock.elapsedMilliseconds,
      'before': before,
      'after': after
    };
  }

  Future<void> preset(String title) async {
    final value = vis.presets.firstWhere((v) => v.title.contains(title));
    await vis.select(value.id);
    if (!vis.opened) return;
    await waitState((s) => s['preset'] == value.path && s['error'] == '');
    await delay(400);
  }

  Future<void> importAction(String action,
      {List<String> files = const [], String? folder}) async {
    final originalPicker = FilePicker.platform;
    FilePicker.platform = _FixturePicker(files: files, folder: folder);
    try {
      await session.visualizationAction(action, const {});
    } finally {
      FilePicker.platform = originalPicker;
    }
  }

  Future<Map<String, dynamic>> capture(String name,
      {bool zeroAudio = false}) async {
    final baseline = zeroAudio
        ? await waitState((s) =>
            s['visible'] == true && s['audioActive'] == false && s['rms'] == 0)
        : null;
    Future<Map<String, dynamic>> observed() async {
      if (!zeroAudio) return heard();
      final value = await state();
      require(
          value['visible'] == true &&
              value['audioActive'] == false &&
              value['rms'] == 0 &&
              value['pcmFrames'] == baseline!['pcmFrames'],
          'Zero-input capture consumed audio: $name / $value');
      return value;
    }

    Future<Uint8List> frame(String suffix) async {
      require(p.basename(name) == name, 'Invalid capture name');
      final file = File(p.join(root, '$name$suffix.bmp'));
      require(p.isWithin(p.absolute(root), file.absolute.path),
          'Capture escapes evidence root');
      if (await file.exists()) await file.delete();
      await vis.command(6, path: file.path);
      for (var i = 0; i < 40 && !await file.exists(); i++) {
        await delay(50);
        if (zeroAudio) await observed();
      }
      await delay(100);
      final bytes = await file.readAsBytes();
      require(bytes.length > 54 && bytes[0] == 66 && bytes[1] == 77,
          'Missing fresh native capture: $name');
      final offset = ByteData.sublistView(bytes).getUint32(10, Endian.little);
      require(offset == 54 && bytes.length > offset + 4,
          'Unexpected capture format');
      return Uint8List.sublistView(bytes, offset);
    }

    final before = await observed();
    final first = await frame('-before');
    for (var i = 0; i < 7; i++) {
      await delay(100);
      if (zeroAudio) await observed();
    }
    final after = await observed();
    final second = await frame('');
    if (zeroAudio) {
      await observed();
      require(after['frames'] > before['frames'],
          'Zero-input animation did not render frames: $name');
    }
    final path = p.join(root, '$name.bmp');
    var changedBytes = 0;
    var colorsDiffer = false;
    for (var i = 0; i < first.length && i < second.length; i++) {
      if (first[i] != second[i]) changedBytes++;
    }
    for (var i = 4; i + 2 < second.length; i += 4) {
      if (second[i] != second[0] ||
          second[i + 1] != second[1] ||
          second[i + 2] != second[2]) {
        colorsDiffer = true;
        break;
      }
    }
    require(first.length == second.length && changedBytes > 0 && colorsDiffer,
        'Full framebuffer is static or uniform: $name');
    return {
      'before': before,
      'after': after,
      'capture': path,
      'beforeCapture': p.join(root, '$name-before.bmp'),
      'changedPixelBytes': changedBytes,
      'nonUniform': colorsDiffer,
      'zeroAudio': zeroAudio,
      'hashChanged': before['hash'] != after['hash']
    };
  }

  Future<void> auditionExternal() async {
    if (externalManifest.isEmpty) {
      checks['externalCandidates'] = {
        'skipped': 'No external manifest supplied'
      };
      return;
    }
    final manifest = jsonDecode((await File(externalManifest).readAsString())
        .replaceFirst(RegExp(r'^\uFEFF'), '')) as Map;
    final results = <Map<String, dynamic>>[];
    final coverage = <String>{};
    var importedExternalFile = false;
    for (final raw in manifest['candidates'] as List) {
      final candidate = Map<String, dynamic>.from(raw as Map);
      final result = <String, dynamic>{'source': candidate};
      results.add(result);
      // Each candidate gets fresh decoded audio even in long manifests.
      await model.addFiles([p.join(root, 'stereo48000.wav')],
          mode: SourceAddMode.replaceAndPlay);
      await heard();
      final priorIds = vis.presets.map((v) => v.id).toSet();
      try {
        if (!importedExternalFile &&
            ((candidate['dependencies'] as List?)?.isEmpty ?? true)) {
          await importAction('importFiles',
              files: [candidate['local_path'] as String]);
          result['productionAction'] = 'importFiles';
          importedExternalFile = true;
        } else {
          await importAction('importFolder',
              folder: candidate['import_directory'] as String);
          result['productionAction'] = 'importFolder';
        }
        final imported =
            vis.presets.where((v) => !priorIds.contains(v.id)).toList();
        result['summary'] = vis.importSummary;
        result['warnings'] = vis.error;
        require(
            imported.length == 1, 'Candidate import did not add one preset');
        final value = imported.single;
        result['managedPreset'] = value.toJson();
        await vis.select(value.id);
        await waitState((s) => s['preset'] == value.path && s['error'] == '',
            timeout: 5000);
        result['evidence'] = await capture('external-${candidate['id']}');
        result['outcome'] = 'rendered';
        coverage.add(candidate['category'] as String);
        if ((candidate['active_shader_stages'] as List?)?.isNotEmpty ?? false) {
          coverage.add('activeShader');
        }
        if ((candidate['dependencies'] as List?)?.isNotEmpty ?? false) {
          coverage.add('textured');
        }
      } catch (e) {
        result['outcome'] = 'unsupported-or-rejected';
        result['error'] = '$e';
        result['nativeState'] = await state();
      }
      await preset('audio chroma');
      result['recovery'] = await heard();
      checks['externalCandidates'] = {
        'manifest': externalManifest,
        'results': results,
        'successfulCoverage': coverage.toList()
      };
      final expected = candidate['expected_outcome'];
      if (expected != null) {
        require(result['outcome'] == expected,
            'Unexpected candidate outcome: ${candidate['id']}');
      }
      final expectedError = candidate['expected_error_contains'];
      if (expectedError != null) {
        require('${result['nativeState']?['error']}'.contains('$expectedError'),
            'Expected native diagnostic is missing: ${candidate['id']}');
      }
    }
    require(
        coverage.contains('waveform') &&
            coverage.contains('geometry') &&
            coverage.contains('activeShader') &&
            coverage.contains('textured'),
        'External candidates lack successful waveform/geometry/shader/texture coverage: $coverage');
  }

  Future<void> phase(String label) async {
    final before = await state();
    await File(p.join(root, 'phase.json')).writeAsString(jsonEncode(
        {'label': label, 'mainPid': pid, 'helperPid': before['pid']}));
    final clock = Stopwatch()..start();
    await delay(4500);
    final after = await state();
    final seconds = clock.elapsedMicroseconds / 1000000;
    final phases = report.putIfAbsent('performance', () => []) as List;
    phases.add({
      'phase': label,
      'seconds': seconds,
      'actualFps': (after['frames'] - before['frames']) / seconds,
      'helperCpuOneCorePercent':
          (after['cpu100ns'] - before['cpu100ns']) / (seconds * 100000),
      'positionMs': model.playback.positionMs,
      'state': after
    });
    await File(p.join(root, 'phase.json')).writeAsString(jsonEncode(
        {'label': 'between', 'mainPid': pid, 'helperPid': after['pid']}));
  }

  Future<void> verifyRestart() async {
    final expected = jsonDecode(
            await File(p.join(root, 'restart-expected.json')).readAsString())
        as Map;
    require(vis.presets.length == expected['count'],
        'Restart library count differs');
    require(vis.selected == expected['selected'], 'Restart selection differs');
    require(
        vis.fps == expected['fps'] &&
            vis.width == expected['width'] &&
            vis.height == expected['height'],
        'Restart renderer settings differ');
    final expectedFavorites = Set<String>.from(expected['favorites'] as List);
    require(
        vis.favorites.length == expectedFavorites.length &&
            vis.favorites.containsAll(expectedFavorites),
        'Restart favorites differ');
    require(!await Directory(expected['absentOriginal'] as String).exists(),
        'Original fixture unexpectedly exists');
    for (final raw in expected['imports'] as List) {
      final entry = raw as Map;
      final value = vis.presets.firstWhere((v) => v.id == entry['id']);
      require(
          value.path == entry['path'] &&
              vis.label(value) == entry['label'] &&
              await File(value.path).exists(),
          'Restart managed path/label differs');
    }
    final damaged = vis.presets.firstWhere((v) => v.id == expected['damaged']);
    require(damaged.warning != null && vis.error != null,
        'Corrupt managed copy has no recovery guidance');
    checks['recoveryMessage'] = vis.error;
    checks['restoredSelection'] = vis.selected;
    checks['restoredFavorites'] = vis.favorites.toList();
    await model.clear();
    await model.setVolume(0);
    await model.addFiles([p.join(root, 'stereo48000.wav')],
        mode: SourceAddMode.replaceAndPlay);
    await vis.open();
    await waitState((s) => s['ready'] == true && s['embedded'] == true);
    await phase('restart-library-render');
    checks['persistedGoodRender'] = await capture('restart-library');
    final good = vis.selected;
    await vis.removeImport(damaged.id);
    require(!vis.presets.any((v) => v.id == damaged.id) && vis.selected == good,
        'Removing corrupt import changed good selection');
    checks['removeCorruptRecovery'] = await heard();
    final managedPackages = vis.importPackages
        .map((v) => Directory(p.join(vis.library.root.path, v['id'] as String)))
        .toList();
    final count = vis.importedCount;
    await session
        .visualizationAction('removeAllImports', {'expectedCount': count});
    require(vis.importedCount == 0 && vis.presets.every((v) => v.bundled),
        'Bulk removal left custom presets or removed built-ins');
    require(
        vis.current!.bundled &&
            vis.favorites.every((id) => vis.presets.any((v) => v.id == id)),
        'Bulk removal retained custom selection/favorites');
    for (final package in managedPackages) {
      require(
          !await package.exists(), 'Bulk removal retained a managed package');
    }
    await waitState(
        (s) => s['preset'] == vis.current!.path && s['error'] == '');
    checks['allImportsRemovedAfterRestart'] = {
      'removed': count,
      'fallbackRender': await capture('restart-bulk-fallback')
    };
    final clean =
        VisualizationService(storage: vis.storage, library: vis.library);
    try {
      await clean.initialize();
      require(clean.importedCount == 0 && clean.current!.bundled,
          'Bulk removal did not persist');
    } finally {
      clean.dispose();
    }
    checks['allImportsRemovalPersisted'] = true;
  }

  try {
    for (var i = 0; i < 100 && session.data.isEmpty; i++) {
      await delay(100);
    }
    vis = session.visualizations!;
    require(vis.presets.length >= 7, 'Missing licensed starter presets');
    if (restarting) {
      await verifyRestart();
      report['passed'] = true;
      return;
    }
    model.setScale(1);
    final main1x = await waitMainSize(275, 116);
    await model.clear();
    await model.setVolume(0);
    await model.setTransition(mode: TransitionMode.original, durationMs: 1000);
    if (model.repeat) await model.toggleRepeat();
    if (model.shuffle) await model.toggleShuffle();
    await model.addFiles([p.join(root, 'stereo48000.wav')],
        mode: SourceAddMode.replaceAndPlay);
    await phase('baseline-closed');
    await preset('audio chroma');
    await vis.open();
    await waitState((s) =>
        s['ready'] == true && s['visible'] == true && s['embedded'] == true);
    await waitPanelBounds('visualization', (b) => b['visible'] == true);
    await verifyWindowMenu();
    require((await windowManager.getBounds()) == main1x,
        'Opening visualization changed the classic main window');
    await delay(1600);
    final tone = await heard();
    checks['tone'] = tone;
    await vis.command(6, path: p.join(root, 'tone.bmp'));
    await delay();
    await model.pause();
    await waitState((s) => s['rms'] == 0);
    await delay(1800);
    final pause = await state();
    checks['pause'] = pause;
    checks['pauseZeroInputRendering'] = await idleRendering('pause-zero-input');
    require(tone['hash'] != pause['hash'],
        'Final framebuffer did not react to audio');
    await vis.command(6, path: p.join(root, 'pause.bmp'));
    await delay();
    await model.play();
    await model.seek(const Duration(seconds: 15));
    await waitModel((s) => s.positionMs > 15100);
    checks['seek'] = await heard();
    await model.setEqualizer(enabled: true, preampDb: -3, band: 0, gain: 3);
    await model.setBalance(-0.5);
    await heard();
    var fft = false;
    for (var i = 0; i < 100 && !fft; i++) {
      fft = (await native.visualizerGetBands()).any((v) => v > 0.01);
      await delay(17);
    }
    require(fft, 'Existing FFT lane lost its PCM');
    checks['eqBalanceAndIndependentFft'] = true;
    await model.setBalance(0);
    await model.setEqualizer(enabled: false);
    final presets = <String, dynamic>{};
    for (final name in [
      '101-per_frame',
      '110-per_pixel',
      '250-wavecode',
      '300-beatdetect',
      'stereo aurora',
      'texture lattice',
      'audio chroma'
    ]) {
      await preset(name);
      presets[name] = await heard();
      if (name == 'texture lattice') {
        await vis.command(6, path: p.join(root, 'texture.bmp'));
        await delay();
      }
    }
    checks['presets'] = presets;
    final bundled = p.join(p.dirname(Platform.resolvedExecutable), 'data',
        'visualizations', 'presets');
    final sourcePackage = await Directory(root).createTemp('unicode-import-');
    final custom = Directory(p.join(sourcePackage.path, 'őrült presetek'));
    await Directory(p.join(custom.path, 'textures')).create(recursive: true);
    await File(p.join(bundled, 'CrossAmp - texture lattice.milk'))
        .copy(p.join(custom.path, 'Saját rács.milk'));
    await File(p.join(bundled, 'textures', 'crossamp_grid.png'))
        .copy(p.join(custom.path, 'textures', 'crossamp_grid.png'));
    await File(p.join(bundled, 'CrossAmp - stereo aurora.milk'))
        .copy(p.join(custom.path, 'Őszi fény.milk'));
    final priorIds = vis.presets.map((v) => v.id).toSet();
    await importAction('importFiles',
        files: [p.join(custom.path, 'Saját rács.milk')]);
    final single = vis.presets.where((v) => !priorIds.contains(v.id)).single;
    require(vis.importSummary != null, 'File import has no summary');
    final singleSummary = vis.importSummary;
    await importAction('importFolder', folder: custom.path);
    final folderImports = vis.presets
        .where((v) => !priorIds.contains(v.id) && v.id != single.id)
        .toList();
    require(
        folderImports.length == 2, 'Folder import did not add both presets');
    final duplicate = folderImports.firstWhere((v) => v.title == single.title);
    require(
        duplicate.id != single.id && vis.label(duplicate) != vis.label(single),
        'Repeated title/import is not disambiguated');
    libraryGood = duplicate;
    libraryDamaged = folderImports.firstWhere((v) => v.id != duplicate.id);
    absentOriginal = sourcePackage.path;
    await sourcePackage.rename('${sourcePackage.path}-moved');
    await vis.select(libraryGood.id);
    await waitState((s) => s['preset'] == libraryGood.path && s['error'] == '');
    checks['importWithExternalTexture'] = await capture('imported-managed');
    checks['productionImportDispatch'] = {
      'fileSummary': singleSummary,
      'folderSummary': vis.importSummary,
      'single': single.toJson(),
      'folder': folderImports.map((v) => v.toJson()).toList(),
      'labels': [vis.label(single), vis.label(duplicate)],
      'originalMovedFrom': absentOriginal
    };
    await vis.command(6, path: p.join(root, 'imported-texture.bmp'));
    await delay();
    final movedCustom = p.join('${sourcePackage.path}-moved', 'őrült presetek');
    final beforeBulk = vis.importedCount;
    await importAction('importFolder', folder: movedCustom);
    final bulkPreset = vis.presets.last;
    final bulkPackage = File(bulkPreset.path).parent;
    await vis.select(bulkPreset.id);
    await waitState((s) => s['preset'] == bulkPreset.path && s['error'] == '');
    await session.visualizationAction(
        'removePackage', {'id': vis.packageId(bulkPreset), 'expectedCount': 2});
    require(vis.importedCount == beforeBulk && !await bulkPackage.exists(),
        'Package removal did not clean only its own import');
    require(
        await File(libraryGood.path).exists() &&
            await File(libraryDamaged.path).exists(),
        'Package removal deleted another import');
    require(await Directory(movedCustom).list().length == 3,
        'Package removal modified source files');
    await waitState(
        (s) => s['preset'] == vis.current!.path && s['error'] == '');
    checks['packageRemovalWithActivePreset'] =
        await capture('package-removal-fallback');
    final rejected = await Directory(root).createTemp('rejected-import-');
    await File(p.join(rejected.path, 'text.milk'))
        .writeAsString('not a preset');
    await File(p.join(rejected.path, 'missing.milk')).writeAsString(
        'MILKDROP_PRESET_VERSION=201\nPSVERSION_COMP=2\n[preset00]\ncomp_1=`shader_body { ret=tex2D(sampler_absent,uv).rgb; }\n');
    final oversized = await File(p.join(rejected.path, 'oversized.milk'))
        .open(mode: FileMode.write);
    await oversized.truncate(VisualizationLibrary.maxPresetBytes + 1);
    await oversized.close();
    final beforeRejected = vis.presets.length;
    final beforeRejectedPosition = model.playback.positionMs;
    await importAction('importFolder', folder: rejected.path);
    require(vis.presets.length == beforeRejected && vis.error != null,
        'Rejected files became selectable or have no warning');
    checks['rejectedImports'] = {
      'summary': vis.importSummary,
      'warning': vis.error,
      'playback': await heard()
    };
    await model.pollNow();
    require(model.playback.positionMs > beforeRejectedPosition,
        'Invalid import stopped playback');
    await auditionExternal();
    await model.addFiles([p.join(root, 'stereo48000.wav')],
        mode: SourceAddMode.replaceAndPlay);
    await heard();
    for (final stage in ['comp', 'warp']) {
      final invalid = File(p.join(root, 'broken-$stage.milk'));
      await invalid.writeAsString('MILKDROP_PRESET_VERSION=201\n'
              'PSVERSION_$stage=2\n[preset00]\n${stage}_1=`shader_body { syntax INVALID; }\n'
          .replaceFirst(
              'PSVERSION_$stage', 'PSVERSION_${stage.toUpperCase()}'));
      await importAction('importFiles', files: [invalid.path]);
      final invalidPreset = vis.presets.last;
      require(invalidPreset.title == 'broken-$stage',
          'Shader fixture import failed');
      await vis.select(invalidPreset.id);
      final failed = await waitState((s) => (s['error'] as String).isNotEmpty);
      checks['broken-$stage'] = failed['error'];
      await preset('audio chroma');
      await heard();
    }
    final visualization = session.panels['visualization']!;
    await visualization
        .invokeMethod('testAuxiliaryBounds', {'width': 620.0, 'height': 460.0});
    await waitPanelBounds(
        'visualization', (b) => near(b['w'], 620) && near(b['h'], 460));
    checks['modularViewport1x'] = await viewport();
    require(vis.width == 620 && vis.height == 460,
        'Child resize was not persisted in visualization settings');
    final dragged = await visualization
        .invokeMethod<Map>('testResizeGesture', {'dx': 35.0, 'dy': 25.0});
    require(near(dragged!['width'], 655) && near(dragged['height'], 485),
        'Rendered auxiliary grip did not resize the window');
    checks['auxiliaryGripResize'] = dragged;
    final peer = await panelBounds('playlist');
    final sticky = await visualization.invokeMethod<Map>('testResizeGesture', {
      'dx': (peer['w'] as num).toDouble() + 4 - (dragged['width'] as num),
      'dy': (peer['h'] as num).toDouble() + 4 - (dragged['height'] as num)
    });
    require(
        near(sticky!['width'], peer['w']) && near(sticky['height'], peer['h']),
        'Visualization grip did not snap to playlist dimensions: $peer / $sticky');
    await viewport();
    await capturePanel('visualization', 'visualization-playlist-size.png');
    final released = await visualization
        .invokeMethod<Map>('testResizeGesture', {'dx': 35.0, 'dy': 35.0});
    require(
        near(released!['width'], peer['w'] + 35) &&
            near(released['height'], peer['h'] + 35),
        'Sticky grip did not release beyond its tolerance: $released');
    checks['stickyResize'] = {
      'peer': peer,
      'snapped': sticky,
      'released': released
    };
    await visualization
        .invokeMethod('testAuxiliaryBounds', {'width': 620.0, 'height': 460.0});
    await viewport();

    final fullscreens = <String, dynamic>{};
    final escapes = <String, dynamic>{};
    for (final name in ['audio chroma', 'stereo aurora']) {
      await preset(name);
      await heard();
      await windowManager.focus();
      // Exercise the controls and native F11/Escape procedure. The unattended
      // process can receive thread focus without Windows granting foreground;
      // retain both states in evidence, and leave physical key routing manual.
      if (name == 'audio chroma') {
        await session.visualizationAction('fullscreen', const {});
      } else {
        await vis.command(8, a: 0x7a);
      }
      final full = await waitState((s) =>
          s['fullscreen'] == true &&
          s['threadFocused'] == true &&
          s['width'] == 1920 &&
          s['height'] == 1080 &&
          s['outerWidth'] == 1920 &&
          s['outerHeight'] == 1080);
      fullscreens[name] = {
        'state': full,
        'playback': await renderContinuously(fullscreen: true)
      };
      await vis.command(8, a: 0x1b);
      escapes[name] = {
        'viewport': await viewport(),
        'playback': await renderContinuously(fullscreen: false)
      };
    }
    checks['fullscreen'] = fullscreens;
    checks['escape'] = escapes;
    await preset('stereo aurora');
    await heard();
    await model.pause();
    checks['auroraPauseZeroInputRendering'] =
        await idleRendering('aurora-pause-zero-input');
    await model.play();
    checks['auroraResume'] = await heard();
    await model.stop();
    checks['auroraStopZeroInputRendering'] =
        await idleRendering('aurora-stop-zero-input');
    await model.clear();
    await preset('101-per_frame');
    checks['noMusicZeroInputRendering'] =
        await idleRendering('no-music-zero-input');
    checks['noMusicTimeDrivenAnimation'] =
        await capture('no-music-time-driven', zeroAudio: true);
    await model.addFiles([p.join(root, 'stereo48000.wav')],
        mode: SourceAddMode.replaceAndPlay);
    await heard();
    await preset('audio chroma');

    // Large windows retain full output dimensions while projectM renders within
    // its pixel budget and the native presentation pass scales the result.
    await visualization.invokeMethod(
        'testAuxiliaryBounds', {'width': 4096.0, 'height': 2160.0});
    await waitPanelBounds(
        'visualization', (b) => near(b['w'], 4096) && near(b['h'], 2160));
    final large = await viewport();
    final largeRenderer = large['renderer'] as Map;
    require(
        largeRenderer['width'] * largeRenderer['height'] > 2073600 &&
            largeRenderer['renderWidth'] > 0 &&
            largeRenderer['renderHeight'] > 0 &&
            largeRenderer['renderWidth'] * largeRenderer['renderHeight'] <=
                2073600,
        'Large output exceeded the projectM rendering budget: $largeRenderer');
    checks['largeViewportPresentation'] = {
      'viewport': large,
      'playback': await renderContinuously(fullscreen: false)
    };
    await visualization
        .invokeMethod('testAuxiliaryBounds', {'width': 620.0, 'height': 460.0});
    await viewport();

    final beforeAuxiliary = await windowManager.getBounds();
    await session.showAuxiliary('visualizationSettings');
    await waitPanelBounds('visualizationSettings', (b) => b['visible'] == true);
    require((await windowManager.getBounds()) == beforeAuxiliary,
        'Opening visualization settings enlarged or moved main');
    await session.showSystemMessage('Community smoke: modular system log');
    await waitPanelBounds('systemLogs', (b) => b['visible'] == true);
    require((await windowManager.getBounds()) == beforeAuxiliary,
        'Opening system logs enlarged or moved main');
    require(
        session.systemLog.entries.any((entry) =>
            entry['message'] == 'Community smoke: modular system log'),
        'System message did not reach the modular log');
    await heard();
    await capturePanel('visualizationSettings', 'settings.png');
    await capturePanel('systemLogs', 'system-logs.png');
    // Flutter captures the skinned frame; tone/texture BMPs prove native WGL.
    await capturePanel('visualization', 'visualization-frame.png');
    checks['modularSettingsAndLogs'] = {
      'main': rectJson(await windowManager.getBounds()),
      'settings': await panelBounds('visualizationSettings'),
      'logs': await panelBounds('systemLogs')
    };

    final localSkin =
        p.join(p.dirname(p.dirname(root)), 'sample', 'base-2.91.wsz');
    if (await File(localSkin).exists()) {
      await session.loadSkin(localSkin);
      for (final kind in [
        'visualization',
        'visualizationSettings',
        'systemLogs'
      ]) {
        await waitPanelBounds(
            kind, (b) => b['skinPath'] == localSkin && b['skinError'] == null);
      }
      await capturePanel('visualizationSettings', 'settings-winamp.png');
      await capturePanel('systemLogs', 'system-logs-winamp.png');
      await capturePanel('visualization', 'visualization-frame-winamp.png');
      checks['modularWinampSkin'] = {
        'path': localSkin,
        'main': rectJson(await windowManager.getBounds())
      };
    }

    model.setScale(2);
    final main2x = await waitMainSize(main1x.width * 2, main1x.height * 2);
    require(
        near(
            main2x.width / main2x.height, main1x.width / main1x.height, 0.0001),
        '2x scaling changed the classic main aspect ratio');
    final scaledViewport = await viewport();
    final scaledBounds = scaledViewport['bounds'] as Map;
    require(near(scaledBounds['w'], 620) && near(scaledBounds['h'], 460),
        'Skin scaling changed the user-resized visualization window');
    checks['modularScale1x2x'] = {
      'main1x': rectJson(main1x),
      'main2x': rectJson(main2x),
      'viewport2x': scaledViewport,
      'playback2x': await renderContinuously(fullscreen: false)
    };
    model.setScale(1);
    await waitMainSize(main1x.width, main1x.height);
    await viewport();
    for (final kind in ['equalizer', 'playlist']) {
      if (session.panels.containsKey(kind)) {
        await waitPanelBounds(
            kind,
            (b) =>
                near(b['w'], 275) &&
                near(b['h'], kind == 'equalizer' ? 116 : 232));
      }
    }

    // The moved message is the production child drag/snap route. Read native
    // bounds after snapping, then verify main's moved protocol and group following.
    final snapMain = await windowManager.getBounds();
    await visualization.invokeMethod('testAuxiliaryBounds', {
      'width': 620.0,
      'height': 460.0,
      'x': snapMain.right + 6,
      'y': snapMain.top
    });
    final unsnapped = await panelBounds('visualization');
    await session.window!.invokeMethod(
        'moved', {...unsnapped, 'kind': 'visualization', 'snap': true});
    final snapped = await waitPanelBounds('visualization',
        (b) => near(b['x'], snapMain.right) && near(b['y'], snapMain.top));
    await session.attachPanels();
    await delay(350);
    final attached = <String, dynamic>{};
    for (final kind in session.panels.keys.toList()) {
      final bounds = await panelBounds(kind);
      if (bounds['visible'] == true) attached[kind] = bounds;
    }
    require(
        attached.keys.toSet().containsAll(
            ['visualization', 'visualizationSettings', 'systemLogs']),
        'Auxiliary windows were missing from the attached visible group');
    final mainBeforeMove = await windowManager.getBounds();
    checks['attachBeforeMove'] = {
      'main': rectJson(mainBeforeMove),
      'frames':
          session.frames.map((key, value) => MapEntry(key, rectJson(value))),
      'bounds': attached,
    };
    await windowManager
        .setPosition(mainBeforeMove.topLeft + const ui.Offset(35, 30));
    // window_manager emits move/moved only for interactive WM_MOVING, not
    // programmatic SetWindowPos. Exercise the production moved protocol with
    // actual native bounds; physical titlebar dragging stays a manual gate.
    await session.window!.invokeMethod('moved', {
      ...rectJson(await windowManager.getBounds()),
      'kind': 'main',
      'snap': false,
    });
    final moved = <String, dynamic>{};
    for (final entry in attached.entries) {
      final before = entry.value as Map;
      moved[entry.key] = await waitPanelBounds(
          entry.key,
          (b) =>
              b['visible'] == true &&
              near(b['x'], before['x'] + 35) &&
              near(b['y'], before['y'] + 30));
    }
    checks['modularSnapAttachAndFollow'] = {
      'snapped': snapped,
      'attached': attached,
      'moved': moved,
      'main': rectJson(await windowManager.getBounds())
    };
    await windowManager.setPosition(mainBeforeMove.topLeft);
    await session.window!.invokeMethod('moved', {
      ...rectJson(await windowManager.getBounds()),
      'kind': 'main',
      'snap': false,
    });
    for (final entry in attached.entries) {
      final before = entry.value as Map;
      await waitPanelBounds(entry.key,
          (b) => near(b['x'], before['x']) && near(b['y'], before['y']));
    }
    await vis.command(8, a: -1);
    await waitState((s) => s['visible'] == false);
    await vis.open();
    await waitState((s) => s['visible'] == true);
    final original = vis.selected;
    await vis.command(8, a: 0x4e);
    for (var i = 0; i < 60 && vis.selected == original; i++) {
      await delay(50);
    }
    require(vis.selected != original, 'N key did not select next preset');
    await vis.command(8, a: 0x50);
    for (var i = 0; i < 60 && vis.selected != original; i++) {
      await delay(50);
    }
    require(vis.selected == original, 'P key did not select previous preset');
    await vis.favorite();
    await vis.settings(seconds: 10, shuffle: true, pin: true);
    await delay(10500);
    require(vis.selected == original, 'Locked preset switched automatically');
    await vis.settings(pin: false);
    await delay(11000);
    require(vis.selected != original, 'Timed random preset did not switch');
    checks['navigationLockTimedRandomFavorite'] = true;
    await vis.settings(shuffle: false);
    await session.withReadableDialog(() async {
      await waitState((s) => s['visible'] == false);
      final before = await state();
      await delay(700);
      final after = await state();
      require(before['frames'] == after['frames'],
          'Hidden renderer still produces frames');
    });
    await waitState((s) => s['visible'] == true);
    checks['dialogSuspension'] = true;
    await windowManager.minimize();
    await waitState((s) => s['visible'] == false);
    for (final kind in attached.keys) {
      await waitPanelBounds(kind, (b) => b['visible'] == false);
    }
    await windowManager.restore();
    await waitState((s) => s['visible'] == true);
    for (final kind in attached.keys) {
      await waitPanelBounds(kind, (b) => b['visible'] == true);
    }
    const lifecycle = MethodChannel('crossamp/lifecycle');
    final owned = await lifecycle.invokeMethod<Map>('ownedWindowInfo');
    require((owned!['total'] as int) >= 2,
        'Helper not in native owned window group');
    await lifecycle.invokeMethod<void>('raiseOwnedWindows');
    checks['mainMinimizeRestoreOwnedGroup'] = owned;
    await preset('audio chroma');
    for (final fps in [15, 30, 60]) {
      await vis.settings(frameRate: fps);
      await phase('visible-$fps');
    }
    await session.withReadableDialog(() async {
      await waitState((s) => s['visible'] == false);
      await phase('hidden');
    });
    final hiddenPhase = (report['performance'] as List).last as Map;
    require(hiddenPhase['actualFps'] == 0, 'Hidden phase rendered frames');
    await waitState((s) => s['visible'] == true);
    await vis.close();
    final position = (await native.playerSnapshot()).positionMs.toInt();
    await delay(500);
    require((await native.playerSnapshot()).positionMs.toInt() > position,
        'Visualization close stopped audio');
    await phase('closed');
    await vis.open();
    await heard();
    checks['closeReopenAudioContinues'] = true;
    final crashed = await state();
    final preCrashPosition = (await native.playerSnapshot()).positionMs.toInt();
    require(Process.killPid(crashed['pid'] as int),
        'Cannot stop our own smoke helper');
    await waitState((s) => s['running'] == false);
    await delay(500);
    await vis.poll();
    require(!vis.opened && vis.error != null, 'Renderer crash not reported');
    require(
        (await native.playerSnapshot()).positionMs.toInt() > preCrashPosition,
        'Renderer crash stopped audio');
    checks['ownedHelperCrashIsolation'] = vis.error;
    await vis.open();
    await heard();
    final formats = <String, dynamic>{};
    for (final file in [
      'mono8000.wav',
      'stereo44100.wav',
      'stereo48000.wav',
      'stereo96000.wav',
      'tone.mp3',
      'tone.flac',
      'tone.ogg'
    ]) {
      await model
          .addFiles([p.join(root, file)], mode: SourceAddMode.replaceAndPlay);
      formats[file] = await heard();
    }
    checks['localFormats'] = formats;
    await model.addFiles(
        [p.join(root, 'stereo48000.wav'), p.join(root, 'alt.wav')],
        mode: SourceAddMode.replaceAndPlay);
    await heard();
    await model.next();
    await heard();
    require(model.currentIndex == 1, 'Next did not switch');
    await model.previous();
    await heard();
    require(model.currentIndex == 0, 'Previous did not switch');
    await model.setTransition(mode: TransitionMode.original, durationMs: 1000);
    await model.addFiles([p.join(root, 'short.wav'), p.join(root, 'alt.wav')],
        mode: SourceAddMode.replaceAndPlay);
    await waitModel((s) => model.currentIndex == 1 && s.positionMs > 300);
    checks['automaticOriginalTransition'] = await heard();
    await model.setTransition(mode: TransitionMode.crossfade, durationMs: 500);
    await model.addFiles([p.join(root, 'short.wav'), p.join(root, 'alt.wav')],
        mode: SourceAddMode.replaceAndPlay);
    await waitModel((s) => model.currentIndex == 1 && s.positionMs > 300);
    checks['automaticCrossfadeTransition'] = await heard();
    await model.setTransition(mode: TransitionMode.original, durationMs: 1000);
    final streams = <String, dynamic>{};
    for (final item in [
      ('$http/tone.mp3', SourceKind.httpMedia),
      ('$https/tone.flac', SourceKind.httpMedia),
      ('$http/icy', SourceKind.liveStream),
      ('$http/live.m3u8', SourceKind.liveStream)
    ]) {
      await model.addSource(MediaSource.remote(item.$1, kind: item.$2),
          mode: SourceAddMode.replaceAndPlay);
      streams[item.$1] = await heard();
      if (item.$2 == SourceKind.httpMedia) {
        await model.seek(const Duration(seconds: 2));
        await waitModel((s) => s.positionMs > 2200);
        await heard();
      }
    }
    checks['remoteStreams'] = streams;
    await model.stop();
    await waitState((s) => s['rms'] == 0);
    checks['stopZeroPcm'] = true;
    checks['stopZeroInputRendering'] = await idleRendering('stop-zero-input');
    await model.addSource(MediaSource.remote('$http/stall'),
        mode: SourceAddMode.replaceAndPlay);
    await delay(1200);
    require((await state())['rms'] == 0, 'Buffering reused stale PCM');
    checks['bufferingZeroInputRendering'] =
        await idleRendering('buffering-zero-input');
    await model.stop();
    await model.addSource(MediaSource.remote('$http/disconnect'),
        mode: SourceAddMode.replaceAndPlay);
    await waitModel((s) => s.status == 'stopped' || s.error != null);
    await waitState((s) => s['rms'] == 0);
    checks['bufferingDisconnectZeroPcm'] = true;
    checks['disconnectZeroInputRendering'] =
        await idleRendering('disconnect-zero-input');
    await vis.close();
    await vis.save();
    final restored =
        VisualizationService(storage: vis.storage, library: vis.library);
    await restored.initialize();
    require(
        restored.selected == vis.selected &&
            restored.fps == vis.fps &&
            restored.width == vis.width &&
            restored.height == vis.height &&
            restored.favorites.contains(original) &&
            restored.presets.any((v) => v.title == 'Saját rács'),
        'Settings/imports not restored');
    restored.dispose();
    checks['settingsRestored'] = true;
    await vis.select(libraryGood.id);
    if (!vis.favorites.contains(libraryGood.id)) await vis.favorite();
    await vis.save();
    await File(libraryDamaged.path).writeAsString('corrupt managed copy');
    await File(p.join(root, 'restart-expected.json')).writeAsString(jsonEncode({
      'count': vis.presets.length,
      'selected': vis.selected,
      'fps': vis.fps,
      'width': vis.width,
      'height': vis.height,
      'favorites': vis.favorites.toList(),
      'damaged': libraryDamaged.id,
      'absentOriginal': absentOriginal,
      'imports': [
        for (final value in vis.presets.where((v) => !v.bundled))
          {'id': value.id, 'path': value.path, 'label': vis.label(value)}
      ]
    }));
    // Parent's kill-on-close job also covers a renderer still open at shutdown.
    await vis.open();
    await waitState((s) => s['ready'] == true);
    report['passed'] = true;
  } catch (e, stack) {
    report['error'] = '$e';
    report['stack'] = '$stack';
  } finally {
    report['helperPids'] = helperPids.toList();
    await File(p.join(root, restarting ? 'restart-smoke.json' : 'smoke.json'))
        .writeAsString(jsonEncode(report));
    await session.closeAll();
  }
}
