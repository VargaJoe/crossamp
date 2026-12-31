// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'player_controller.dart';

/// Used only when a legacy M3U/PLS file is not valid UTF-8.
enum PlaylistLegacyEncoding { windows1250, windows1252 }

/// Local playlist documents. Reading never probes media or follows playlists.
class PlaylistCodec {
  const PlaylistCodec({
    this.maxFileBytes = 8 * 1024 * 1024,
    this.maxEntries = 10000,
  })  : assert(maxFileBytes > 0),
        assert(maxEntries > 0);

  final int maxFileBytes;
  final int maxEntries;
  static const _maxLineLength = 32768;
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  static final _scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');
  static final _drive = RegExp(r'^[a-zA-Z]:');
  static final _windowsAbsolute = RegExp(r'^[a-zA-Z]:[\\/]');
  static const _audioExtensions = {
    '.mp3',
    '.flac',
    '.wav',
    '.ogg',
    '.oga',
    '.opus',
    '.aac',
    '.m4a',
    '.mp4',
    '.wma',
    '.aif',
    '.aiff',
    '.ape',
    '.alac',
    '.webm',
  };

  Future<List<TrackItem>> read(File file,
      {PlaylistLegacyEncoding legacyEncoding =
          PlaylistLegacyEncoding.windows1250}) async {
    _extension(file.path);
    final handle = await file.open();
    try {
      if (await handle.length() > maxFileBytes) _tooLarge();
      final bytes = BytesBuilder(copy: false);
      // Limit each actual read too: a file can grow after the length check.
      while (true) {
        final remaining = maxFileBytes - bytes.length + 1;
        final chunk = await handle.read(remaining < 65536 ? remaining : 65536);
        if (chunk.isEmpty) break;
        bytes.add(chunk);
        if (bytes.length > maxFileBytes) _tooLarge();
      }
      return decode(bytes.takeBytes(),
          sourcePath: file.absolute.path, legacyEncoding: legacyEncoding);
    } finally {
      await handle.close();
    }
  }

