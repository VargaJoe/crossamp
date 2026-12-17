// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// A local preset. Imported paths always point at a private copied package.
class VisualizationPreset {
  const VisualizationPreset({
    required this.id,
    required this.title,
    required this.path,
    required this.bundled,
    this.warning,
    this.packageName,
    this.importedAt,
  });

  final String id;
  final String title;
  final String path;
  final bool bundled;
  final String? warning;
  final String? packageName;
  final DateTime? importedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'path': path,
        'bundled': bundled,
        if (warning != null) 'warning': warning,
        if (packageName != null) 'packageName': packageName,
        if (importedAt != null)
          'importedAt': importedAt!.toUtc().toIso8601String(),
      };

  factory VisualizationPreset.fromJson(Map<String, dynamic> json) {
    for (final field in ['id', 'title', 'path']) {
      if (json[field] is! String || (json[field] as String).isEmpty) {
        throw FormatException('Invalid visualization $field.');
      }
    }
    if (json['bundled'] is! bool ||
        (json['warning'] != null && json['warning'] is! String)) {
      throw const FormatException('Invalid visualization metadata.');
    }
    final packageName = json['packageName'];
    final importedAt = json['importedAt'];
    if ((packageName != null &&
            (packageName is! String ||
                packageName.isEmpty ||
                packageName.length > 256 ||
                RegExp(r'[\/\\\x00-\x1f\x7f]').hasMatch(packageName))) ||
        (importedAt != null &&
            (importedAt is! String || DateTime.tryParse(importedAt) == null))) {
      throw const FormatException('Invalid import package metadata.');
    }
    return VisualizationPreset(
      id: json['id'] as String,
      title: json['title'] as String,
      path: json['path'] as String,
      bundled: json['bundled'] as bool,
      warning: json['warning'] as String?,
      packageName: packageName as String?,
      importedAt:
          importedAt == null ? null : DateTime.parse(importedAt as String),
    );
  }
}

class VisualizationImport {
  VisualizationImport({
    required List<VisualizationPreset> presets,
    required List<String> warnings,
  })  : presets = List.unmodifiable(presets),
        warnings = List.unmodifiable(warnings);

  final List<VisualizationPreset> presets;
  final List<String> warnings;
}

/// Bounded local MilkDrop imports. This class never decodes an image or runs
/// preset code. Every candidate is inspected before a package is created.
class VisualizationLibrary {
  VisualizationLibrary({required this.root, required this.bundledDirectory});

  final Directory root;
  final Directory bundledDirectory;

  static const maxPresets = 512;
  static const maxPresetBytes = 1024 * 1024;
  static const maxTotalPresetBytes = 16 * 1024 * 1024;
  static const maxVisitedEntries = 4096;
  static const maxDepth = 4;
  static const maxTextures = 64;
  static const maxTextureBytes = 4 * 1024 * 1024;
  static const maxTotalTextureBytes = 32 * 1024 * 1024;
  static const maxTextureDimension = 4096;
  static const maxTotalTexturePixels = 16000000;

