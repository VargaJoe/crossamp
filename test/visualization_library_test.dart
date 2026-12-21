import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_amp/services/visualization_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory workspace;
  late Directory source;
  late Directory managed;
  late VisualizationLibrary library;

  setUp(() async {
    workspace =
        await Directory.systemTemp.createTemp('crossamp-visualizations-');
    source = await Directory(p.join(workspace.path, 'source')).create();
    managed = Directory(p.join(workspace.path, 'imports'));
    library = VisualizationLibrary(
      root: managed,
      bundledDirectory: Directory(p.join(workspace.path, 'bundled')),
    );
  });

  tearDown(() async {
    if (await workspace.exists()) await workspace.delete(recursive: true);
  });

  Future<File> preset(String name, [String body = 'fDecay=0.95\n']) async {
    final file = File(p.join(source.path, name));
    await file.parent.create(recursive: true);
    return file.writeAsString('[preset00]\n$body');
  }

  Future<File> texture(String name, [int width = 1, int height = 1]) async {
    final file = File(p.join(source.path, name));
    await file.parent.create(recursive: true);
    return file.writeAsBytes(_png(width, height));
  }

  Future<void> expectNoPackage() async {
    expect(
        await managed.exists() ? await managed.list().toList() : [], isEmpty);
  }

  test('Unicode JSON roundtrip and managed copies preserve the original bytes',
      () async {
    final file = await preset(
        'Árvíztűrő tükörfúrógép.MILK', '// ő és ü\r\nfDecay=0.95\r\n');
    final before = await file.readAsBytes();
    final result = await library.importFiles([file.path]);
    expect(result.warnings, isEmpty);
    final item = result.presets.single;
    expect(item.title, 'Árvíztűrő tükörfúrógép');
    expect(item.bundled, isFalse);
    expect(p.extension(item.path), '.milk');
    expect(VisualizationLibrary.ownsPath(managed, item.path), isTrue);
    expect(await File(item.path).readAsBytes(), before);
    final restored = VisualizationPreset.fromJson(
        jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>);
    expect(restored.toJson(), item.toJson());
    await file.writeAsString('[preset00]\nfDecay=0\n');
    expect(await File(restored.path).readAsBytes(), before);
    final next = await library.importFiles([file.path]);
    expect(next.presets.single.path, isNot(item.path));
    expect(await File(item.path).readAsBytes(), before);
  });

  test('rejects malformed persisted metadata and paths outside the root', () {
    expect(() => VisualizationPreset.fromJson({'id': 'bad'}),
        throwsFormatException);
    expect(VisualizationLibrary.ownsPath(managed, source.path), isFalse);
    expect(VisualizationLibrary.ownsPath(managed, managed.path), isFalse);
    expect(VisualizationLibrary.ownsPath(managed, 'relative.milk'), isFalse);
    expect(
        VisualizationLibrary.ownsPath(
            managed, p.join(managed.path, '..', 'escape.milk')),
        isFalse);
  });

  test(
      'folder import stores only a basename and timestamp and accepts legacy metadata',
      () async {
    await preset('One.milk');
    final result = await library.importFolder(source.path);
    final item = result.presets.single;
    expect(item.packageName, 'source');
    expect(item.importedAt, isNotNull);
    expect(item.toJson()['packageName'], isNot(contains(workspace.path)));
    final legacy = item.toJson()
      ..remove('packageName')
      ..remove('importedAt');
    expect(VisualizationPreset.fromJson(legacy).packageName, isNull);
    for (final name in ['../source', r'C:\private\source', 'bad\nname']) {
      expect(
          () => VisualizationPreset.fromJson(
              {...item.toJson(), 'packageName': name}),
          throwsFormatException);
    }
    expect(
        () => VisualizationPreset.fromJson(
            {...item.toJson(), 'importedAt': 'broken'}),
        throwsFormatException);
  });

  test(
      'common pack root discovers sibling presets and textures but presets-only does not ascend',
      () async {
    await preset('presets/One.milk',
        'MILKDROP_PRESET_VERSION=201\nPSVERSION_COMP=2\ncomp_1=`ret=tex2D(sampler_leaf,uv).xyz;\n');
    await texture('textures/leaf.png');
    final rootImport = await library.importFolder(source.path);
    expect(rootImport.presets, hasLength(1));
    expect(rootImport.warnings, isEmpty);
    expect(
        await File(p.join(p.dirname(rootImport.presets.single.path), 'textures',
                'leaf.png'))
            .exists(),
        isTrue);
    final presetsOnly =
        await library.importFolder(p.join(source.path, 'presets'));
    expect(presetsOnly.presets, isEmpty);
    expect(presetsOnly.warnings.join(' '), contains('leaf'));
  });

  test(
      'imports a depth-four folder with shared recursively discovered textures',
      () async {
    await preset(
        'a/b/c/d/First.MILK',
        'MILKDROP_PRESET_VERSION=201\nPSVERSION=2\n'
            'comp_1=`ret = tex2D(sampler_fc_leaves, uv).xyz;\n');
    await preset('a/Second.milk');
    final image = await texture('textures/nested/Leaves.PNG');
    final result = await library.importFolder(source.path);
    expect(result.warnings, isEmpty);
    expect(result.presets, hasLength(2));
    expect(result.presets.map((item) => File(item.path).parent.path).toSet(),
        hasLength(1));
    final importedImage = File(p.join(
        File(result.presets.first.path).parent.path, 'textures', 'Leaves.png'));
    final original = await image.readAsBytes();
    expect(await importedImage.readAsBytes(), original);
    await image.writeAsBytes([1, 2, 3]);
    expect(await importedImage.readAsBytes(), original);
    expect(await importedImage.parent.list().length, 1);
  });

  test(
      'selected files discover sibling and nested textures without other presets',
      () async {
    final file = await preset(
        'One.milk',
        'MILKDROP_PRESET_VERSION=200\nPSVERSION_COMP=3\n'
            'comp_1=`ret=tex2D(sampler_pw_sibling,uv).xyz;\n'
            'comp_2=`ret+=tex2D(sampler_fw_nested,uv).xyz;\n');
    await preset('Unselected.milk');
    await texture('Sibling.PNG');
    await texture('textures/a/Nested.png');
    final result = await library.importFiles([file.path]);
    expect(result.presets.single.title, 'One');
    expect(result.warnings, isEmpty);
    expect(
        await Directory(p.join(
                File(result.presets.single.path).parent.path, 'textures'))
            .list()
            .length,
        2);
  });

  test(
      'valid files recover beside missing textures, invalid headers and binary',
      () async {
    await preset('Good.milk');
    await preset('Missing.milk',
        'MILKDROP_PRESET_VERSION=201\ncomp_1=`ret=tex2D(sampler_fw_unavailable,uv).xyz;\n');
    await File(p.join(source.path, 'Wrong.milk')).writeAsString('[other]\nx=1');
    await File(p.join(source.path, 'Binary.milk'))
        .writeAsBytes([...utf8.encode('[preset00]\n'), 0, 255]);
    final result = await library.importFolder(source.path);
    expect(result.presets.single.title, 'Good');
    expect(result.warnings, hasLength(3));
    expect(result.warnings.join('\n'), contains('Missing external texture'));
    expect(result.warnings.join('\n'), contains('[preset00]'));
    expect(result.warnings.join('\n'), contains('Binary or NUL'));
  });

  test('built-in samplers need no external images; shader metadata is warned',
      () async {
    await preset(
        'Legacy.milk',
        'comp_1=`ret=tex2D(sampler_fw_main,uv).xyz;\n'
            'comp_2=`ret+=tex2D(sampler_pc_blur3,uv).xyz;\n'
            'comp_3=`ret+=tex2D(sampler_fc_noise_lq,uv).xyz;\n'
            'comp_4=`ret+=tex2D(sampler_rand04,uv).xyz;\n'
            'comp_5=`// tex2D(sampler_missing_example,uv)\n');
    final result = await library.importFolder(source.path);
    expect(result.presets.single.warning, contains('PSVERSION'));
    expect(result.warnings.single, contains('preset may look different'));
  });

  test(
      'active random samplers warn about an empty pool without altering source',
      () async {
    final file = await preset(
        'Random.milk',
        'MILKDROP_PRESET_VERSION=201\nPSVERSION_WARP=4\n'
            'warp_1=`ret=tex2D(sampler_fw_rand00,uv).rgb;\n');
    final bytes = await file.readAsBytes();
    final result = await library.importFiles([file.path]);
    expect(result.presets, hasLength(1));
    expect(result.warnings.single, contains('random texture pool'));
    expect(result.warnings.single, contains('textures subfolder'));
    expect(await File(result.presets.single.path).readAsBytes(), bytes);
    await texture('textures/pool.png');
    final complete = await library.importFiles([file.path]);
    expect(complete.warnings, isEmpty);
  });

  test('random texsize references also require a texture pool', () async {
    final file = await preset(
        'SizeOnly.milk',
        'MILKDROP_PRESET_VERSION=201\n'
            'warp_1=`ret=texsize_rand01.xyz;\n');
    final empty = await library.importFiles([file.path]);
    expect(empty.presets, hasLength(1));
    expect(empty.warnings.single, contains('rand01'));
    await texture('textures/pool.png');
    final complete = await library.importFiles([file.path]);
    expect(complete.warnings, isEmpty);
  });

  test('random texture prefixes require a matching pool image', () async {
    final file = await preset(
        'Prefix.milk',
        'MILKDROP_PRESET_VERSION=201\n'
            'comp_1=`ret=tex2D(sampler_fc_rand03_leaves,uv).rgb;\n');
    await texture('textures/other.png');
    final incomplete = await library.importFiles([file.path]);
    expect(incomplete.presets, hasLength(1));
    expect(incomplete.warnings.single, contains('rand03_leaves'));
    await texture('textures/leaves_green.png');
    final complete = await library.importFiles([file.path]);
    expect(complete.warnings, isEmpty);
  });

  test('disabled random sampler does not require an image pool', () async {
    final file = await preset(
        'DisabledRandom.milk',
        'MILKDROP_PRESET_VERSION=201\nPSVERSION_WARP=0\n'
            'warp_1=`ret=tex2D(sampler_rand00,uv).rgb;\n');
    final result = await library.importFiles([file.path]);
    expect(result.warnings, isEmpty);
  });

  test('invalid stage shader versions are warned even with modern version',
      () async {
    await preset(
        'WrongPS.milk',
        'MILKDROP_PRESET_VERSION=201\nPSVERSION_WARP=5\n'
            'PSVERSION_COMP=3\nwarp_1=`shader_body\ncomp_1=`shader_body\n');
    final result = await library.importFolder(source.path);
    expect(result.presets.single.warning, isNotNull);
  });

  for (final metadata in [
    'MILKDROP_PRESET_VERSION=201\nPSVERSION_WARP=4\nPSVERSION_COMP=4\n',
    'MILKDROP_PRESET_VERSION=200\nPSVERSION=4\n',
    'MILKDROP_PRESET_VERSION=201\nPSVERSION=99\n',
    'MILKDROP_PRESET_VERSION=201\nPSVERSION_WARP=0\nPSVERSION_COMP=0\n',
  ]) {
    test('MilkDrop shader defaults and encoded models: $metadata', () async {
      final file = await preset('Modern.milk',
          '${metadata}warp_1=`shader_body\ncomp_1=`shader_body\n');
      final bytes = await file.readAsBytes();
      final result = await library.importFiles([file.path]);
      expect(result.warnings, isEmpty);
      expect(result.presets.single.warning, isNull);
      expect(await File(result.presets.single.path).readAsBytes(), bytes);
    });
  }

  test('disabled warp ignores its missing texture while active comp is checked',
      () async {
    await preset(
        'Disabled.milk',
        'MILKDROP_PRESET_VERSION=201\nPSVERSION_WARP=0\nPSVERSION_COMP=4\n'
            'warp_1=`ret=tex2D(sampler_missing_disabled,uv).xyz;\n'
            'comp_1=`ret=tex2D(sampler_main,uv).xyz;\n');
    final result = await library.importFolder(source.path);
    expect(result.presets.single.warning, isNull);
    expect(result.warnings, isEmpty);
    final file = await preset(
        'Active.milk',
        'MILKDROP_PRESET_VERSION=201\nPSVERSION_WARP=4\n'
            'warp_1=`ret=tex2D(sampler_missing_active,uv).xyz;\n');
    final active = await library.importFiles([file.path]);
    expect(active.presets, isEmpty);
    expect(active.warnings.single, contains('missing_active'));
  });

  test('cancel while copying rolls back the package and preserves sources',
      () async {
    final first = await preset('First.milk');
    await preset('Second.milk');
    final before = await first.readAsBytes();
    var cancelled = false;
    final stages = <String>[];
    final result = await library.importFolder(source.path,
        onProgress: (text) {
          stages.add(text);
          if (text.startsWith('Copying presets:')) cancelled = true;
        },
        isCancelled: () => cancelled);
    expect(result.presets, isEmpty);
    expect(result.warnings.first, contains('canceled'));
    expect(stages.any((text) => text.startsWith('Checking files…')), isTrue);
    await expectNoPackage();
    expect(await first.readAsBytes(), before);
    expect(await source.list().length, 2);
  });

  test('depth-five structure aborts the complete import before copying',
      () async {
    await preset('Good.milk');
    await preset('a/b/c/d/e/Deep.milk');
    final result = await library.importFolder(source.path);
    expect(result.presets, isEmpty);
    expect(result.warnings.join('\n'), contains('depth'));
    await expectNoPackage();
  });

  test('more than 512 presets abort before creating a package', () async {
    for (var i = 0; i < 513; i++) {
      await preset('$i.milk');
    }
    final result = await library.importFolder(source.path);
    expect(result.presets, isEmpty);
    expect(result.warnings.join('\n'), contains('512'));
    await expectNoPackage();
  });

  test('4097 visited entries abort scanning, including irrelevant files',
      () async {
    await preset('Good.milk');
    for (var i = 0; i < 4096; i++) {
      await File(p.join(source.path, '$i.txt')).create();
    }
    final result = await library.importFolder(source.path);
    expect(result.presets, isEmpty);
    expect(result.warnings.join('\n'), contains('4096'));
    await expectNoPackage();
    final image = await texture('Leaf.png');
    final selected = File(p.join(source.path, 'Good.milk'));
    final single = await library.importFiles([selected.path]);
    expect(single.presets.single.title, 'Good');
    expect(single.warnings, isEmpty);
    expect(
        await File(p.join(
                p.dirname(single.presets.single.path), 'textures', 'Leaf.png'))
            .readAsBytes(),
        await image.readAsBytes());
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('overlarge single preset is skipped while the valid preset is imported',
      () async {
    await preset('Good.milk');
    final large = File(p.join(source.path, 'Large.milk'));
    final handle = await large.open(mode: FileMode.write);
    await handle.truncate(VisualizationLibrary.maxPresetBytes + 1);
    await handle.close();
    final result = await library.importFolder(source.path);
    expect(result.presets.single.title, 'Good');
    expect(result.warnings.single, contains('exceeds'));
  });

  test('aggregate preset limit is checked before reading or copying', () async {
    for (var i = 0; i < 17; i++) {
      final handle =
          await File(p.join(source.path, '$i.milk')).open(mode: FileMode.write);
      await handle.truncate(VisualizationLibrary.maxPresetBytes);
      await handle.close();
    }
    final result = await library.importFolder(source.path);
    expect(result.presets, isEmpty);
    expect(result.warnings.join('\n'), contains('16777216 byte limit'));
    await expectNoPackage();
  });

  test('flattened texture collisions abort instead of choosing an image',
      () async {
    await preset('Good.milk');
    await texture('textures/a/Leaf.png');
    await texture('textures/b/leaf.PNG');
    final result = await library.importFolder(source.path);
    expect(result.presets, isEmpty);
    expect(result.warnings.join('\n'), contains('Conflicting flattened'));
    await expectNoPackage();
  });

  test('texture stems collide across JPEG and PNG extensions', () async {
    await preset('Good.milk');
    await texture('Leaf.png');
    await File(p.join(source.path, 'leaf.jpg'))
        .writeAsBytes([255, 216, 255, 217]);
    final result = await library.importFolder(source.path);
    expect(result.presets, isEmpty);
    expect(result.warnings.join('\n'), contains('Conflicting flattened'));
    await expectNoPackage();
  });

  test('malformed and huge PNGs are rejected from headers without decoding',
      () async {
    await preset('Good.milk');
    await preset('UsesHuge.milk',
        'MILKDROP_PRESET_VERSION=201\ncomp_1=`ret=tex2D(sampler_fw_huge,uv).xyz;\n');
    await texture('Huge.png', 4097, 1);
    await File(p.join(source.path, 'Broken.png'))
        .writeAsBytes(_png(1, 1).sublist(0, 30));
    final corrupted = _png(1, 1)..[30] ^= 1;
    await File(p.join(source.path, 'CRC.png')).writeAsBytes(corrupted);
    await File(p.join(source.path, 'Wrong.jpg')).writeAsBytes([1, 2, 3]);
    final result = await library.importFolder(source.path);
    expect(result.presets.single.title, 'Good');
    expect(result.warnings.join('\n'), contains('4096 pixels'));
    expect(result.warnings.join('\n'), contains('Malformed PNG'));
    expect(result.warnings.join('\n'), contains('Malformed JPEG'));
    expect(result.warnings.join('\n'), contains('Missing external texture'));
    expect(
        await Directory(p.join(
                File(result.presets.single.path).parent.path, 'textures'))
            .exists(),
        isFalse);
  });

  test('zero-size image and JPEG dimension bombs are rejected', () async {
    await preset('Good.milk');
    await texture('Zero.png', 0, 1);
    await File(p.join(source.path, 'Huge.jpg'))
        .writeAsBytes(_jpegHeader(5000, 1));
    final result = await library.importFolder(source.path);
    expect(result.presets.single.title, 'Good');
    expect(result.warnings, hasLength(2));
    expect(
        result.warnings.every((warning) => warning.contains('4096')), isTrue);
  });

  test(
      'aggregate pixel limit aborts even when every image dimension is allowed',
      () async {
    await preset('Good.milk');
    await texture('Big.png', 4000, 4000);
    await texture('Small.png');
    final result = await library.importFolder(source.path);
    expect(result.presets, isEmpty);
    expect(result.warnings.join('\n'), contains('aggregate 16M'));
    await expectNoPackage();
  });

  test('texture count and aggregate byte limits abort before a package exists',
      () async {
    await preset('Good.milk');
    for (var i = 0; i < 65; i++) {
      await texture('$i.png');
    }
    final countResult = await library.importFolder(source.path);
    expect(countResult.presets, isEmpty);
    expect(countResult.warnings.join('\n'), contains('64 texture'));
    await expectNoPackage();
    for (var i = 0; i < 65; i++) {
      await File(p.join(source.path, '$i.png')).delete();
    }
    for (var i = 0; i < 9; i++) {
      final handle =
          await File(p.join(source.path, '$i.png')).open(mode: FileMode.write);
      await handle.truncate(VisualizationLibrary.maxTextureBytes);
      await handle.close();
    }
    final bytesResult = await library.importFolder(source.path);
    expect(bytesResult.presets, isEmpty);
    expect(bytesResult.warnings.join('\n'), contains('33554432 byte limit'));
    await expectNoPackage();
  });

  test('oversized individual texture is omitted while a valid preset imports',
      () async {
    await preset('Good.milk');
    final handle = await File(p.join(source.path, 'Oversized.png'))
        .open(mode: FileMode.write);
    await handle.truncate(VisualizationLibrary.maxTextureBytes + 1);
    await handle.close();
    final result = await library.importFolder(source.path);
    expect(result.presets.single.title, 'Good');
    expect(result.warnings.single, contains('Texture exceeds'));
  });

  test('same preset names from different folders keep distinct managed paths',
      () async {
    final first = await preset('a/Same.milk', 'fDecay=0.1\n');
    final second = await preset('b/Same.MILK', 'fDecay=0.2\n');
    final result = await library.importFiles([first.path, second.path]);
    expect(result.warnings, isEmpty);
    expect(result.presets.map((item) => item.path).toSet(), hasLength(2));
    expect(result.presets.map((item) => item.title), ['Same', 'Same']);
    expect(await File(result.presets.first.path).readAsBytes(),
        await first.readAsBytes());
    expect(await File(result.presets.last.path).readAsBytes(),
        await second.readAsBytes());
  });

  test('folder and file symlinks are not traversed; managed links are rejected',
      () async {
    await preset('Good.milk');
    final outside = await Directory(p.join(workspace.path, 'outside')).create();
    final external = await File(p.join(outside.path, 'External.milk'))
        .writeAsString('[preset00]\nfDecay=0.2\n');
    final folderLink = Link(p.join(source.path, 'linked'));
    final fileLink = Link(p.join(source.path, 'linked.milk'));
    try {
      await folderLink.create(outside.path);
      await fileLink.create(external.path);
    } on FileSystemException catch (error) {
      markTestSkipped(
          'Creating symlinks is unavailable on this host: ${error.osError?.errorCode}');
      return;
    }
    final result = await library.importFolder(source.path);
    expect(result.presets.single.title, 'Good');
    expect(result.warnings.where((warning) => warning.contains('Links')),
        hasLength(2));
    final direct = await library.importFiles([fileLink.path]);
    expect(direct.presets, isEmpty);
    final directFolder = await library.importFolder(folderLink.path);
    expect(directFolder.presets, isEmpty);
    final managedLink = Link(p.join(managed.path, 'outside'));
    await managedLink.create(outside.path);
    expect(
        VisualizationLibrary.ownsPath(
            managed, p.join(managedLink.path, 'External.milk')),
        isFalse);
    final unsafeDestination = VisualizationLibrary(
      root: Directory(managedLink.path),
      bundledDirectory: library.bundledDirectory,
    );
    final rejected =
        await unsafeDestination.importFiles([p.join(source.path, 'Good.milk')]);
    expect(rejected.presets, isEmpty);
    expect(rejected.warnings.join('\n'), contains('must not be a link'));
    expect(await outside.list().length, 1);
  });

  test('Windows junctions are rejected before any target traversal', () async {
    if (!Platform.isWindows) {
      markTestSkipped('Windows junction regression.');
      return;
    }
    await preset('Good.milk');
    final outside =
        await Directory(p.join(workspace.path, 'junction-target')).create();
    await File(p.join(outside.path, 'External.milk'))
        .writeAsString('[preset00]\nfDecay=0.2\n');
    final junctionPath = p.join(source.path, 'junction');
    final created = await Process.run(
        'cmd.exe', ['/c', 'mklink', '/J', junctionPath, outside.path]);
    expect(created.exitCode, 0,
        reason: 'Test-owned junction creation failed: ${created.stderr}');
    final result = await library.importFolder(source.path);
    expect(result.presets.single.title, 'Good');
    expect(result.warnings.join('\n'), contains('Links'));
    final direct = await library.importFolder(junctionPath);
    expect(direct.presets, isEmpty);
    expect(await outside.list().length, 1);
  });

  test(
      'bundled presets retain bundled identity and never create import packages',
      () async {
    await library.bundledDirectory.create();
    final bundled =
        await File(p.join(library.bundledDirectory.path, 'Calm.milk'))
            .writeAsString('[preset00]\nfDecay=0.9\n');
    final list = await library.bundledPresets();
    expect(list.single.bundled, isTrue);
    expect(list.single.path, bundled.absolute.path);
    expect(list.single.id, 'bundled:Calm.milk');
    await expectNoPackage();
  });

  test('managed removal refuses bundled and foreign paths', () async {
    final file = await preset('Source.milk');
    for (final bundled in [false, true]) {
      await expectLater(
          library.removeManaged(
              VisualizationPreset(
                  id: 'foreign',
                  title: 'Source',
                  path: file.path,
                  bundled: bundled),
              lastInPackage: true),
          throwsA(isA<FormatException>()));
    }
    expect(await file.exists(), isTrue);
  });

  test('last-preset cleanup refuses a replaced texture link', () async {
    final file = await preset('Source.milk');
    final imported = (await library.importFiles([file.path])).presets.single;
    final outside = await Directory(p.join(workspace.path, 'outside')).create();
    final marker =
        await File(p.join(outside.path, 'marker')).writeAsString('keep');
    await Link(p.join(p.dirname(imported.path), 'textures'))
        .create(outside.path);
    await expectLater(library.removeManaged(imported, lastInPackage: true),
        throwsA(isA<FormatException>()));
    expect(await marker.readAsString(), 'keep');
    expect(await File(imported.path).exists(), isTrue);
  });

  test('managed integrity detects corrupt copied preset and missing texture',
      () async {
    final file = await preset('Source.milk');
    final imported = (await library.importFiles([file.path])).presets.single;
    expect(await library.managedWarning(imported), isNull);
    await File(imported.path).writeAsString('broken');
    expect(
        await library.managedWarning(imported), contains('Missing [preset00]'));
    await File(imported.path).writeAsString(
        '[preset00]\nMILKDROP_PRESET_VERSION=201\ncomp_1=tex2D(sampler_missing, uv);\n');
    expect(await library.managedWarning(imported),
        contains('Missing external texture'));
  });
}

Uint8List _png(int width, int height) {
  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  final output = BytesBuilder()
    ..add([137, 80, 78, 71, 13, 10, 26, 10])
    ..add(_chunk('IHDR', header.buffer.asUint8List()))
    ..add(_chunk('IDAT', ZLibEncoder().convert([0, 0, 0, 0, 255])))
    ..add(_chunk('IEND', []));
  return output.takeBytes();
}

Uint8List _chunk(String type, List<int> payload) {
  final body = [...ascii.encode(type), ...payload];
  var crc = 0xffffffff;
  for (final byte in body) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? 0xedb88320 ^ (crc >> 1) : crc >> 1;
    }
  }
  final prefix = ByteData(4)..setUint32(0, payload.length);
  final suffix = ByteData(4)..setUint32(0, crc ^ 0xffffffff);
  return Uint8List.fromList([
    ...prefix.buffer.asUint8List(),
    ...body,
    ...suffix.buffer.asUint8List(),
  ]);
}

List<int> _jpegHeader(int width, int height) => [
      0xff,
      0xd8,
      0xff,
      0xc0,
      0,
      11,
      8,
      height >> 8,
      height & 255,
      width >> 8,
      width & 255,
      1,
      1,
      0x11,
      0,
      0xff,
      0xda,
      0,
      8,
      1,
      1,
      0,
      0,
      63,
      0,
      0xff,
      0xd9,
    ];
