// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'karaoke_repository.dart' show KaraokeCancelledException;
import 'lyrics.dart';

class PortableSong {
  const PortableSong({
    required this.title,
    required this.backing,
    required this.guide,
    required this.lyrics,
    required this.frames,
    required this.provenance,
  });

  final String title;
  final File backing;
  final File? guide;
  final String? lyrics;
  final int frames;
  final String provenance;
}

const _backing = 'backing.wav';
const _guide = 'guide.wav';
const _lyrics = 'lyrics.lrc';
const _manifest = 'manifest.json';
const _rate = 48000;
const _maxFrames = 30 * 60 * _rate;
const _maxWav = 44 + 4 * _maxFrames;
const _limits = {
  _backing: _maxWav,
  _guide: _maxWav,
  _lyrics: LyricSheet.maxBytes,
  _manifest: 16 * 1024,
};

/// Run on a worker isolate. Version 1 accepts only flat ZIP32 stored files,
/// without descriptors, extra fields, comments, padding or embedded paths.
abstract final class PortablePackage {
  // Two 30-minute WAVs, lyrics, manifest and room for all four ZIP headers.
  static const maxBytes = 2 * _maxWav + LyricSheet.maxBytes + 16384 + 1024;

  static Future<void> write({
    required File output,
    required File backing,
    File? guide,
    String? lyrics,
    required String title,
    required String provenance,
    void Function(double)? progress,
    bool Function()? cancelled,
  }) async {
    _checkCancellation(cancelled);
    final size = await backing.length();
    final frames = (size - 44) ~/ 4;
    _validateMetadata(title, provenance, frames);
    if (size != 44 + 4 * frames ||
        (guide != null && await guide.length() != size)) {
      throw const FormatException('Inconsistent karaoke stem lengths.');
    }
    if (lyrics != null && lyrics.length > LyricSheet.maxBytes) {
      throw const FormatException('Lyrics too large.');
    }
    final text = lyrics == null ? null : utf8.encode(lyrics);
    if (text != null) _validateLyrics(text, frames);
    final transfer =
        _Transfer(size * (guide == null ? 1 : 2), progress, cancelled);

    // Reserve the name exclusively, even when it aliases one of the inputs.
    // Only the creator may remove this file on a failed or cancelled write.
    await output.create(exclusive: true);
    var complete = false;
    try {
      final zip = await output.open(mode: FileMode.writeOnly);
      try {
        final entries = <_Entry>[];
        final hashes = <String, String>{};
        Future<void> addText(String name, List<int> data) async {
          final entry =
              _Entry(name, data.length, await zip.position(), _crc(data));
          entries.add(entry);
          await zip.writeFrom(entry.header(central: false));
          await zip.writeFrom(data);
          hashes[name] = sha256.convert(data).toString();
        }

        Future<void> addAudio(String name, File file) async {
          final offset = await zip.position();
          // Reserve the local header, then fill in its CRC without a second
          // pass over the source recording.
          await zip.setPosition(offset + 30 + name.length);
          final input = await file.open();
          try {
            final result = await transfer.copyWav(input, zip, frames);
            if (await input.length() != size) {
              throw const FormatException('Stem changed during export.');
            }
            final entry = _Entry(name, size, offset, result.crc);
            entries.add(entry);
            hashes[name] = result.hash;
            await zip.setPosition(offset);
            await zip.writeFrom(entry.header(central: false));
            await zip.setPosition(entry.end);
          } finally {
            await input.close();
          }
        }

        await addAudio(_backing, backing);
        if (guide != null) await addAudio(_guide, guide);
        if (text != null) await addText(_lyrics, text);
        await addText(
            _manifest,
            utf8.encode(jsonEncode({
              'version': 1,
              'title': title,
              'provenance': provenance,
              'sampleRate': _rate,
              'frames': frames,
              'sha256': hashes,
            })));
        final directory = await zip.position();
        for (final entry in entries) {
          await zip.writeFrom(entry.header(central: true));
        }
        final end = ByteData(22)
          ..put32(0, 0x06054b50)
          ..put16(8, entries.length)
          ..put16(10, entries.length)
          ..put32(12, await zip.position() - directory)
          ..put32(16, directory);
        await zip.writeFrom(end.buffer.asUint8List());
        await zip.flush();
      } finally {
        await zip.close();
      }
      _checkCancellation(cancelled);
      complete = true;
    } finally {
      if (!complete) await output.delete();
    }
  }