  static const _textureExtensions = {'.png', '.jpg', '.jpeg'};
  static final _binaryControls =
      RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]');
  static final _textureReferences = RegExp(
      r'\b(?:sampler|texsize)_([a-z_][a-z0-9_]*)\b',
      caseSensitive: false);

  static bool isManagedPreset(Directory root, String path) {
    final target = p.normalize(path);
    final package = p.dirname(target);
    return ownsPath(root, target) &&
        p.equals(p.dirname(package), p.normalize(root.absolute.path)) &&
        p.basename(package).startsWith('package-') &&
        p.extension(target).toLowerCase() == '.milk';
  }

  /// Checks an existing managed copy again, including its shared textures.
  /// A damaged import remains listed so users can remove or reimport it.
  Future<String?> managedWarning(VisualizationPreset preset,
      {Map<String, Future<(Set<String>, List<String>)>>? textureChecks}) async {
    try {
      if (preset.bundled || !isManagedPreset(root, preset.path)) {
        throw const FormatException('Invalid managed preset path.');
      }
      if (!await File(preset.path).exists()) {
        return 'A kezelt preset hiányzik; importáld újra.';
      }
      Future<(Set<String>, List<String>)> textures() async {
        final warnings = <String>[];
        final scan = _Scan(warnings);
        await scan.fileTextures(p.dirname(preset.path));
        final prepared = await _prepare(scan, warnings);
        return (
          prepared.textures
              .map((texture) =>
                  p.basenameWithoutExtension(texture.name).toLowerCase())
              .toSet(),
          warnings
        );
      }

      final key = p.dirname(preset.path);
      final checked = await (textureChecks == null
          ? textures()
          : textureChecks.putIfAbsent(key, textures));
      final warnings = <String>[...checked.$2];
      final bytes = await _readBounded(preset.path, maxPresetBytes);
      final warning = _validatePreset(bytes, checked.$1);
      if (warning != null) warnings.add(warning);
      return warnings.isEmpty ? null : warnings.join('\n');
    } on FormatException catch (error) {
      return '${error.message} Importáld újra a csomagot.';
    } on FileSystemException catch (error) {
      return 'A kezelt import nem olvasható: ${error.message}. Importáld újra.';
    }
  }

  /// Remove only a direct preset file in a private package. Shared textures
  /// survive until the final preset is removed. Never follows links.
  Future<void> removeManaged(VisualizationPreset preset,
      {required bool lastInPackage}) async {
    final package = p.dirname(p.normalize(preset.path));
    if (preset.bundled || !isManagedPreset(root, preset.path)) {
      throw const FormatException('Csak saját importmásolat távolítható el.');
    }
    if (lastInPackage) {
      // Verify each entry first: a replaced texture directory must not be
      // followed by recursive cleanup, even if the preset itself is plain.
      final directory = Directory(package);
      if (!await directory.exists()) return;
      await for (final entry
          in directory.list(recursive: true, followLinks: false)) {
        if (!ownsPath(root, entry.path)) {
          throw const FormatException('Az importcsomag linket tartalmaz; '
              'a fájlok biztonsági okból megmaradtak.');
        }
      }
      if (!ownsPath(root, package)) {
        throw const FormatException('Az importcsomag útvonala megváltozott.');
      }
      await directory.delete(recursive: true);
    } else {
      final file = File(preset.path);
      if (await file.exists()) await file.delete();
    }
  }

  /// Validates persisted paths before passing them back to the engine.
  /// Missing paths may be owned; existing paths must not resolve through links.
  static bool ownsPath(Directory root, String path) {
    try {
      if (!p.isAbsolute(path)) return false;
      final base = p.normalize(root.absolute.path);
      final target = p.normalize(path);
      if (!p.isWithin(base, target)) return false;
      var current = target;
      while (true) {
        final type = FileSystemEntity.typeSync(current, followLinks: false);
        if (type == FileSystemEntityType.link) return false;
        if (type != FileSystemEntityType.notFound) {
          final resolved = type == FileSystemEntityType.directory
              ? Directory(current).resolveSymbolicLinksSync()
              : File(current).resolveSymbolicLinksSync();
          if (!p.equals(p.normalize(resolved), current)) return false;
        }
        if (p.equals(current, base)) return true;
        current = p.dirname(current);
      }
    } on FileSystemException {
      return false;
    }
  }

  Future<List<VisualizationPreset>> bundledPresets() async {
    if (!await bundledDirectory.exists()) return [];
    final warnings = <String>[];
    final scan = _Scan(warnings);
    await scan.folder(bundledDirectory.path);
    final prepared = await _prepare(scan, warnings);
    return [
      for (final preset in prepared.presets)
        VisualizationPreset(
          id: 'bundled:${p.relative(preset.path, from: bundledDirectory.path)}',
          title: p.basenameWithoutExtension(preset.path),
          path: p.normalize(p.absolute(preset.path)),
          bundled: true,
          warning: preset.warning,
        ),
    ];
  }

  Future<VisualizationImport> importFiles(List<String> paths,
          {int capacity = maxPresets,
          void Function(String)? onProgress,
          bool Function()? isCancelled}) =>
      _import((scan) async {
        final parents = <String>{};
        for (final path in paths) {
          if (paths.length > maxPresets) {
            throw const FormatException('At most 512 presets can be imported.');
          }
          if (await scan.selectedPreset(path)) {
            parents.add(p.dirname(p.absolute(path)));
          }
        }
        for (final parent in parents) {
          await scan.fileTextures(parent);
        }
      }, capacity,
          packageName: paths.isEmpty
              ? 'Kijelölt fájlok'
              : paths
                          .map((path) => p.dirname(p.absolute(path)))
                          .toSet()
                          .length ==
                      1
                  ? p.basename(p.dirname(p.absolute(paths.first)))
                  : 'Kijelölt fájlok',
          onProgress: onProgress,
          isCancelled: isCancelled);

  Future<VisualizationImport> importFolder(String path,
          {int capacity = maxPresets,
          void Function(String)? onProgress,
          bool Function()? isCancelled}) =>
      _import((scan) => scan.folder(path), capacity,
          packageName: p.basename(p.normalize(p.absolute(path))),
          onProgress: onProgress,
          isCancelled: isCancelled);

  Future<VisualizationImport> _import(
      Future<void> Function(_Scan scan) collect, int capacity,
      {required String packageName,
      void Function(String)? onProgress,
      bool Function()? isCancelled}) async {
    final warnings = <String>[];
    Directory? package;
    try {
      final scan =
          _Scan(warnings, onProgress: onProgress, isCancelled: isCancelled);
      scan.report('Mappa átvizsgálása…');
      scan.checkCancelled();
      await collect(scan);
      scan.checkCancelled();
      final prepared = await _prepare(scan, warnings);
      if (prepared.presets.length > capacity) {
        throw FormatException('A presetkönyvtárban még $capacity hely van '
            '(összesen legfeljebb 512 preset). A csomag nem lett importálva.');
      }
      if (prepared.presets.isEmpty) {
        if (warnings.isEmpty) {
          warnings.add('No valid .milk presets were found.');
        }
        return VisualizationImport(presets: [], warnings: warnings);
      }
      scan.checkCancelled();
      scan.report('Ellenőrzött presetek másolása…');
      var existingParent = root.absolute.path;
      while (await FileSystemEntity.type(existingParent, followLinks: false) ==
          FileSystemEntityType.notFound) {
        existingParent = p.dirname(existingParent);
      }
      if (!await _plainPath(existingParent) ||
          await FileSystemEntity.type(existingParent, followLinks: false) !=
              FileSystemEntityType.directory) {
        throw const FormatException('The import directory must not be a link.');
      }
      await root.create(recursive: true);
      if (!await _plainPath(root.path)) {
        throw const FormatException('The import directory must not be a link.');
      }
      package = await root.createTemp('package-');
      final textures = Directory(p.join(package.path, 'textures'));
      if (prepared.textures.isNotEmpty) await textures.create();
      for (final texture in prepared.textures) {
        scan.checkCancelled();
        await File(p.join(textures.path, texture.name))
            .writeAsBytes(texture.bytes, flush: true);
      }
      final presets = <VisualizationPreset>[];
      final importedAt = DateTime.now().toUtc();
      // Persist only a display name, never the original source directory.
      final safeName =
          packageName.replaceAll(RegExp(r'[\/\\\x00-\x1f\x7f]'), '').trim();
      for (var i = 0; i < prepared.presets.length; i++) {
        scan.checkCancelled();
        if (i % 16 == 0) {
          scan.report('Másolás: $i / ${prepared.presets.length} preset.');
        }
        final preset = prepared.presets[i];
        final title = p.basenameWithoutExtension(preset.path);
        final path = p.normalize(p.absolute(p.join(
            package.path, '${i.toString().padLeft(3, '0')}-$title.milk')));
        if (!ownsPath(root, path)) {
          throw const FormatException('Invalid managed preset path.');
        }
        await File(path).writeAsBytes(preset.bytes, flush: true);
        presets.add(VisualizationPreset(
          id: '${p.basename(package.path)}:$i',
          title: title,
          path: path,
          bundled: false,
          warning: preset.warning,
          packageName: safeName.isEmpty
              ? 'Import'
              : safeName.substring(0, safeName.length.clamp(0, 256)),
          importedAt: importedAt,
        ));
      }
      scan.checkCancelled();
      return VisualizationImport(presets: presets, warnings: warnings);
    } on FormatException catch (error) {
      warnings.insert(0, error.message);
    } on FileSystemException catch (error) {
      warnings.add('Import failed: ${error.message}');
    }
    // A failed write never leaves a partially selectable package. Delete only
    // the exact freshly created directory, after proving it remains owned.
    if (package != null && ownsPath(root, package.path)) {
      try {
        await package.delete(recursive: true);
      } on FileSystemException {
        warnings.add('The incomplete import package could not be removed.');
      }
    }
    return VisualizationImport(presets: [], warnings: warnings);
  }

  Future<_Prepared> _prepare(_Scan scan, List<String> warnings) async {
    scan.checkCancelled();
    scan.report(
        'Ellenőrzés: ${scan.presets.length} preset, ${scan.textures.length} textúra.');
    scan.presets.sort();
    scan.textures.sort();
    if (scan.presets.length > maxPresets) {
      throw const FormatException('At most 512 presets can be imported.');
    }
    if (scan.textures.length > maxTextures) {
      throw const FormatException('At most 64 texture files can be imported.');
    }
    final presetSizes = await _sizes(
        scan.presets, maxPresetBytes, maxTotalPresetBytes, 'Preset', warnings,
        checkCancelled: scan.checkCancelled);
    final textureSizes = await _sizes(scan.textures, maxTextureBytes,
        maxTotalTextureBytes, 'Texture', warnings,
        checkCancelled: scan.checkCancelled);
    final names = <String>{};
    for (final path in textureSizes.keys) {
      // projectM looks textures up by stem; foo.jpg and foo.png also collide.
      if (!names.add(p.basenameWithoutExtension(path).toLowerCase())) {
        throw FormatException(
            'Conflicting flattened texture name: ${p.basename(path)}.');
      }
    }
    final textures = <_Texture>[];
    var pixels = 0;
    var textureBytes = 0;
    for (final path in textureSizes.keys) {
      scan.checkCancelled();
      try {
        final bytes = await _readBounded(path, maxTextureBytes);
        textureBytes += bytes.length;
        if (textureBytes > maxTotalTextureBytes) {
          throw const _LimitException(
              'Texture files exceed the 32MiB byte limit.');
        }
        final dimensions = _dimensions(bytes, p.extension(path).toLowerCase());
        if (dimensions.$1 < 1 ||
            dimensions.$2 < 1 ||
            dimensions.$1 > maxTextureDimension ||
            dimensions.$2 > maxTextureDimension) {
          throw const FormatException('Texture dimensions exceed 4096 pixels.');
        }
        pixels += dimensions.$1 * dimensions.$2;
        if (pixels > maxTotalTexturePixels) {
          throw const _LimitException(
              'Texture pixels exceed the aggregate 16M pixel limit.');
        }
        textures.add(_Texture(
            '${p.basenameWithoutExtension(path)}${p.extension(path).toLowerCase()}',
            bytes));
      } on _LimitException {
        rethrow;
      } on FormatException catch (error) {
        warnings.add('${p.basename(path)}: ${error.message}');
      } on FileSystemException catch (error) {
        warnings.add('${p.basename(path)}: ${error.message}');
      }
    }
    final availableTextures = textures
        .map(
            (texture) => p.basenameWithoutExtension(texture.name).toLowerCase())
        .toSet();
    final presets = <_Preset>[];
    var presetBytes = 0;
    for (final path in presetSizes.keys) {
      scan.checkCancelled();
      if (presets.length % 16 == 0) {
        scan.report(
            'Presetek ellenőrzése: ${presets.length} / ${presetSizes.length}.');
      }
      try {
        final bytes = await _readBounded(path, maxPresetBytes);
        presetBytes += bytes.length;
        if (presetBytes > maxTotalPresetBytes) {
          throw const _LimitException(
              'Preset files exceed the 16MiB byte limit.');
        }
        final warning = _validatePreset(bytes, availableTextures);
        if (warning != null) warnings.add('${p.basename(path)}: $warning');
        presets.add(_Preset(path, bytes, warning));
      } on _LimitException {
        rethrow;
      } on FormatException catch (error) {
        warnings.add('${p.basename(path)}: ${error.message}');
      } on FileSystemException catch (error) {
        warnings.add('${p.basename(path)}: ${error.message}');
      }
    }
    return _Prepared(presets, textures);
  }

  static Future<Map<String, int>> _sizes(List<String> paths, int perFile,
      int aggregate, String kind, List<String> warnings,
      {void Function()? checkCancelled}) async {
    final sizes = <String, int>{};
    var total = 0;
    for (final path in paths) {
      checkCancelled?.call();
      try {
        if (!await _plainPath(path)) {
          warnings.add('${p.basename(path)}: Links are not imported.');
          continue;
        }
        final size = await File(path).length();
        if (size > perFile) {
          warnings.add('${p.basename(path)}: $kind exceeds $perFile bytes.');
          continue;
        }
        total += size;
        if (total > aggregate) {
          throw _LimitException(
              '$kind files exceed the $aggregate byte limit.');
        }
        sizes[path] = size;
      } on FileSystemException catch (error) {
        warnings.add('${p.basename(path)}: ${error.message}');
      }
    }
    return sizes;
  }

  static Future<Uint8List> _readBounded(String path, int limit) async {
    if (!await _plainPath(path)) {
      throw const FormatException('Links are not imported.');
    }
    final handle = await File(path).open();
    try {
      if (await handle.length() > limit) {
        throw FormatException('File exceeds $limit bytes.');
      }
      final builder = BytesBuilder(copy: false);
      while (true) {
        final remaining = limit - builder.length + 1;
        final chunk = await handle.read(remaining < 65536 ? remaining : 65536);
        if (chunk.isEmpty) break;
        builder.add(chunk);
        if (builder.length > limit) {
          throw FormatException('File exceeds $limit bytes.');
        }
      }
      return builder.takeBytes();
    } finally {
      await handle.close();
    }
  }

  static String? _validatePreset(Uint8List bytes, Set<String> textures) {
    String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      // Original MilkDrop presets can contain Windows ANSI comments.
      text = latin1.decode(bytes);
    }
    if (_binaryControls.hasMatch(text)) {
      throw const FormatException('Binary or NUL bytes are not valid presets.');
    }
    if (!RegExp(r'^\s*\[preset00\]\s*$', multiLine: true, caseSensitive: false)
        .hasMatch(text.replaceFirst('\ufeff', ''))) {
      throw const FormatException('Missing [preset00] section.');
    }
    // Commented sampler examples do not require a texture.
    final shaderText = text
        .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
        .replaceAll(RegExp(r'//[^\r\n]*'), '');
    int? field(String name) {
      final match = RegExp('^\\s*$name\\s*=\\s*(-?\\d+)\\s*\$',
              multiLine: true, caseSensitive: false)
          .firstMatch(shaderText);
      return int.tryParse(match?.group(1) ?? '');
    }

    final version = field('MILKDROP_PRESET_VERSION');
    final common = field('PSVERSION');
    int resolveStageVersion(String stage) {
      if (version == null || version < 200) return 0;
      return version == 200
          ? common ?? 2
          : field('PSVERSION_${stage.toUpperCase()}') ?? 2;
    }

    final stageVersions = {
      for (final stage in ['warp', 'comp']) stage: resolveStageVersion(stage),
    };
    int stageVersion(String stage) => stageVersions[stage]!;

    final shaderLines = RegExp(r'^\s*(warp|comp)_\d+\s*=(.*)$',
            multiLine: true, caseSensitive: false)
        .allMatches(shaderText)
        .toList();
    final shaderStages =
        shaderLines.map((line) => line.group(1)!.toLowerCase()).toSet();
    // Only stages projectM actually enables need external samplers. Disabled
    // or legacy shader text remains unchanged in the imported source bytes.
    final activeShader = shaderLines
        .where((line) => stageVersion(line.group(1)!.toLowerCase()) > 0)
        .map((line) => line.group(2)!)
        .join('\n');
    final missing = <String>{};
    final missingRandomPools = <String>{};
    for (final match in _textureReferences.allMatches(activeShader)) {
      var name = match.group(1)!.toLowerCase();
      name = name.replaceFirst(RegExp(r'^(?:fc|fw|pc|pw)_'), '');
      final random =
          RegExp(r'^rand(?:0[0-9]|1[0-5])(?:_([a-z0-9_]+))?$').firstMatch(name);
      if (random != null) {
        final prefix = random.group(1) ?? '';
        if (!textures.any((texture) => texture.startsWith(prefix))) {
          missingRandomPools.add(name);
        }
        continue;
      }
      if (name == 'main' ||
          RegExp(r'^blur[1-3]$').hasMatch(name) ||
          RegExp(r'^noise(?:_[a-z0-9_]+)?$').hasMatch(name) ||
          RegExp(r'^noisevol(?:_[a-z0-9_]+)?$').hasMatch(name)) {
        continue;
      }
      if (!textures.contains(name)) missing.add(name);
    }
    if (missing.isNotEmpty) {
      throw FormatException('Missing external texture: ${missing.join(', ')}.');
    }
    if (shaderStages.isEmpty) return null;
    // MilkDrop encodes Shader Model 2.0/2.x/3.0 as 2/3/4. Version 200
    // uses the common field; 201+ uses per-stage fields defaulting to 2.
    final validPs = shaderStages
        .every((stage) => const {0, 2, 3, 4}.contains(stageVersion(stage)));
    if (version == null || version < 200 || !validPs) {
      return 'A shaderhez MilkDrop 200+ és támogatott PSVERSION (0/2/3/4) '
          'jelölés szükséges. A preset megjelenése eltérhet.';
    }
    if (missingRandomPools.isNotEmpty) {
      return 'Hiányzó véletlen textúrakészlet: '
          '${missingRandomPools.take(8).join(', ')}. '
          'Tegyél PNG/JPEG képeket a kiválasztott presetmappa textures almappájába, '
          'majd importáld újra. A rand00_név samplerekhez név kezdetű kép kell.';
    }
    return null;
  }

  static (int, int) _dimensions(Uint8List bytes, String extension) {
    if (extension == '.png') return _pngDimensions(bytes);
    return _jpegDimensions(bytes);
  }

  static final _crcTable = List<int>.generate(256, (value) {
    var crc = value;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? 0xedb88320 ^ (crc >> 1) : crc >> 1;
    }
    return crc;
  });

  static (int, int) _pngDimensions(Uint8List bytes) {
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length < 45 ||
        List.generate(8, (i) => bytes[i]).join(',') != signature.join(',')) {
      throw const FormatException('Malformed PNG texture.');
    }
    final data = ByteData.sublistView(bytes);
    var offset = 8;
    var width = 0;
    var height = 0;
    var idat = false;
    while (offset + 12 <= bytes.length) {
      final length = data.getUint32(offset);
      if (length > bytes.length - offset - 12) break;
      final type = ascii.decode(bytes.sublist(offset + 4, offset + 8),
          allowInvalid: true);
      var crc = 0xffffffff;
      for (var i = offset + 4; i < offset + 8 + length; i++) {
        crc = _crcTable[(crc ^ bytes[i]) & 255] ^ (crc >> 8);
      }
      if ((crc ^ 0xffffffff) != data.getUint32(offset + 8 + length)) break;
      if (offset == 8) {
        if (type != 'IHDR' || length != 13) break;
        width = data.getUint32(offset + 8);
        height = data.getUint32(offset + 12);
        final depth = bytes[offset + 16];
        final color = bytes[offset + 17];
        final allowedDepths = {
          0: {1, 2, 4, 8, 16},
          2: {8, 16},
          3: {1, 2, 4, 8},
          4: {8, 16},
          6: {8, 16},
        };
        if (!(allowedDepths[color]?.contains(depth) ?? false) ||
            bytes[offset + 18] != 0 ||
            bytes[offset + 19] != 0 ||
            bytes[offset + 20] > 1) {
          break;
        }
        if (width < 1 ||
            height < 1 ||
            width > maxTextureDimension ||
            height > maxTextureDimension) {
          throw const FormatException('Texture dimensions exceed 4096 pixels.');
        }
      } else if (type == 'IHDR') {
        break;
      }
      if (type == 'IDAT') idat = true;
      offset += length + 12;
      if (type == 'IEND') {
        if (length == 0 && offset == bytes.length && idat) {
          return (width, height);
        }
        break;
      }
    }
    throw const FormatException('Malformed PNG texture.');
  }

  static (int, int) _jpegDimensions(Uint8List bytes) {
    if (bytes.length < 4 ||
        bytes[0] != 0xff ||
        bytes[1] != 0xd8 ||
        bytes[bytes.length - 2] != 0xff ||
        bytes.last != 0xd9) {
      throw const FormatException('Malformed JPEG texture.');
    }
    const sof = {
      0xc0,
      0xc1,
      0xc2,
      0xc3,
      0xc5,
      0xc6,
      0xc7,
      0xc9,
      0xca,
      0xcb,
      0xcd,
      0xce,
      0xcf,
    };
    var offset = 2;
    (int, int)? dimensions;
    while (offset + 3 < bytes.length) {
      if (bytes[offset++] != 0xff) break;
      while (offset < bytes.length && bytes[offset] == 0xff) {
        offset++;
      }
      if (offset + 2 >= bytes.length) break;
      final marker = bytes[offset++];
      final length = (bytes[offset] << 8) | bytes[offset + 1];
      if (length < 2 || length > bytes.length - offset) break;
      if (sof.contains(marker)) {
        if (length < 8) break;
        final height = (bytes[offset + 3] << 8) | bytes[offset + 4];
        final width = (bytes[offset + 5] << 8) | bytes[offset + 6];
        final components = bytes[offset + 7];
        if (components < 1 || components > 4 || length != 8 + 3 * components) {
          break;
        }
        dimensions = (width, height);
      }
      if (marker == 0xda) {
        if (dimensions != null) return dimensions;
        break;
      }
      offset += length;
    }
    throw const FormatException('Malformed JPEG texture.');
  }

  static Future<bool> _plainPath(String path) async {
    final absolute = p.normalize(p.absolute(path));
    final type = await FileSystemEntity.type(absolute, followLinks: false);
    if (type == FileSystemEntityType.link ||
        type == FileSystemEntityType.notFound) {
      return false;
    }
    final resolved = type == FileSystemEntityType.directory
        ? await Directory(absolute).resolveSymbolicLinks()
        : await File(absolute).resolveSymbolicLinks();
    return p.equals(p.normalize(resolved), absolute);
  }
}

