import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/visualization_service.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

/// Real production AOT/audio-device/projectM proof. Audio stays muted because
/// the independent PCM lane is after EQ/balance and before player volume.
Future<void> main(List<String> arguments) async {
  await app.main(arguments);
  if (arguments.isNotEmpty && arguments.first == 'multi_window') return;
  const root = String.fromEnvironment('CROSSAMP_COMMUNITY_ROOT');
  const http = String.fromEnvironment('CROSSAMP_COMMUNITY_HTTP');
  const https = String.fromEnvironment('CROSSAMP_COMMUNITY_HTTPS');
  const channel = MethodChannel('crossamp/visualizations');
  final session = app.activeSession!;
  final model = session.owner!;
  final report = <String, dynamic>{'checks': <String, dynamic>{}};
  final checks = report['checks'] as Map<String, dynamic>;
  final helperPids = <int>{};
  late VisualizationService vis;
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

  Future<void> preset(String title) async {
    final value = vis.presets.firstWhere((v) => v.title.contains(title));
    await vis.select(value.id);
    if (!vis.opened) return;
    await waitState((s) => s['preset'] == value.path && s['error'] == '');
    await delay(400);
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

  try {
    for (var i = 0; i < 100 && session.data.isEmpty; i++) {
      await delay(100);
    }
    vis = session.visualizations!;
    require(vis.presets.length >= 7, 'Missing licensed starter presets');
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
    await waitState((s) => s['ready'] == true && s['visible'] == true);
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
    final custom = Directory(p.join(root, 'unicode-import', 'őrült presetek'));
    await Directory(p.join(custom.path, 'textures')).create(recursive: true);
    await File(p.join(bundled, 'CrossAmp - texture lattice.milk'))
        .copy(p.join(custom.path, 'Saját rács.milk'));
    await File(p.join(bundled, 'textures', 'crossamp_grid.png'))
        .copy(p.join(custom.path, 'textures', 'crossamp_grid.png'));
    await vis.importFolder(custom.path);
    await preset('Saját rács');
    checks['importWithExternalTexture'] = await heard();
    await vis.command(6, path: p.join(root, 'imported-texture.bmp'));
    await delay();
    for (final stage in ['comp', 'warp']) {
      final invalid = File(p.join(root, 'broken-$stage.milk'));
      await invalid.writeAsString('MILKDROP_PRESET_VERSION=201\n'
              'PSVERSION_$stage=2\n[preset00]\n${stage}_1=`shader_body { syntax INVALID; }\n'
          .replaceFirst(
              'PSVERSION_$stage', 'PSVERSION_${stage.toUpperCase()}'));
      await vis.command(1, path: invalid.path);
      final failed = await waitState((s) => (s['error'] as String).isNotEmpty);
      checks['broken-$stage'] = failed['error'];
      await preset('audio chroma');
      await heard();
    }
    await vis.command(3, a: 620, b: 460);
    await waitState((s) => s['outerWidth'] == 620 && s['outerHeight'] == 460);
    await vis.command(8,
        a: 0x7a); // F11 through the real native window procedure.
    checks['fullscreen'] = await waitState((s) => s['fullscreen'] == true);
    await vis.command(8, a: 0x1b);
    checks['escape'] = await waitState((s) => s['fullscreen'] == false);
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
    await windowManager.restore();
    await waitState((s) => s['visible'] == true);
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
    await model.addSource(MediaSource.remote('$http/stall'),
        mode: SourceAddMode.replaceAndPlay);
    await delay(1200);
    require((await state())['rms'] == 0, 'Buffering reused stale PCM');
    await model.stop();
    await model.addSource(MediaSource.remote('$http/disconnect'),
        mode: SourceAddMode.replaceAndPlay);
    await waitModel((s) => s.status == 'stopped' || s.error != null);
    await waitState((s) => s['rms'] == 0);
    checks['bufferingDisconnectZeroPcm'] = true;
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
    // Parent's kill-on-close job also covers a renderer still open at shutdown.
    await vis.open();
    await waitState((s) => s['ready'] == true);
    report['passed'] = true;
  } catch (e, stack) {
    report['error'] = '$e';
    report['stack'] = '$stack';
  }
  report['helperPids'] = helperPids.toList();
  await File(p.join(root, 'smoke.json')).writeAsString(jsonEncode(report));
  await session.closeAll();
}