  List<TrackItem> decode(List<int> bytes,
      {required String sourcePath,
      PlaylistLegacyEncoding legacyEncoding =
          PlaylistLegacyEncoding.windows1250}) {
    final extension = _extension(sourcePath);
    if (bytes.length > maxFileBytes) _tooLarge();
    if (bytes.any((byte) => byte < 0 || byte > 255)) {
      throw const FormatException('Invalid playlist bytes.');
    }
    final text = _decodeText(bytes, extension, legacyEncoding);
    if (RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]').hasMatch(text)) {
      throw const FormatException('The playlist contains control characters.');
    }
    final lines = const LineSplitter().convert(text);
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].length > _maxLineLength) {
        _badLine(i + 1, 'The playlist line is too long.');
      }
      if (lines[i].trimLeft().toUpperCase().startsWith('#EXT-X-')) {
        throw const FormatException(
            'This is an HLS stream manifest. Use Add stream with its HTTP(S) URL.');
      }
    }
    return List.unmodifiable(extension == '.pls'
        ? _readPls(lines, sourcePath)
        : _readM3u(lines, sourcePath));
  }

  /// M3U8 is UTF-8 with a BOM. M3U/PLS use the selected Winamp ANSI code page.
  /// This returns bytes without writing the file.
  Uint8List encode(List<TrackItem> tracks,
      {required String destinationPath,
      bool relativeLocalPaths = true,
      PlaylistLegacyEncoding legacyEncoding =
          PlaylistLegacyEncoding.windows1250}) {
    if (tracks.any((t) => t.source.isDeviceStream)) {
      throw const FormatException(
          'Remove temporary device streams before exporting this playlist.');
    }
    final extension = _extension(destinationPath);
    if (tracks.length > maxEntries) _tooMany();
    final output =
        StringBuffer(extension == '.pls' ? '[playlist]\r\n' : '#EXTM3U\r\n');
    for (var i = 0; i < tracks.length; i++) {
      final item = tracks[i];
      final source = item.source;
      _singleLine(item.title, 'A playlist title');
      _singleLine(source.locator, 'A media path or URL');
      // Validate even externally constructed local TrackItems before saving.
      final locator = source.isRemote
          ? MediaSource.remote(source.locator, kind: source.kind).locator
          : _exportLocalPath(source.locator, destinationPath,
              relative: relativeLocalPaths);
      _rejectNested(locator, remote: source.isRemote);
      final duration = source.isLive
          ? -1
          : item.durationMs < 0
              ? 0
              : item.durationMs;
      if (duration > 9000000000000) {
        throw const FormatException('The playlist duration is too large.');
      }
      if (extension == '.pls') {
        final index = i + 1;
        output
          ..write('File$index=$locator\r\n')
          ..write('Title$index=${item.title}\r\n')
          ..write(
              'Length$index=${duration < 0 ? -1 : (duration / 1000).round()}\r\n');
      } else {
        output
          ..write(
              '#EXTINF:${duration < 0 ? -1 : (duration / 1000).round()},${item.title}\r\n')
          ..write('$locator\r\n');
      }
      // Prevent excessively large constructed queues from building unbounded text.
      if (output.length > maxFileBytes) _tooLarge();
    }
    if (extension == '.pls') {
      output.write('NumberOfEntries=${tracks.length}\r\nVersion=2\r\n');
    }
    final bytes = extension == '.m3u8'
        ? Uint8List.fromList(
            [0xef, 0xbb, 0xbf, ...utf8.encode(output.toString())])
        : _encodeLegacy(output.toString(), legacyEncoding);
    if (bytes.length > maxFileBytes) _tooLarge();
    return bytes;
  }

  List<TrackItem> _readM3u(List<String> lines, String sourcePath) {
    final result = <TrackItem>[];
    _PlaylistMetadata? pending;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final upper = line.toUpperCase();
      if (upper.startsWith('#EXTINF')) {
        if (pending != null) _badLine(i + 1, 'EXTINF has no media entry.');
        final colon = line.indexOf(':');
        final comma = lines[i].indexOf(',');
        if (!upper.startsWith('#EXTINF:') || colon < 0 || comma < 0) {
          _badLine(i + 1, 'Expected #EXTINF:seconds,title.');
        }
        final raw = lines[i].trimLeft();
        final rawComma = raw.indexOf(',');
        pending = _PlaylistMetadata(
            _duration(raw.substring(8, rawComma).trim(), i + 1),
            raw.substring(rawComma + 1));
        continue;
      }
      if (line.startsWith('#')) continue;
      if (result.length == maxEntries) _tooMany();
      result.add(_item(line, pending, sourcePath, i + 1));
      pending = null;
    }
    if (pending != null) {
      throw const FormatException(
          'The playlist ends with EXTINF but no media entry.');
    }
    return result;
  }

  List<TrackItem> _readPls(List<String> lines, String sourcePath) {
    var headerSeen = false;
    int? declaredCount;
    final entries = <int, Map<String, String>>{};
    final lineNumbers = <int, int>{};
    final seenKeys = <String>{};
    final entryKey = RegExp(r'^(file|title|length)([0-9]+)$');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith(';') || line.startsWith('#')) {
        continue;
      }
      if (!headerSeen) {
        if (line.toLowerCase() != '[playlist]') {
          _badLine(i + 1, 'Expected the [playlist] PLS header.');
        }
        headerSeen = true;
        continue;
      }
      final equals = lines[i].indexOf('=');
      if (equals < 0 || line.startsWith('[')) {
        _badLine(i + 1, 'Expected a PLS key=value entry.');
      }
      final key = lines[i].substring(0, equals).trim().toLowerCase();
      final value = lines[i].substring(equals + 1);
      if (!seenKeys.add(key)) _badLine(i + 1, 'Duplicate PLS key.');
      if (key == 'numberofentries') {
        declaredCount = int.tryParse(value.trim());
        if (declaredCount == null || declaredCount < 0) {
          _badLine(i + 1, 'Invalid NumberOfEntries.');
        }
        if (declaredCount > maxEntries) _tooMany();
        continue;
      }
      if (key == 'version') {
        if (value.trim() != '2') {
          _badLine(i + 1, 'Only PLS version 2 is supported.');
        }
        continue;
      }
      final match = entryKey.firstMatch(key);
      if (match == null) {
        if (key.startsWith('file') ||
            key.startsWith('title') ||
            key.startsWith('length')) {
          _badLine(i + 1, 'Invalid PLS entry number.');
        }
        continue; // Other Winamp/vendor metadata is optional.
      }
      final index = int.tryParse(match.group(2)!);
      if (index == null || index < 1 || index > maxEntries) {
        _badLine(i + 1, 'PLS entry numbers must be between 1 and $maxEntries.');
      }
      final fields = entries.putIfAbsent(index, () => {});
      final field = match.group(1)!;
      if (fields.containsKey(field)) {
        _badLine(i + 1, 'Duplicate PLS entry field.');
      }
      fields[field] = value;
      lineNumbers.putIfAbsent(index, () => i + 1);
    }
    if (!headerSeen) {
      throw const FormatException('Missing [playlist] PLS header.');
    }
    final count = declaredCount ?? entries.length;
    if (entries.length != count) {
      throw const FormatException(
          'PLS NumberOfEntries does not match its entries.');
    }
    final result = <TrackItem>[];
    for (var index = 1; index <= count; index++) {
      final fields = entries[index];
      if (fields == null || !fields.containsKey('file')) {
        throw FormatException('PLS entry $index has no File$index.');
      }
      final number = lineNumbers[index]!;
      final length = fields['length'];
      result.add(_item(
          fields['file']!.trim(),
          _PlaylistMetadata(
              length == null ? null : _duration(length.trim(), number),
              fields['title']),
          sourcePath,
          number));
    }
    return result;
  }

  TrackItem _item(String locator, _PlaylistMetadata? metadata,
      String sourcePath, int line) {
    try {
      _singleLine(locator, 'A media path or URL');
      final title = metadata?.title;
      if (title != null) _singleLine(title, 'A playlist title');
      MediaSource source;
      if (!_drive.hasMatch(locator) && _scheme.hasMatch(locator)) {
        if (locator.toLowerCase().startsWith('file:')) {
          final uri = Uri.parse(locator);
          if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) {
            throw const FormatException(
                'A file URL must contain only a local file path.');
          }
          source = MediaSource.localFile(_resolveLocal(
              uri.toFilePath(
                  windows: _context(sourcePath).style == p.Style.windows),
              sourcePath));
        } else {
          final seconds = metadata?.durationMs;
          final extension =
              p.url.extension(Uri.parse(locator).path).toLowerCase();
          final kind = seconds != null
              ? (seconds < 0 ? SourceKind.liveStream : SourceKind.httpMedia)
              : (_audioExtensions.contains(extension)
                  ? SourceKind.httpMedia
                  : SourceKind.liveStream);
          source = MediaSource.remote(locator, kind: kind);
        }
      } else {
        source = MediaSource.localFile(_resolveLocal(locator, sourcePath));
      }
      _singleLine(source.locator, 'A media path or URL');
      _rejectNested(source.locator, remote: source.isRemote);
      final fallback = source.isRemote
          ? source.locator
          : _context(source.locator).basenameWithoutExtension(source.locator);
      return TrackItem.fromSource(
          source,
          title == null || title.isEmpty ? fallback : title,
          source.isLive || (metadata?.durationMs ?? 0) < 0
              ? 0
              : metadata?.durationMs ?? 0);
    } on FormatException catch (error) {
      _badLine(line, error.message.toString());
    } on ArgumentError {
      _badLine(line, 'Invalid local file path.');
    }
  }

  String _resolveLocal(String path, String sourcePath) {
    _singleLine(path, 'A local file path');
    if (_drive.hasMatch(path) && !_windowsAbsolute.hasMatch(path)) {
      throw const FormatException(
          'Drive-relative paths are ambiguous; use an absolute or playlist-relative path.');
    }
    final context = _context(sourcePath);
    final directory = context.dirname(context.absolute(sourcePath));
    if (_windowsAbsolute.hasMatch(path) || path.startsWith(r'\\')) {
      return p.windows.normalize(path);
    }
    if (context.style == p.Style.windows &&
        RegExp(r'^[\\/](?![\\/])').hasMatch(path)) {
      final root = context.rootPrefix(directory);
      final separator =
          root.endsWith('\\') || root.endsWith('/') ? '' : context.separator;
      return context.normalize('$root$separator${path.substring(1)}');
    }
    // Windows relative separators are common even in playlists opened on POSIX.
    final relative =
        context.style == p.Style.posix ? path.replaceAll('\\', '/') : path;
    return context.normalize(context.join(directory, relative));
  }

  String _exportLocalPath(String path, String destinationPath,
      {bool relative = true}) {
    _singleLine(path, 'A local file path');
    if (_scheme.hasMatch(path) && !_windowsAbsolute.hasMatch(path)) {
      throw const FormatException('Local playlist entries must be file paths.');
    }
    final context = _context(path);
    if (!context.isAbsolute(path) || context.isRootRelative(path)) {
      throw const FormatException(
          'Local tracks must have absolute paths before saving.');
    }
    final destinationContext = _context(destinationPath);
    final normalized = context.normalize(path);
    if (!relative) return normalized;
    if (context.style != destinationContext.style) return normalized;
    final directory = context.dirname(context.absolute(destinationPath));
    final relativePath = context.relative(normalized, from: directory);
    // A filename beginning with # would otherwise be an M3U comment.
    return context.isRelative(relativePath) &&
            (relativePath.startsWith('#') ||
                RegExp(r'^\s').hasMatch(relativePath) ||
                _scheme.hasMatch(relativePath))
        ? '.${context.separator}$relativePath'
        : relativePath;
  }

  void _rejectNested(String locator, {required bool remote}) {
    final extension = remote
        ? p.url.extension(Uri.parse(locator).path).toLowerCase()
        : _context(locator).extension(locator).toLowerCase();
    if (extension == '.m3u' ||
        extension == '.pls' ||
        (!remote && extension == '.m3u8')) {
      throw const FormatException(
          'Nested playlist documents are not supported. Open that playlist separately.');
    }
  }

  p.Context _context(String path) =>
      _windowsAbsolute.hasMatch(path) || path.startsWith(r'\\')
          ? p.windows
          : path.startsWith('/')
              ? p.posix
              : p.context;

  String _extension(String path) {
    final extension = _context(path).extension(path).toLowerCase();
    if (!{'.m3u', '.m3u8', '.pls'}.contains(extension)) {
      throw const FormatException('Choose an M3U, M3U8 or PLS playlist file.');
    }
    return extension;
  }

  int _duration(String value, int line) {
    if (!RegExp(r'^[+-]?\d+(?:\.\d+)?$').hasMatch(value)) {
      _badLine(line, 'Invalid playlist duration in seconds.');
    }
    final seconds = double.tryParse(value);
    if (seconds == null || !seconds.isFinite || seconds.abs() > 9000000000) {
      _badLine(line, 'The playlist duration is too large.');
    }
    return seconds < 0 ? -1 : (seconds * 1000).round();
  }

  String _decodeText(List<int> bytes, String extension,
      PlaylistLegacyEncoding legacyEncoding) {
    var data = bytes;
    final bom = data.length >= 3 &&
        data[0] == 0xef &&
        data[1] == 0xbb &&
        data[2] == 0xbf;
    if (bom) data = data.sublist(3);
    if (data.length >= 2 &&
        ((data[0] == 0xff && data[1] == 0xfe) ||
            (data[0] == 0xfe && data[1] == 0xff))) {
      throw const FormatException(
          'UTF-16 playlists are not supported. Save as UTF-8 M3U8.');
    }
    try {
      return utf8.decode(data);
    } on FormatException {
      if (extension == '.m3u8' || bom) {
        throw const FormatException(
            'The playlist is not valid UTF-8. Save it as UTF-8 M3U8.');
      }
      final mapping = legacyEncoding == PlaylistLegacyEncoding.windows1250
          ? _windows1250
          : _windows1252;
      return String.fromCharCodes(
          data.map((byte) => byte < 128 ? byte : mapping[byte - 128]));
    }
  }

  Uint8List _encodeLegacy(String text, PlaylistLegacyEncoding encoding) {
    final mapping = encoding == PlaylistLegacyEncoding.windows1250
        ? _windows1250
        : _windows1252;
    final bytes = <int>[];
    for (final rune in text.runes) {
      if (rune < 128) {
        bytes.add(rune);
      } else {
        final index = mapping.indexOf(rune);
        if (index < 0) {
          final name = encoding == PlaylistLegacyEncoding.windows1250
              ? 'Windows-1250'
              : 'Windows-1252';
          throw FormatException(
              'This playlist contains characters outside $name. Save as M3U8 instead.');
        }
        bytes.add(index + 128);
      }
    }
    return Uint8List.fromList(bytes);
  }

  void _singleLine(String value, String description) {
    if (_controls.hasMatch(value) || value.length > _maxLineLength - 64) {
      throw FormatException(
          '$description contains control characters or is too long.');
    }
    if (description != 'A playlist title' && value.trim().isEmpty) {
      throw FormatException('$description is empty.');
    }
  }

  Never _badLine(int line, String message) =>
      throw FormatException('Playlist line $line: $message');
  Never _tooLarge() => throw FormatException(
      'The playlist exceeds the $maxFileBytes-byte limit.');
  Never _tooMany() => throw FormatException(
      'The playlist exceeds the $maxEntries-entry limit.');
}

