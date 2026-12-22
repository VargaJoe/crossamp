import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/visualization_library.dart';
import 'package:cross_amp/services/visualization_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// Service contracts through a mock MethodChannel; no renderer or audio proof.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('crossamp/visualizations');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory workspace;
  late VisualizationLibrary library;
  late VisualizationService service;
  late File storage;
  late List<MethodCall> calls;
  late Map<String, dynamic> nativeState;
  Future<Object?> Function(MethodCall)? behavior;
  var disposed = false;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('crossamp-viz-service-');
    final bundled = await Directory(p.join(workspace.path, 'bundled')).create();
    for (final name in ['Alpha', 'Beta', 'Gamma']) {
      await File(p.join(bundled.path, '$name.milk'))
          .writeAsString('[preset00]\nfDecay=0.9\n');
    }
    library = VisualizationLibrary(
      root: Directory(p.join(workspace.path, 'imports')),
      bundledDirectory: bundled,
    );
    storage = File(p.join(workspace.path, 'settings', 'visualizations.json'));
    service = VisualizationService(
        storage: storage, library: library, channel: channel);
    calls = [];
    behavior = null;
    disposed = false;
    nativeState = {
      'running': true,
      'visible': true,
      'audioActive': false,
      'ready': true,
      'error': '',
      'commands': 0,
      'outerWidth': 800,
      'outerHeight': 600,
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (behavior != null) return await behavior!(call);
      if (call.method == 'command' && (call.arguments as Map)['op'] == 1) {
        nativeState['preset'] = (call.arguments as Map)['path'];
      }
      if (call.method == 'command') {
        nativeState['commands'] = (nativeState['commands'] as int) + 1;
        return nativeState['commands'];
      }
      return call.method == 'state' ? nativeState : null;
    });
  });

  tearDown(() async {
    if (!disposed) service.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    if (await workspace.exists()) await workspace.delete(recursive: true);
  });

  Future<void> savedSettings(Map<String, dynamic> data) async {
    await storage.parent.create(recursive: true);
    await storage.writeAsString(jsonEncode(data));
  }

  Future<Map<String, dynamic>> readSettings() async =>
      jsonDecode(await storage.readAsString()) as Map<String, dynamic>;

  Future<VisualizationPreset> ownedPreset() async {
    final file =
        File(p.join(library.root.path, 'package-local', 'Custom.milk'));
    await file.parent.create(recursive: true);
    await file.writeAsString('[preset00]\nfDecay=0.1\n');
    return VisualizationPreset(
        id: 'custom',
        title: 'Custom',
        path: file.absolute.path,
        bundled: false);
  }

  List<Map<String, dynamic>> commands() => calls
      .where((call) => call.method == 'command')
      .map((call) => Map<String, dynamic>.from(call.arguments as Map))
      .toList();

  Future<void> until(bool Function() predicate) async {
    for (var i = 0; i < 30 && !predicate(); i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(predicate(), isTrue,
        reason: 'Expected asynchronous call not reached');
  }

  test('restores a visualization matched to the narrow classic playlist',
      () async {
    await savedSettings({'width': 275, 'height': 232});
    await service.initialize();
    expect([service.width, service.height], [275, 232]);
    await service.save();
    final saved = await readSettings();
    expect([saved['width'], saved['height']], [275, 232]);
  });

  test('restores owned imports and allowed settings, rejects escaped paths',
      () async {
    final imported = await ownedPreset();
    final foreign = File(p.join(workspace.path, 'External.milk'));
    await foreign.writeAsString('[preset00]\nfDecay=0.2\n');
    final escaped = VisualizationPreset(
        id: 'escaped', title: 'Escaped', path: foreign.path, bundled: false);
    final relative = VisualizationPreset(
        id: 'relative', title: 'Relative', path: 'unsafe.milk', bundled: false);
    await savedSettings({
      'imports': [imported.toJson(), escaped.toJson(), relative.toJson()],
      'selected': imported.id,
      'favorites': [imported.id, 'bundled:Beta.milk'],
      'fps': 60,
      'interval': 120,
      'random': true,
      'locked': true,
      'favoritesOnly': true,
      'width': 900,
      'height': 700,
    });
    await service.initialize();
    expect(service.presets, hasLength(4));
    expect(service.current!.path, imported.path);
    expect(service.choices.map((preset) => preset.id),
        ['bundled:Beta.milk', imported.id]);
    expect(service.fps, 60);
    expect(service.interval, 120);
    expect(service.random, isTrue);
    expect(service.locked, isTrue);
    expect(service.favoritesOnly, isTrue);
    expect([service.width, service.height], [900, 700]);
    expect(calls, isEmpty);
    await service.save();
    expect((await readSettings())['imports'], [imported.toJson()]);
  });

  test('restored linked import paths never become selectable', () async {
    final imported = await ownedPreset();
    final outside = await Directory(p.join(workspace.path, 'outside')).create();
    await File(p.join(outside.path, 'Outside.milk'))
        .writeAsString('[preset00]\nfDecay=0.3\n');
    final link = Link(p.join(library.root.path, 'linked'));
    await link.create(outside.path);
    await savedSettings({
      'imports': [
        imported.toJson(),
        VisualizationPreset(
                id: 'link',
                title: 'Link',
                path: p.join(link.path, 'Outside.milk'),
                bundled: false)
            .toJson(),
      ],
      'selected': 'link',
    });
    await service.initialize();
    expect(service.presets, hasLength(4));
    expect(service.presets.any((preset) => preset.id == 'link'), isFalse);
    expect(service.selected, 'bundled:Alpha.milk');
  });

  test('invalid settings values fall back and dimensions are clamped',
      () async {
    await savedSettings({
      'selected': 'missing',
      'fps': 999,
      'interval': -1,
      'width': 2,
      'height': 99999,
    });
    await service.initialize();
    expect(service.fps, 30);
    expect(service.interval, 30);
    expect([service.width, service.height], [275, 4096]);
    expect(service.selected, 'bundled:Alpha.milk');
  });

  test('unreadable and oversized settings retain a usable bundled selection',
      () async {
    await storage.parent.create(recursive: true);
    await storage.writeAsString('{broken');
    await service.initialize();
    expect(
        service.error, contains('Could not read saved visualization settings'));
    expect(service.current, isNotNull);
    service.dispose();
    disposed = true;
    final handle = await storage.open(mode: FileMode.write);
    await handle.truncate(1048577);
    await handle.close();
    final restored = VisualizationService(
        storage: storage, library: library, channel: channel);
    try {
      await restored.initialize();
      expect(restored.error, contains('too large'));
      expect(restored.current, isNotNull);
    } finally {
      restored.dispose();
    }
  });

  test('next and previous wrap; favorites filter controls the navigation set',
      () async {
    await service.initialize();
    await service.next(true);
    expect(service.current!.title, 'Gamma');
    await service.next();
    expect(service.current!.title, 'Alpha');
    await service.favorite();
    await service.select('bundled:Gamma.milk');
    await service.favorite();
    await service.settings(onlyFavorites: true);
    expect(service.choices.map((preset) => preset.title), ['Alpha', 'Gamma']);
    await service.next();
    expect(service.current!.title, 'Alpha');
    await service.next(true);
    expect(service.current!.title, 'Gamma');
    await service.favorite();
    await service.next();
    expect(service.current!.title, 'Alpha');
    expect(calls, isEmpty);
  });

  test('empty favorite filter reports a useful error without invalid selection',
      () async {
    await service.initialize();
    await service.settings(onlyFavorites: true);
    final selected = service.selected;
    await service.next();
    expect(service.selected, selected);
    expect(service.error, contains('No presets'));
    await service.randomPreset();
    expect(service.selected, selected);
    expect(calls, isEmpty);
  });

  test('random selection excludes current and honors the favorite filter',
      () async {
    await service.initialize();
    await service.randomPreset();
    expect(service.current!.title, isNot('Alpha'));
    await service.select('bundled:Beta.milk');
    await service.favorite();
    await service.select('bundled:Alpha.milk');
    await service.settings(onlyFavorites: true);
    await service.randomPreset();
    expect(service.current!.title, 'Beta');
    await service.randomPreset();
    expect(service.current!.title, 'Beta');
  });

  test('open configures dimensions, FPS, preset and rendering in order',
      () async {
    await service.initialize();
    await service.settings(frameRate: 60);
    service.width = 1000;
    service.height = 750;
    await service.open();
    expect(service.opened, isTrue);
    expect(calls.map((call) => call.method),
        ['open', 'command', 'command', 'command', 'command']);
    expect(commands(), [
      {'op': 3, 'a': 1000, 'b': 750, 'path': ''},
      {'op': 5, 'a': 60, 'b': 0, 'path': ''},
      {'op': 1, 'a': 0, 'b': 0, 'path': service.current!.path},
      {'op': 4, 'a': 1, 'b': 0, 'path': ''},
    ]);
  });

  test('queued open and selection cannot interleave native configuration',
      () async {
    await service.initialize();
    final gate = Completer<void>();
    behavior = (call) async {
      if (call.method == 'open') await gate.future;
      return call.method == 'state' ? nativeState : null;
    };
    final opening = service.open();
    final selecting = service.select('bundled:Beta.milk');
    await until(() => calls.isNotEmpty);
    expect(calls.single.method, 'open');
    expect(service.current!.title, 'Alpha');
    gate.complete();
    await Future.wait([opening, selecting]);
    expect(commands().map((command) => command['op']), [3, 5, 1, 4, 1]);
    expect(commands()[2]['path'], endsWith('Alpha.milk'));
    expect(commands().last['path'], endsWith('Beta.milk'));
    expect(service.current!.title, 'Beta');
  });

  test('hidden suspension is preserved across open and resume', () async {
    await service.initialize();
    await service.suspend(true);
    expect(calls, isEmpty);
    await service.open();
    expect(commands().last, {'op': 4, 'a': 0, 'b': 0, 'path': ''});
    final suspendedCount = calls.length;
    await service.suspend(true);
    expect(calls, hasLength(suspendedCount));
    await service.suspend(false);
    expect(commands().last, {'op': 4, 'a': 1, 'b': 0, 'path': ''});
    final resumedCount = calls.length;
    await service.suspend(false);
    expect(calls, hasLength(resumedCount));
    await service.suspend(true);
    expect(commands().last, {'op': 4, 'a': 0, 'b': 0, 'path': ''});
  });

  test('only supported settings persist and frame rate updates the open host',
      () async {
    await service.initialize();
    await service.open();
    calls.clear();
    await service.settings(frameRate: 17, seconds: 11);
    expect(service.fps, 30);
    expect(service.interval, 30);
    expect(commands(), isEmpty);
    await service.settings(
        frameRate: 15, seconds: 300, shuffle: true, pin: true);
    expect(commands().single, {'op': 5, 'a': 15, 'b': 0, 'path': ''});
    final data = await readSettings();
    expect([data['fps'], data['interval'], data['random'], data['locked']],
        [15, 300, true, true]);
  });

  test('automatic shuffle requires visible active audio and an unlocked host',
      () async {
    // Drive every poll explicitly. The periodic poll could otherwise shuffle
    // while settings() is still writing the unlocked state to disk.
    await runZoned(service.initialize,
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (_, parent, zone, period, callback) =>
              parent.createPeriodicTimer(zone, period, callback)..cancel(),
        ));
    await service.settings(shuffle: true, pin: true);
    await service.open();
    // Public interval is zero only in this test to make the switch due now.
    service.interval = 0;
    nativeState['audioActive'] = true;
    await service.poll();
    expect(service.current!.title, 'Alpha');
    await service.settings(pin: false);
    nativeState['visible'] = false;
    await service.poll();
    expect(service.current!.title, 'Alpha');
    nativeState['visible'] = true;
    nativeState['audioActive'] = false;
    await service.poll();
    expect(service.current!.title, 'Alpha');
    nativeState['audioActive'] = true;
    await service.suspend(true);
    await service.poll();
    expect(service.current!.title, 'Alpha');
    await service.suspend(false);
    await service.poll();
    expect(service.current!.title, isNot('Alpha'));
    expect((await readSettings())['selected'], service.selected);
  });

  test(
      'native navigation, random, lock and favorite events reach service state',
      () async {
    await service.initialize();
    await service.open();
    nativeState['event'] = 1;
    await service.poll();
    expect(service.current!.title, 'Beta');
    nativeState['event'] = 2;
    await service.poll();
    expect(service.current!.title, 'Alpha');
    nativeState['event'] = 3;
    await service.poll();
    expect(service.current!.title, isNot('Alpha'));
    nativeState['event'] = 4;
    await service.poll();
    expect(service.locked, isTrue);
    nativeState['event'] = 5;
    await service.poll();
    expect(service.favorites, contains(service.selected));
  });

  test('native errors notify once and clear after a successful state response',
      () async {
    await service.initialize();
    await service.open();
    final errors = <Object>[];
    service.onError = errors.add;
    nativeState['error'] = 'renderer unavailable';
    await service.poll();
    await service.poll();
    expect(errors, ['renderer unavailable']);
    expect(service.error, 'renderer unavailable');
    nativeState['error'] = '';
    await service.poll();
    expect(service.error, isNull);
  });

  test('queued preset does not inherit the previous native load error',
      () async {
    await service.initialize();
    await service.open();
    final errors = <Object>[];
    service.onError = errors.add;
    nativeState['error'] = 'previous shader failed';
    await service.poll();
    final sequence = (nativeState['commands'] as int) + 1;
    behavior = (call) async => call.method == 'state'
        ? nativeState
        : call.method == 'command'
            ? sequence
            : null;
    final beta = service.presets.firstWhere((v) => v.title == 'Beta');
    await service.select(beta.id);
    await service.poll();
    expect(service.current, beta);
    expect(service.error, isNull);
    expect(errors, ['previous shader failed']);
    nativeState
        .addAll({'commands': sequence, 'preset': beta.path, 'error': ''});
    await service.poll();
    expect(service.error, isNull);
    expect(errors, ['previous shader failed']);
  });

  test(
      'new load error is reported only after its command including uint32 wrap',
      () async {
    await service.initialize();
    await service.open();
    final errors = <Object>[];
    service.onError = errors.add;
    nativeState.addAll({'commands': 0xffffffff, 'error': 'previous error'});
    behavior = (call) async => call.method == 'state'
        ? nativeState
        : call.method == 'command'
            ? 0
            : null;
    await service.select(service.presets.last.id);
    await service.poll();
    expect(service.error, isNull);
    expect(errors, isEmpty);
    nativeState.addAll({'commands': 0, 'error': 'new preset shader failed'});
    await service.poll();
    await service.poll();
    expect(service.error, 'new preset shader failed');
    expect(errors, ['new preset shader failed']);
  });

  test('renderer exit remains visible while a preset command is pending',
      () async {
    await service.initialize();
    await service.open();
    final sequence = (nativeState['commands'] as int) + 1;
    behavior = (call) async => call.method == 'state'
        ? nativeState
        : call.method == 'command'
            ? sequence
            : null;
    await service.select(service.presets.last.id);
    nativeState.addAll({'running': false, 'error': 'renderer exited'});
    await service.poll();
    expect(service.error, 'renderer exited');
    expect(service.opened, isFalse);
  });

  test('failed open does not poison the command queue or prevent recovery',
      () async {
    await service.initialize();
    var failed = false;
    behavior = (call) async {
      if (call.method == 'open' && !failed) {
        failed = true;
        throw PlatformException(code: 'renderer_failed', message: 'not ready');
      }
      return call.method == 'state' ? nativeState : null;
    };
    await expectLater(service.open(), throwsA(isA<PlatformException>()));
    expect(service.opened, isFalse);
    expect(service.error, contains('renderer_failed'));
    await service.open().timeout(const Duration(seconds: 2));
    expect(service.opened, isTrue);
    expect(service.error, isNull);
  });

  test('failed close still permits a later open without a stuck serial queue',
      () async {
    await service.initialize();
    await service.open();
    var failed = false;
    behavior = (call) async {
      if (call.method == 'close' && !failed) {
        failed = true;
        throw PlatformException(code: 'close_failed');
      }
      return call.method == 'state' ? nativeState : null;
    };
    await expectLater(service.close(), throwsA(isA<PlatformException>()));
    expect(service.opened, isFalse);
    expect(service.error, contains('close_failed'));
    await service.open().timeout(const Duration(seconds: 2));
    expect(service.opened, isTrue);
  });

  test('polls do not overlap and a channel failure permits the next poll',
      () async {
    await service.initialize();
    await service.open();
    calls.clear();
    final gate = Completer<Map<String, dynamic>>();
    behavior =
        (call) async => call.method == 'state' ? await gate.future : null;
    final polling = service.poll();
    await until(() => calls.any((call) => call.method == 'state'));
    await service.poll();
    expect(calls.where((call) => call.method == 'state'), hasLength(1));
    gate.completeError(PlatformException(code: 'state_failed'));
    await polling;
    expect(service.error, contains('state_failed'));
    behavior = null;
    await service.poll().timeout(const Duration(seconds: 2));
    expect(calls.where((call) => call.method == 'state'), hasLength(2));
  });

  test('native window closure saves current preset and stops further polling',
      () async {
    await service.initialize();
    await service.select('bundled:Beta.milk');
    await service.open();
    calls.clear();
    nativeState['running'] = false;
    nativeState['visible'] = false;
    await service.poll();
    expect(service.opened, isFalse);
    expect(calls.map((call) => call.method), ['state', 'close']);
    expect((await readSettings())['selected'], 'bundled:Beta.milk');
    await service.poll();
    expect(calls, hasLength(2));
  });

  test('visible window dimensions persist while fullscreen geometry is ignored',
      () async {
    await service.initialize();
    await service.open();
    nativeState['outerWidth'] = 1200;
    nativeState['outerHeight'] = 900;
    await service.poll();
    expect([service.width, service.height], [1200, 900]);
    nativeState['fullscreen'] = true;
    nativeState['outerWidth'] = 4096;
    nativeState['outerHeight'] = 2160;
    await service.poll();
    expect([service.width, service.height], [1200, 900]);
    await service.close();
    final data = await readSettings();
    expect([data['width'], data['height']], [1200, 900]);
  });

  test('import selection and favorites survive a complete service restart',
      () async {
    await service.initialize();
    final input = await File(p.join(workspace.path, 'Árvíztűrő.MILK'))
        .writeAsString('[preset00]\nfDecay=0.2\n');
    await service.importFiles([input.path]);
    final imported = service.presets.singleWhere((preset) => !preset.bundled);
    await service.select(imported.id);
    await service.favorite();
    await service.settings(
        frameRate: 60, seconds: 60, shuffle: true, onlyFavorites: true);
    await service.save();
    expect(await File('${storage.path}.tmp').exists(), isFalse);
    service.dispose();
    disposed = true;
    final restored = VisualizationService(
        storage: storage, library: library, channel: channel);
    try {
      await restored.initialize();
      expect(restored.current!.toJson(), imported.toJson());
      expect(restored.favorites, {imported.id});
      expect(restored.choices.single.id, imported.id);
      expect(
          [restored.fps, restored.interval, restored.random], [60, 60, true]);
      expect(calls, isEmpty);
    } finally {
      restored.dispose();
    }
  });

  test(
      'concurrent persistence keeps the last snapshot and recovers after failure',
      () async {
    await service.initialize();
    service.selected = 'bundled:Beta.milk';
    final first = service.save();
    service.selected = 'bundled:Gamma.milk';
    final second = service.save();
    await Future.wait([first, second]);
    expect((await readSettings())['selected'], 'bundled:Gamma.milk');
    await storage.delete();
    await storage.parent.delete();
    await File(storage.parent.path).writeAsString('blocks directory creation');
    await expectLater(service.save(), throwsA(isA<FileSystemException>()));
    await File(storage.parent.path).delete();
    service.selected = 'bundled:Alpha.milk';
    await service.save().timeout(const Duration(seconds: 2));
    expect((await readSettings())['selected'], 'bundled:Alpha.milk');
  });

  test('stale poll cannot close a newly reopened native window', () async {
    await service.initialize();
    await service.open();
    calls.clear();
    final gate = Completer<Map<String, dynamic>>();
    behavior =
        (call) async => call.method == 'state' ? await gate.future : null;
    final polling = service.poll();
    await until(() => calls.any((call) => call.method == 'state'));
    await service.close();
    await service.open();
    gate.complete({'running': false, 'visible': false, 'audioActive': false});
    await polling;
    expect(service.opened, isTrue);
    expect(calls.where((call) => call.method == 'close'), hasLength(1));
  });

  test('dispose prevents queued open from recreating a native window',
      () async {
    await service.initialize();
    final gate = Completer<void>();
    behavior = (call) async {
      if (call.method == 'open') await gate.future;
      return call.method == 'state' ? nativeState : null;
    };
    final opening = service.open();
    await until(() => calls.any((call) => call.method == 'open'));
    final queued = service.open();
    service.dispose();
    disposed = true;
    gate.complete();
    await Future.wait([
      opening.catchError((Object _) {}),
      queued.catchError((Object _) {}),
    ]).timeout(const Duration(seconds: 2));
    expect(calls.where((call) => call.method == 'open'), hasLength(1));
    final count = calls.length;
    await service.poll();
    expect(calls, hasLength(count));
  });

  test('in-flight poll ignores navigation events after service disposal',
      () async {
    await service.initialize();
    await service.open();
    calls.clear();
    final gate = Completer<Map<String, dynamic>>();
    behavior =
        (call) async => call.method == 'state' ? await gate.future : null;
    final polling = service.poll();
    await until(() => calls.any((call) => call.method == 'state'));
    final selected = service.selected;
    service.dispose();
    disposed = true;
    gate.complete({'running': true, 'event': 1});
    await polling;
    expect(service.selected, selected);
    expect(commands(), isEmpty);
  });

  test('import progress is published and cancel is not queued behind import',
      () async {
    await service.initialize();
    final input = await File(p.join(workspace.path, 'New.milk'))
        .writeAsString('[preset00]\n');
    final states = <bool>[];
    service.addListener(() {
      states.add(service.importing);
      if (service.importing && service.importProgress == 'Preparing import…') {
        service.cancelImport();
      }
    });
    await service.importFiles([input.path]);
    expect(states, contains(true));
    expect(states.last, isFalse);
    expect(service.importProgress, isNull);
    expect(service.importSummary, contains('canceled'));
    expect(service.presets.every((v) => v.bundled), isTrue);
    expect(await library.root.exists(), isFalse);
    expect(await input.readAsString(), '[preset00]\n');
  });

  test('cancel is unavailable once an import starts saving', () async {
    await service.initialize();
    final input = await File(p.join(workspace.path, 'Saved.milk'))
        .writeAsString('[preset00]\n');
    var savingObserved = false;
    service.addListener(() {
      if (service.importing && !service.canCancelImport) {
        savingObserved = true;
        service.cancelImport();
        expect(service.importProgress, 'Saving import…');
      }
    });
    await service.importFiles([input.path]);
    expect(savingObserved, isTrue);
    expect(service.presets.where((v) => !v.bundled), hasLength(1));
    expect((await readSettings())['imports'], hasLength(1));
    expect(service.importSummary, startsWith('Presets added: 1.'));
  });

  test('an import finishing after disposal does not save settings', () async {
    service.dispose();
    final delayedLibrary = _DeferredImportLibrary(library);
    service = VisualizationService(
        storage: storage, library: delayedLibrary, channel: channel);
    await service.initialize();
    final importing = service.importFiles(['pending.milk']);
    await delayedLibrary.entered.future;
    service.dispose();
    disposed = true;
    delayedLibrary.result
        .complete(VisualizationImport(presets: [], warnings: []));
    await importing;
    expect(await storage.exists(), isFalse);
    expect(service.presets.every((v) => v.bundled), isTrue);
  });

  test('new imports are visible when favorites-only was selected', () async {
    await service.initialize();
    await service.settings(onlyFavorites: true);
    final input = await File(p.join(workspace.path, 'New.milk'))
        .writeAsString('[preset00]\n');
    await service.importFiles([input.path]);
    expect(service.favoritesOnly, isFalse);
    expect(service.choices.any((v) => !v.bundled), isTrue);
    expect(service.importing, isFalse);
    expect(service.importProgress, isNull);
  });

  test('close does not wait for an unfinished import', () async {
    service.dispose();
    final delayedLibrary = _DeferredImportLibrary(library);
    service = VisualizationService(
        storage: storage, library: delayedLibrary, channel: channel);
    await service.initialize();
    await service.open();
    calls.clear();
    final importing = service.importFiles(['pending.milk']);
    await delayedLibrary.entered.future;
    try {
      await service.close().timeout(const Duration(seconds: 2));
      expect(service.opened, isFalse);
      expect(calls.where((call) => call.method == 'close'), hasLength(1));
      expect(delayedLibrary.result.isCompleted, isFalse);
    } finally {
      delayedLibrary.result
          .complete(VisualizationImport(presets: [], warnings: []));
      await importing.catchError((Object _) {});
    }
  });

  test('bad saved row cannot hide later valid or damaged imports', () async {
    final good = await ownedPreset();
    final missing = VisualizationPreset(
        id: 'missing',
        title: 'Missing',
        path:
            p.join(library.root.absolute.path, 'package-missing', 'Gone.milk'),
        bundled: false);
    await savedSettings({
      'imports': [42, good.toJson(), missing.toJson()],
      'selected': good.id,
      'favorites': [good.id, 'ghost']
    });
    await service.initialize();
    expect(service.current!.id, good.id);
    expect(service.presets.last.warning, contains('missing'));
    expect(service.favorites, {good.id});
    expect(service.error, contains('Invalid saved entries skipped: 1'));
    expect(service.error, contains('Imports to check: 1'));
  });

  test('capacity rejects the whole import before making managed copies',
      () async {
    await service.initialize();
    final folder = await Directory(p.join(workspace.path, 'source')).create();
    for (var i = 0; i < 2; i++) {
      await File(p.join(folder.path, '$i.milk')).writeAsString('[preset00]\n');
    }
    final bundled = service.presets.first;
    service.presets = List.generate(
        511,
        (i) => VisualizationPreset(
            id: 'fixture:$i', title: '$i', path: bundled.path, bundled: true));
    await service.importFolder(folder.path);
    expect(service.presets, hasLength(511));
    expect(service.error, contains('Remaining preset slots: 1'));
    expect(service.importSummary, contains('No presets added'));
    expect(service.importSummary, contains('Remaining preset slots: 1'));
    expect(await library.root.exists(), isFalse);
    expect(await folder.list().length, 2);
  });

  test('repeat imports have distinct labels and removal preserves other copies',
      () async {
    await service.initialize();
    final source = await File(p.join(workspace.path, 'Saját.milk'))
        .writeAsString('[preset00]\nfDecay=0.2\n');
    await service.importFiles([source.path]);
    await service.importFiles([source.path]);
    final imported = service.presets.where((v) => !v.bundled).toList();
    expect(imported.map((v) => v.id).toSet(), hasLength(2));
    expect(service.label(imported[0]), isNot(service.label(imported[1])));
    await service.select(imported.first.id);
    await service.favorite();
    await service.open();
    await service.removeImport(imported.first.id);
    expect(service.current!.bundled, isTrue);
    expect(service.favorites, isNot(contains(imported.first.id)));
    expect(await File(imported.first.path).parent.exists(), isFalse);
    expect(await File(imported.last.path).exists(), isTrue);
    expect(await source.readAsString(), '[preset00]\nfDecay=0.2\n');
    expect((await readSettings())['imports'], [imported.last.toJson()]);
    expect(commands().last['path'], service.current!.path);
  });

  test('failed removal persistence preserves managed files and metadata',
      () async {
    await service.initialize();
    final source = await File(p.join(workspace.path, 'Source.milk'))
        .writeAsString('[preset00]\n');
    await service.importFiles([source.path]);
    final imported = service.presets.last;
    await service.select(imported.id);
    await service.favorite();
    await service.open();
    await storage.delete();
    await storage.parent.delete();
    await File(storage.parent.path).writeAsString('blocked');
    await expectLater(
        service.removeImport(imported.id), throwsA(isA<FileSystemException>()));
    expect(service.current!.id, imported.id);
    expect(service.favorites, contains(imported.id));
    expect(await File(imported.path).exists(), isTrue);
    expect(commands().last['path'], imported.path);
  });

  test('restored normalized package paths keep sibling files on removal',
      () async {
    final first = await ownedPreset();
    final secondPath = p.join(p.dirname(first.path), 'Other.milk');
    await File(secondPath).writeAsString('[preset00]\n');
    final second = VisualizationPreset(
        id: 'other',
        title: 'Other',
        path: '${p.dirname(first.path)}${p.separator}.${p.separator}Other.milk',
        bundled: false);
    await savedSettings({
      'imports': [first.toJson(), second.toJson()]
    });
    await service.initialize();
    expect(service.presets.last.path, secondPath);
    await service.removeImport(first.id);
    expect(await File(secondPath).exists(), isTrue);
  });

  test('shared package stays until its last preset is removed', () async {
    await service.initialize();
    final source = await Directory(p.join(workspace.path, 'source')).create();
    for (final name in ['one', 'two']) {
      await File(p.join(source.path, '$name.milk'))
          .writeAsString('[preset00]\n');
    }
    await service.importFolder(source.path);
    final imported = service.presets.where((v) => !v.bundled).toList();
    final package = File(imported.first.path).parent;
    await service.removeImport(imported.first.id);
    expect(await package.exists(), isTrue);
    expect(await File(imported.last.path).exists(), isTrue);
    await service.removeImport(imported.last.id);
    expect(await package.exists(), isFalse);
    expect(await source.list().length, 2);
  });

  test('last remaining import closes renderer before removing its package',
      () async {
    final imported = await ownedPreset();
    await service.initialize();
    service.presets = [imported];
    await service.select(imported.id);
    await service.open();
    calls.clear();
    await service.removeImport(imported.id);
    expect(service.presets, isEmpty);
    expect(service.selected, isEmpty);
    expect(service.opened, isFalse);
    expect(calls.map((call) => call.method), ['close']);
    expect(await File(imported.path).parent.exists(), isFalse);
  });

  test('Windows case aliases retain shared package during removal', () async {
    if (!Platform.isWindows) return;
    final first = await ownedPreset();
    final secondPath = p.join(p.dirname(first.path), 'Other.milk');
    await File(secondPath).writeAsString('[preset00]\n');
    final second = VisualizationPreset(
        id: 'other',
        title: 'Other',
        path: secondPath.toLowerCase(),
        bundled: false);
    await savedSettings({
      'imports': [first.toJson(), second.toJson()]
    });
    await service.initialize();
    expect(service.presets.where((v) => !v.bundled), hasLength(2));
    expect(service.label(first), contains('Earlier import'));
    expect(service.packageId(first), service.packageId(second));
    expect(service.importPackages.single['count'], 2);
    await service.removeImport(first.id);
    expect(await File(secondPath).exists(), isTrue);
  });

  test('package removal deletes shared images and keeps a repeated import',
      () async {
    await service.initialize();
    final source =
        await Directory(p.join(workspace.path, 'Small pack')).create();
    for (final name in ['One', 'Two']) {
      await File(p.join(source.path, '$name.milk'))
          .writeAsString('[preset00]\n');
    }
    await service.importFolder(source.path);
    await service.importFolder(source.path);
    final groups = service.importPackages;
    expect(groups, hasLength(2));
    expect(groups.first['label'], contains('Small pack'));
    expect(groups.first['label'], isNot(groups.last['label']));
    final first = service.presets.firstWhere((v) => !v.bundled);
    final package = File(first.path).parent;
    final texture = File(p.join(package.path, 'textures', 'shared.png'));
    await texture.parent.create();
    await texture.writeAsBytes([1, 2, 3]);
    await service.select(first.id);
    await service.favorite();
    await service.settings(onlyFavorites: true);
    await service.open();
    calls.clear();
    await service.removePackage(groups.first['id'] as String, expectedCount: 2);
    expect(await package.exists(), isFalse);
    expect(service.importedCount, 2);
    expect(service.importPackages.single['id'], groups.last['id']);
    expect(service.current!.bundled, isTrue);
    expect(service.favorites, isEmpty);
    expect(service.favoritesOnly, isFalse);
    expect(commands(), hasLength(1));
    expect(commands().single['path'], service.current!.path);
    expect(await source.list().length, 2);
    final restored = VisualizationService(
        storage: storage, library: library, channel: channel);
    try {
      await restored.initialize();
      expect(restored.importedCount, 2);
      expect(restored.importPackages, service.importPackages);
    } finally {
      restored.dispose();
    }
  });

  test(
      'all removal preserves built-ins and does not switch an unrelated current preset',
      () async {
    await service.initialize();
    final source = await File(p.join(workspace.path, 'One.milk'))
        .writeAsString('[preset00]\n');
    await service.importFiles([source.path]);
    await service.importFiles([source.path]);
    await service.open();
    final selectedBefore = service.selected;
    calls.clear();
    await service.removeAllImports(expectedCount: 2);
    expect(service.presets, hasLength(3));
    expect(service.presets.every((v) => v.bundled), isTrue);
    expect(service.selected, selectedBefore);
    expect(commands(), isEmpty);
    expect(service.importPackages, isEmpty);
    expect((await readSettings())['imports'], isEmpty);
    expect(await library.root.list().length, 0);
    expect(await source.exists(), isTrue);
  });

  test(
      'bulk removal rejects stale counts and unknown package ids before changing state',
      () async {
    await service.initialize();
    final source = await File(p.join(workspace.path, 'One.milk'))
        .writeAsString('[preset00]\n');
    await service.importFiles([source.path]);
    final first = service.presets.last;
    await expectLater(
        service.removePackage(service.packageId(first), expectedCount: 2),
        throwsFormatException);
    await expectLater(
        service.removePackage('package-unknown', expectedCount: 1),
        throwsFormatException);
    await expectLater(
        service.removeAllImports(expectedCount: 0), throwsFormatException);
    expect(service.importedCount, 1);
    expect(await File(first.path).exists(), isTrue);
    expect((await readSettings())['imports'], hasLength(1));
  });

  test(
      'bulk save failure restores active selection, favorites and every owned file',
      () async {
    await service.initialize();
    final source = await File(p.join(workspace.path, 'One.milk'))
        .writeAsString('[preset00]\n');
    await service.importFiles([source.path]);
    await service.importFiles([source.path]);
    final first = service.presets.last;
    await service.select(first.id);
    await service.favorite();
    await service.settings(onlyFavorites: true);
    await service.open();
    await storage.delete();
    await storage.parent.delete();
    await File(storage.parent.path).writeAsString('blocked');
    await expectLater(service.removeAllImports(expectedCount: 2),
        throwsA(isA<FileSystemException>()));
    expect(service.importedCount, 2);
    expect(service.current!.id, first.id);
    expect(service.favoritesOnly, isTrue);
    expect(service.favorites, {first.id});
    for (final preset in service.presets.where((v) => !v.bundled)) {
      expect(await File(preset.path).exists(), isTrue);
    }
    expect(commands().last['path'], first.path);
  });

  test('all removal closes renderer when no built-in or custom preset remains',
      () async {
    final imported = await ownedPreset();
    await service.initialize();
    service.presets = [imported];
    await service.select(imported.id);
    await service.open();
    calls.clear();
    await service.removeAllImports(expectedCount: 1);
    expect(service.opened, isFalse);
    expect(service.selected, isEmpty);
    expect(calls.map((call) => call.method), ['close']);
    expect(await File(imported.path).parent.exists(), isFalse);
  });

  test('last-import failed save reopens without deadlocking the serial queue',
      () async {
    final imported = await ownedPreset();
    await service.initialize();
    service.presets = [imported];
    await service.select(imported.id);
    await service.open();
    await storage.delete();
    await storage.parent.delete();
    await File(storage.parent.path).writeAsString('blocked');
    await expectLater(
        service
            .removeAllImports(expectedCount: 1)
            .timeout(const Duration(seconds: 2)),
        throwsA(isA<FileSystemException>()));
    expect(service.current!.id, imported.id);
    expect(service.opened, isTrue);
    expect(await File(imported.path).exists(), isTrue);
    await File(storage.parent.path).delete();
    await service.select(imported.id).timeout(const Duration(seconds: 2));
    expect(commands().last['path'], imported.path);
  });

  test(
      'active removal retains old files until the native fallback is acknowledged',
      () async {
    await service.initialize();
    final source = await File(p.join(workspace.path, 'One.milk'))
        .writeAsString('[preset00]\n');
    await service.importFiles([source.path]);
    final imported = service.presets.last;
    await service.select(imported.id);
    await service.open();
    final fallback = service.presets.first.path;
    var acknowledged = false;
    behavior = (call) async {
      if (call.method == 'state') {
        return {
          ...nativeState,
          'preset': acknowledged ? fallback : imported.path
        };
      }
      if (call.method == 'command') return nativeState['commands'];
      return null;
    };
    final removal = service.removeAllImports(expectedCount: 1);
    await until(() => calls.any((call) => call.method == 'state'));
    expect(await File(imported.path).exists(), isTrue);
    expect((await readSettings())['imports'], hasLength(1));
    acknowledged = true;
    await removal;
    expect(await File(imported.path).parent.exists(), isFalse);
    expect(service.current!.bundled, isTrue);
  });

  test('failed native fallback preserves import manifest and files', () async {
    await service.initialize();
    final source = await File(p.join(workspace.path, 'One.milk'))
        .writeAsString('[preset00]\n');
    await service.importFiles([source.path]);
    final imported = service.presets.last;
    await service.select(imported.id);
    await service.open();
    behavior = (call) async => call.method == 'state'
        ? {'running': false}
        : call.method == 'command'
            ? 100
            : null;
    await expectLater(
        service.removeAllImports(expectedCount: 1), throwsStateError);
    expect(service.selected, imported.id);
    expect(await File(imported.path).exists(), isTrue);
    expect((await readSettings())['imports'], hasLength(1));
  });

  test('stale matching fallback status cannot acknowledge a queued removal',
      () async {
    await service.initialize();
    final source = await File(p.join(workspace.path, 'One.milk'))
        .writeAsString('[preset00]\n');
    await service.importFiles([source.path]);
    final imported = service.presets.last;
    await service.select(imported.id);
    await service.open();
    final fallback = service.presets.first.path;
    var processed = 5;
    behavior = (call) async => call.method == 'command'
        ? 6
        : call.method == 'state'
            ? {...nativeState, 'commands': processed, 'preset': fallback}
            : null;
    calls.clear();
    final removal = service.removeAllImports(expectedCount: 1);
    await until(() => calls.any((call) => call.method == 'state'));
    expect(await File(imported.path).exists(), isTrue);
    expect((await readSettings())['imports'], hasLength(1));
    processed = 6;
    await removal;
    expect(await File(imported.path).parent.exists(), isFalse);
  });

  test('close cancels an unfinished open before late configuration resumes',
      () async {
    await service.initialize();
    final gate = Completer<void>();
    behavior = (call) async {
      if (call.method == 'open') await gate.future;
      return call.method == 'state' ? nativeState : null;
    };
    final opening = service.open();
    await until(() => calls.any((call) => call.method == 'open'));
    try {
      await service.close().timeout(const Duration(seconds: 2));
      expect(service.opened, isFalse);
      expect(calls.where((call) => call.method == 'close'), hasLength(1));
      expect(gate.isCompleted, isFalse);
    } finally {
      gate.complete();
      await opening.catchError((Object _) {});
    }
    expect(service.opened, isFalse);
    expect(commands(), isEmpty);
  });
}

class _DeferredImportLibrary extends VisualizationLibrary {
  _DeferredImportLibrary(VisualizationLibrary original)
      : super(root: original.root, bundledDirectory: original.bundledDirectory);

  final entered = Completer<void>();
  final result = Completer<VisualizationImport>();

  @override
  Future<VisualizationImport> importFiles(List<String> paths,
      {int capacity = VisualizationLibrary.maxPresets,
      void Function(String)? onProgress,
      bool Function()? isCancelled}) {
    entered.complete();
    return result.future;
  }
}