  static Future<PortableSong> read({
    required File archive,
    required Directory packages,
    void Function(double)? progress,
    bool Function()? cancelled,
  }) async {
    _checkCancellation(cancelled);
    final zip = await archive.open();
    try {
      final entries = await _directory(zip);
      final manifest = await entries[_manifest]!.readText(zip);
      final metadata = _decodeManifest(manifest, entries.keys);
      final frames = metadata.frames;
      final size = 44 + frames * 4;
      final guide = entries[_guide];
      if (entries[_backing]!.size != size ||
          (guide != null && guide.size != size)) {
        throw const FormatException('Manifest and stem lengths disagree.');
      }
      final lyricBytes = await entries[_lyrics]?.readText(zip);
      String? lyrics;
      if (lyricBytes != null) {
        if (sha256.convert(lyricBytes).toString() != metadata.hashes[_lyrics]) {
          throw const FormatException('Lyrics checksum mismatch.');
        }
        lyrics = _validateLyrics(lyricBytes, frames);
      }
      final transfer =
          _Transfer(size * (guide == null ? 1 : 2), progress, cancelled);
      _checkCancellation(cancelled);
      await packages.create(recursive: true);
      final staging = await packages.createTemp('.import-');
      File staged(String name) => File(p.join(staging.path, name));
      var installed = false;
      try {
        for (final entry in [entries[_backing]!, if (guide != null) guide]) {
          await zip.setPosition(entry.start);
          final out = await staged(entry.name).open(mode: FileMode.writeOnly);
          try {
            final result = await transfer.copyWav(zip, out, frames);
            if (result.crc != entry.crc ||
                result.hash != metadata.hashes[entry.name]) {
              throw const FormatException('Karaoke stem checksum mismatch.');
            }
          } finally {
            await out.close();
          }
        }
        if (lyricBytes != null) await staged(_lyrics).writeAsBytes(lyricBytes);
        await staged(_manifest).writeAsBytes(manifest);
        final random = Random.secure();
        final id = List.generate(16,
                (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
            .join();
        final target = p.join(packages.path, id);
        if (await FileSystemEntity.type(target, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw FileSystemException('Karaoke package already exists.', target);
        }
        _checkCancellation(cancelled);
        await staging.rename(target);
        installed = true;
        return PortableSong(
          title: metadata.title,
          backing: File(p.join(target, _backing)),
          guide: guide == null ? null : File(p.join(target, _guide)),
          lyrics: lyrics,
          frames: frames,
          provenance: metadata.provenance,
        );
      } finally {
        if (!installed) await staging.delete(recursive: true);
      }
    } finally {
      await zip.close();
    }
  }
}

void _checkCancellation(bool Function()? cancelled) {
  if (cancelled?.call() == true) throw const KaraokeCancelledException();
}

void _validateMetadata(String title, String provenance, int frames) {
  if (title.trim().isEmpty ||
      title.length > 512 ||
      RegExp(r'^(?:[a-z]:[\\/]|[\\/]|file:)', caseSensitive: false)
          .hasMatch(title.trimLeft()) ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(title) ||
      !const {'manual', 'center', 'ai'}.contains(provenance) ||
      frames < 1 ||
      frames > _maxFrames) {
    throw const FormatException('Invalid karaoke song metadata.');
  }
}

String _validateLyrics(List<int> bytes, int frames) {
  final sheet = LyricSheet.parse(bytes);
  if (sheet.warnings.isNotEmpty ||
      RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]')
          .hasMatch(sheet.originalText) ||
      sheet.cues.any((cue) =>
          cue.timeMs < 0 ||
          cue.timeMs * 48 >= frames ||
          cue.words.any((word) => word.endMs * 48 > frames))) {
    throw const FormatException('Invalid lyrics or timing outside the song.');
  }
  return sheet.originalText;
}

({String title, String provenance, int frames, Map<String, dynamic> hashes})
    _decodeManifest(List<int> bytes, Iterable<String> entries) {
  final text = utf8.decode(bytes);
  final data = jsonDecode(text);
  if (data is! Map<String, dynamic> ||
      data.length != 6 ||
      data['version'] is! int ||
      data['version'] != 1 ||
      data['sampleRate'] is! int ||
      data['sampleRate'] != _rate ||
      data['title'] is! String ||
      data['provenance'] is! String ||
      data['frames'] is! int ||
      data['sha256'] is! Map<String, dynamic>) {
    throw const FormatException('Unsupported karaoke manifest.');
  }
  final title = data['title'] as String;
  final provenance = data['provenance'] as String;
  final frames = data['frames'] as int;
  _validateMetadata(title, provenance, frames);
  final hashes = data['sha256'] as Map<String, dynamic>;
  // jsonDecode keeps the last duplicate key. Count original key separators
  // outside JSON string literals as well, so duplicates cannot hide fields.
  final tokens = RegExp(r'"(?:[^"\\]|\\.)*"|:').allMatches(text);
  if (hashes.length != entries.length - 1 ||
      entries
          .where((name) => name != _manifest)
          .any((name) => hashes[name] is! String) ||
      tokens.where((token) => token[0] == ':').length != 6 + hashes.length) {
    throw const FormatException('Invalid karaoke manifest assets.');
  }
  return (title: title, provenance: provenance, frames: frames, hashes: hashes);
}

extension on ByteData {
  int u16(int at) => getUint16(at, Endian.little);
  int u32(int at) => getUint32(at, Endian.little);
  void put16(int at, int value) => setUint16(at, value, Endian.little);
  void put32(int at, int value) => setUint32(at, value, Endian.little);
}

Future<Uint8List> _read(RandomAccessFile file, int size) async {
  final bytes = await file.read(size);
  if (bytes.length != size) {
    throw const FormatException('Truncated karaoke data.');
  }
  return bytes;
}

class _Entry {
  const _Entry(this.name, this.size, this.offset, this.crc);
  final String name;
  final int size, offset, crc;
  int get start => offset + 30 + name.length;
  int get end => start + size;

  Future<Uint8List> readText(RandomAccessFile file) async {
    await file.setPosition(start);
    final data = await _read(file, size);
    if (_crc(data) != crc) throw const FormatException('Invalid ZIP checksum.');
    return data;
  }

  Uint8List header({required bool central}) {
    final prefix = central ? 46 : 30;
    final bytes = Uint8List(prefix + name.length)
      ..setAll(prefix, name.codeUnits);
    final header = ByteData.sublistView(bytes);
    if (central) {
      header
        ..put32(0, 0x02014b50)
        ..put16(4, 20)
        ..put32(42, offset);
    } else {
      header.put32(0, 0x04034b50);
    }
    final base = central ? 6 : 4;
    header
      ..put16(base, 20)
      ..put16(base + 8, 33) // DOS date, 1980-01-01
      ..put32(base + 10, crc)
      ..put32(base + 14, size)
      ..put32(base + 18, size)
      ..put16(base + 22, name.length);
    return bytes;
  }
}

Future<Map<String, _Entry>> _directory(RandomAccessFile zip) async {
  final length = await zip.length();
  if (length < 22 || length > PortablePackage.maxBytes) {
    throw const FormatException('Invalid karaoke archive size.');
  }
  await zip.setPosition(length - 22);
  final footer = ByteData.sublistView(await _read(zip, 22));
  final count = footer.u16(10);
  final offset = footer.u32(16);
  if (footer.u32(0) != 0x06054b50 ||
      footer.u32(4) != 0 ||
      footer.u16(8) != count ||
      count < 2 ||
      count > _limits.length ||
      footer.u16(20) != 0 ||
      offset + footer.u32(12) != length - 22) {
    throw const FormatException('Invalid karaoke ZIP directory.');
  }
  await zip.setPosition(offset);
  final entries = <String, _Entry>{};
  for (var i = 0; i < count; i++) {
    final central = ByteData.sublistView(await _read(zip, 46));
    final nameLength = central.u16(28);
    final size = central.u32(24);
    final attributes = central.u32(38);
    final type = attributes >> 28;
    if (central.u32(0) != 0x02014b50 ||
        central.u16(6) > 20 ||
        (central.u16(8) & ~0x800) != 0 ||
        central.u16(10) != 0 ||
        central.u32(20) != size ||
        nameLength > 13 ||
        central.u32(30) != 0 ||
        central.u16(34) != 0 ||
        (type != 0 && type != 8) ||
        (attributes & 0x458) != 0) {
      throw const FormatException('Unsupported karaoke ZIP entry.');
    }
    final name = ascii.decode(await _read(zip, nameLength));
    if (!_limits.containsKey(name) ||
        entries.containsKey(name) ||
        size > _limits[name]!) {
      throw const FormatException('Unexpected or oversized karaoke entry.');
    }
    final entry = _Entry(name, size, central.u32(42), central.u32(16));
    entries[name] = entry;
    final next = await zip.position();
    if (entry.end > offset) throw const FormatException('Invalid ZIP extent.');
    await zip.setPosition(entry.offset);
    final local = ByteData.sublistView(await _read(zip, 30));
    if (local.u32(0) != 0x04034b50 ||
        ascii.decode(await _read(zip, nameLength)) != name) {
      throw const FormatException('Inconsistent karaoke ZIP headers.');
    }
    // Both headers share the 26 bytes from version through extra length.
    for (var j = 0; j < 26; j++) {
      if (local.getUint8(4 + j) != central.getUint8(6 + j)) {
        throw const FormatException('Inconsistent karaoke ZIP headers.');
      }
    }
    await zip.setPosition(next);
  }
  if (await zip.position() != length - 22 ||
      !entries.containsKey(_manifest) ||
      !entries.containsKey(_backing)) {
    throw const FormatException('Incomplete karaoke ZIP directory.');
  }
  // Every byte before the central directory belongs to exactly one asset.
  final ordered = entries.values.toList()
    ..sort((a, b) => a.offset.compareTo(b.offset));
  var cursor = 0;
  for (final entry in ordered) {
    if (entry.offset != cursor) {
      throw const FormatException('Invalid ZIP layout.');
    }
    cursor = entry.end;
  }
  if (cursor != offset) throw const FormatException('Unexpected ZIP padding.');
  return entries;
}

void _validateWav(Uint8List bytes, int frames) {
  final wav = ByteData.sublistView(bytes);
  if (wav.u32(0) != 0x46464952 ||
      wav.u32(4) != 36 + frames * 4 ||
      wav.u32(8) != 0x45564157 ||
      wav.u32(12) != 0x20746d66 ||
      wav.u32(16) != 16 ||
      wav.u16(20) != 1 ||
      wav.u16(22) != 2 ||
      wav.u32(24) != _rate ||
      wav.u32(28) != _rate * 4 ||
      wav.u16(32) != 4 ||
      wav.u16(34) != 16 ||
      wav.u32(36) != 0x61746164 ||
      wav.u32(40) != frames * 4) {
    throw const FormatException('Expected a 48 kHz stereo PCM16 WAV stem.');
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

final _table = Uint32List.fromList(List.generate(256, (value) {
  for (var i = 0; i < 8; i++) {
    value = (value >> 1) ^ (value.isOdd ? 0xedb88320 : 0);
  }
  return value;
}));

int _crc(List<int> bytes, [int previous = 0]) {
  var crc = previous ^ 0xffffffff;
  for (final byte in bytes) {
    crc = _table[(crc ^ byte) & 255] ^ (crc >> 8);
  }
  return crc ^ 0xffffffff;
}

class _Transfer {
  _Transfer(this.total, this.progress, this.cancelled);

  final int total;
  final void Function(double)? progress;
  final bool Function()? cancelled;
  int done = 0;

  Future<({int crc, String hash})> copyWav(
    RandomAccessFile source,
    RandomAccessFile output,
    int frames,
  ) async {
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    var crc = 0;
    final size = 44 + frames * 4;
    var remaining = size;
    while (remaining > 0) {
      _checkCancellation(cancelled);
      final bytes = await _read(source, min(remaining, 256 * 1024));
      if (remaining == size) _validateWav(bytes, frames);
      crc = _crc(bytes, crc);
      hash.add(bytes);
      await output.writeFrom(bytes);
      remaining -= bytes.length;
      done += bytes.length;
      progress?.call(done / total);
    }
    hash.close();
    return (crc: crc, hash: digest.value.toString());
  }
}