class _PlaylistMetadata {
  const _PlaylistMetadata(this.durationMs, this.title);
  final int? durationMs;
  final String? title;
}

// Undefined code-page positions retain their control code and are rejected.
const _windows1250 = [
  0x20ac,
  0x81,
  0x201a,
  0x83,
  0x201e,
  0x2026,
  0x2020,
  0x2021,
  0x88,
  0x2030,
  0x160,
  0x2039,
  0x15a,
  0x164,
  0x17d,
  0x179,
  0x90,
  0x2018,
  0x2019,
  0x201c,
  0x201d,
  0x2022,
  0x2013,
  0x2014,
  0x98,
  0x2122,
  0x161,
  0x203a,
  0x15b,
  0x165,
  0x17e,
  0x17a,
  0xa0,
  0x2c7,
  0x2d8,
  0x141,
  0xa4,
  0x104,
  0xa6,
  0xa7,
  0xa8,
  0xa9,
  0x15e,
  0xab,
  0xac,
  0xad,
  0xae,
  0x17b,
  0xb0,
  0xb1,
  0x2db,
  0x142,
  0xb4,
  0xb5,
  0xb6,
  0xb7,
  0xb8,
  0x105,
  0x15f,
  0xbb,
  0x13d,
  0x2dd,
  0x13e,
  0x17c,
  0x154,
  0xc1,
  0xc2,
  0x102,
  0xc4,
  0x139,
  0x106,
  0xc7,
  0x10c,
  0xc9,
  0x118,
  0xcb,
  0x11a,
  0xcd,
  0xce,
  0x10e,
  0x110,
  0x143,
  0x147,
  0xd3,
  0xd4,
  0x150,
  0xd6,
  0xd7,
  0x158,
  0x16e,
  0xda,
  0x170,
  0xdc,
  0xdd,
  0x162,
  0xdf,
  0x155,
  0xe1,
  0xe2,
  0x103,
  0xe4,
  0x13a,
  0x107,
  0xe7,
  0x10d,
  0xe9,
  0x119,
  0xeb,
  0x11b,
  0xed,
  0xee,
  0x10f,
  0x111,
  0x144,
  0x148,
  0xf3,
  0xf4,
  0x151,
  0xf6,
  0xf7,
  0x159,
  0x16f,
  0xfa,
  0x171,
  0xfc,
  0xfd,
  0x163,
  0x2d9,
];
const _windows1252 = [
  0x20ac,
  0x81,
  0x201a,
  0x192,
  0x201e,
  0x2026,
  0x2020,
  0x2021,
  0x2c6,
  0x2030,
  0x160,
  0x2039,
  0x152,
  0x8d,
  0x17d,
  0x8f,
  0x90,
  0x2018,
  0x2019,
  0x201c,
  0x201d,
  0x2022,
  0x2013,
  0x2014,
  0x2dc,
  0x2122,
  0x161,
  0x203a,
  0x153,
  0x9d,
  0x17e,
  0x178,
  0xa0,
  0xa1,
  0xa2,
  0xa3,
  0xa4,
  0xa5,
  0xa6,
  0xa7,
  0xa8,
  0xa9,
  0xaa,
  0xab,
  0xac,
  0xad,
  0xae,
  0xaf,
  0xb0,
  0xb1,
  0xb2,
  0xb3,
  0xb4,
  0xb5,
  0xb6,
  0xb7,
  0xb8,
  0xb9,
  0xba,
  0xbb,
  0xbc,
  0xbd,
  0xbe,
  0xbf,
  0xc0,
  0xc1,
  0xc2,
  0xc3,
  0xc4,
  0xc5,
  0xc6,
  0xc7,
  0xc8,
  0xc9,
  0xca,
  0xcb,
  0xcc,
  0xcd,
  0xce,
  0xcf,
  0xd0,
  0xd1,
  0xd2,
  0xd3,
  0xd4,
  0xd5,
  0xd6,
  0xd7,
  0xd8,
  0xd9,
  0xda,
  0xdb,
  0xdc,
  0xdd,
  0xde,
  0xdf,
  0xe0,
  0xe1,
  0xe2,
  0xe3,
  0xe4,
  0xe5,
  0xe6,
  0xe7,
  0xe8,
  0xe9,
  0xea,
  0xeb,
  0xec,
  0xed,
  0xee,
  0xef,
  0xf0,
  0xf1,
  0xf2,
  0xf3,
  0xf4,
  0xf5,
  0xf6,
  0xf7,
  0xf8,
  0xf9,
  0xfa,
  0xfb,
  0xfc,
  0xfd,
  0xfe,
  0xff,
];