class _Scan {
  _Scan(this.warnings, {this.onProgress, this.isCancelled});
  final List<String> warnings;
  final void Function(String)? onProgress;
  final bool Function()? isCancelled;

  void checkCancelled() {
    if (isCancelled?.call() == true) {
      throw const _LimitException(
          'Import megszakítva. Nem lett preset hozzáadva.');
    }
  }

  void report(String text) {
    checkCancelled();
    onProgress?.call(text);
  }

  final List<String> presets = [];
  final List<String> textures = [];
  final Set<String> _visited = {};
  final Set<String> _presetPaths = {};
  final Set<String> _texturePaths = {};
  final Set<String> _scannedFolders = {};

  Future<bool> selectedPreset(String path) async {
    checkCancelled();
    final absolute = p.normalize(p.absolute(path));
    try {
      if (p.extension(path).toLowerCase() != '.milk' ||
          await FileSystemEntity.type(absolute, followLinks: false) !=
              FileSystemEntityType.file ||
          !await VisualizationLibrary._plainPath(absolute)) {
        warnings.add(
            '${p.basename(path)}: Select a regular .milk file, not a link.');
        return false;
      }
      _addPreset(absolute);
      return true;
    } on FileSystemException catch (error) {
      warnings.add('${p.basename(path)}: ${error.message}');
      return false;
    }
  }

  void _addPreset(String path) {
    if (_presetPaths.add(path)) presets.add(path);
    if (presets.length > VisualizationLibrary.maxPresets) {
      throw const _LimitException('Legfeljebb 512 preset importálható. '
          'Válassz kisebb almappát vagy néhány .milk fájlt; a csomag nem lett importálva.');
    }
  }

  void _addTexture(String path) {
    if (_texturePaths.add(path)) textures.add(path);
    if (textures.length > VisualizationLibrary.maxTextures) {
      throw const _LimitException('At most 64 texture files can be imported.');
    }
  }

  Future<void> folder(String path) => _folder(path, 0, includePresets: true);

  Future<void> fileTextures(String parent) async {
    await _folder(parent, 0, includePresets: false, siblingsOnly: true);
  }

  Future<void> _folder(String path, int depth,
      {required bool includePresets, bool siblingsOnly = false}) async {
    if (depth > VisualizationLibrary.maxDepth) {
      throw const _LimitException('Folder depth exceeds the limit of 4.');
    }
    if (!await VisualizationLibrary._plainPath(path) ||
        await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.directory) {
      warnings.add(
          '${p.basename(path)}: Links or missing folders are not imported.');
      return;
    }
    if (!_scannedFolders.add(p.normalize(p.absolute(path)))) return;
    var enumerated = 0;
    await for (final entry in Directory(path).list(followLinks: false)) {
      checkCancelled();
      enumerated++;
      if (enumerated % 64 == 0) {
        report(
            'Mappa átvizsgálása: $enumerated bejegyzés, ${presets.length} preset.');
      }
      final extension = p.extension(entry.path).toLowerCase();
      // A selected file needs sibling images and the adjacent textures folder,
      // not path checks for every unrelated preset in a large collection.
      if (siblingsOnly &&
          !VisualizationLibrary._textureExtensions.contains(extension) &&
          p.basename(entry.path).toLowerCase() != 'textures') {
        continue;
      }
      final absolute = p.normalize(entry.absolute.path);
      if (_visited.add(absolute) &&
          _visited.length > VisualizationLibrary.maxVisitedEntries) {
        throw const _LimitException('Folder scan exceeds 4096 entries.');
      }
      final type = entry is Directory
          ? FileSystemEntityType.directory
          : entry is File
              ? FileSystemEntityType.file
              : FileSystemEntityType.link;
      // Irrelevant ordinary files still count towards a folder scan's bound,
      // but do not need expensive canonical-path I/O.
      if (type == FileSystemEntityType.file &&
          !(includePresets && extension == '.milk') &&
          !VisualizationLibrary._textureExtensions.contains(extension)) {
        continue;
      }
      if (type == FileSystemEntityType.link ||
          !await VisualizationLibrary._plainPath(absolute)) {
        warnings.add('${p.basename(absolute)}: Links are not imported.');
        continue;
      }
      if (type == FileSystemEntityType.directory) {
        if (!siblingsOnly || p.basename(absolute).toLowerCase() == 'textures') {
          await _folder(absolute, depth + 1, includePresets: includePresets);
        }
      } else if (type == FileSystemEntityType.file) {
        if (includePresets && extension == '.milk') _addPreset(absolute);
        if (VisualizationLibrary._textureExtensions.contains(extension)) {
          _addTexture(absolute);
        }
      }
    }
  }
}

class _LimitException extends FormatException {
  const _LimitException(super.message);
}

class _Prepared {
  _Prepared(this.presets, this.textures);
  final List<_Preset> presets;
  final List<_Texture> textures;
}

class _Preset {
  _Preset(this.path, this.bytes, this.warning);
  final String path;
  final Uint8List bytes;
  final String? warning;
}

class _Texture {
  _Texture(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}
