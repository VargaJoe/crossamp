// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/karaoke/portable_package.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Uint8List _wav(int frames, [int sample = 42]) {
  final bytes = Uint8List(44 + 4 * frames)
    ..setAll(0, ascii.encode('RIFF'))
    ..setAll(8, ascii.encode('WAVEfmt '))
    ..setAll(36, ascii.encode('data'));
  ByteData.sublistView(bytes)
    ..setUint32(4, bytes.length - 8, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 2, Endian.little)
    ..setUint32(24, 48000, Endian.little)
    ..setUint32(28, 192000, Endian.little)
    ..setUint16(32, 4, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, frames * 4, Endian.little);
  bytes.last = sample;
  return bytes;
}

// Use the independent gzip trailer CRC to build internally consistent
// tampered archives, including ones whose payload fails only SHA-256.
int _crc(List<int> data) {
  final gzipBytes = Uint8List.fromList(gzip.encode(data));
  return ByteData.sublistView(gzipBytes)
      .getUint32(gzipBytes.length - 8, Endian.little);
}

class _Member {
  _Member(this.bytes, this.central);
  final Uint8List bytes;
  final int central;
  late final data = ByteData.sublistView(bytes);
  late final local = data.getUint32(central + 42, Endian.little);
  late final nameLength = data.getUint16(central + 28, Endian.little);
  late final start = local + 30 + nameLength;
  late final payload = Uint8List.sublistView(
      bytes, start, start + data.getUint32(central + 24, Endian.little));

  void rename(String name) {
    expect(name.length, lessThanOrEqualTo(nameLength));
    data.setUint16(central + 28, name.length, Endian.little);
    data.setUint16(local + 26, name.length, Endian.little);
    bytes.setAll(local + 30, ascii.encode(name));
    bytes.setAll(central + 46, ascii.encode(name));
  }

  void patchCrc() {
    final crc = _crc(payload);
    data.setUint32(local + 14, crc, Endian.little);
    data.setUint32(central + 16, crc, Endian.little);
  }

  void replace(String from, String to) {
    expect(from.length, to.length);
    final text = utf8.decode(payload);
    expect(text, contains(from));
    payload.setAll(0, utf8.encode(text.replaceFirst(from, to)));
    patchCrc();
  }
}

Map<String, _Member> _members(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var at = data.getUint32(bytes.length - 6, Endian.little);
  final entries = <String, _Member>{};
  while (at < bytes.length - 22) {
    final member = _Member(bytes, at);
    final name =
        ascii.decode(bytes.sublist(at + 46, at + 46 + member.nameLength));
    entries[name] = member;
    at += 46 + member.nameLength;
  }
  return entries;
}

void main() {
  late Directory root, packages;
  late File backing, guide, archive;
  const title = 'Árvíz "A:B"';
  const timed = '[00:00.10]<00:00.10>Ősz<00:01.00>';
  setUp(() async {
    root = await Directory.systemTemp.createTemp('crossamp-portable-');
    packages = await Directory(p.join(root.path, 'packages')).create();
    backing =
        await File(p.join(root.path, 'original.wav')).writeAsBytes(_wav(48000));
    guide = await File(p.join(root.path, 'voice.wav'))
        .writeAsBytes(_wav(48000, 13));
    archive = File(p.join(root.path, 'song.crossamp-karaoke.zip'));
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> write(
          {String? lyrics = timed,
          String provenance = 'manual',
          bool withGuide = true}) =>
      PortablePackage.write(
          output: archive,
          backing: backing,
          guide: withGuide ? guide : null,
          lyrics: lyrics,
          title: title,
          provenance: provenance);
  Future<PortableSong> read() =>
      PortablePackage.read(archive: archive, packages: packages);

  test('round trip installs verified assets under independent local IDs',
      () async {
    await write(provenance: 'center');
    final members = _members(await archive.readAsBytes());
    expect(
        members.keys,
        unorderedEquals(
            ['manifest.json', 'lyrics.lrc', 'backing.wav', 'guide.wav']));
    for (final m in members.values) {
      expect(m.data.getUint32(m.central + 16, Endian.little), _crc(m.payload));
    }
    final song = await read();
    expect(song.title, title);
    expect(song.frames, 48000);
    expect(song.provenance, 'center');
    expect(song.lyrics, timed);
    final path = song.backing.parent.path;
    expect(p.dirname(path), packages.path);
    expect(p.basename(path), matches(RegExp(r'^[a-f0-9]{32}$')));
    expect(await song.backing.readAsBytes(), await backing.readAsBytes());
    expect(await song.guide!.readAsBytes(), await guide.readAsBytes());
    expect(await File(p.join(path, 'lyrics.lrc')).readAsString(), timed);
    final manifest =
        jsonDecode(await File(p.join(path, 'manifest.json')).readAsString());
    expect(manifest['sha256']['backing.wav'],
        sha256.convert(await backing.readAsBytes()).toString());
    expect(manifest['sampleRate'], 48000);
    expect(manifest.toString(), isNot(contains(root.path)));
    expect((await read()).backing.path, isNot(song.backing.path));
  });

  for (final text in [null, '\ufeffÉnek\r\n歌']) {
    test('backing alone with ${text == null ? "no" : "plain"} lyrics',
        () async {
      await write(withGuide: false, lyrics: text, provenance: 'ai');
      final song = await read();
      expect(song.guide, isNull);
      expect(song.lyrics, text);
      expect(song.provenance, 'ai');
      expect(song.backing.parent.listSync().length, text == null ? 2 : 3);
    });
  }

  test('invalid inputs never leave a partial output or modify a source',
      () async {
    await expectLater(write(provenance: 'unknown'), throwsFormatException);
    for (final name in [
      r'C:\Music\song.wav',
      '/music/song.wav',
      'file:///song.wav'
    ]) {
      await expectLater(
          PortablePackage.write(
              output: archive,
              backing: backing,
              title: name,
              provenance: 'manual'),
          throwsFormatException);
    }
    for (final text in [
      '[00:01.00]end',
      '[offset:1]\n[00:00]early',
      '[00:00]<00:00>long<00:01.001>',
      'PK\x03\x04',
      'x' * 16385
    ]) {
      await expectLater(write(lyrics: text), throwsFormatException);
    }
    await guide.writeAsBytes(_wav(47999));
    await expectLater(write(), throwsFormatException);
    for (final index in [0, 4, 8, 12, 16, 20, 22, 24, 28, 32, 34, 36, 40]) {
      final wrongHeader = _wav(48000);
      wrongHeader[index] ^= 1;
      await guide.writeAsBytes(wrongHeader);
      await expectLater(write(), throwsFormatException);
      expect(await archive.exists(), isFalse);
    }
    await expectLater(
        PortablePackage.write(
            output: backing, backing: backing, title: title, provenance: 'ai'),
        throwsA(isA<FileSystemException>()));
    expect(await backing.readAsBytes(), _wav(48000));
    await write(withGuide: false);
    final saved = await archive.readAsBytes();
    await expectLater(write(withGuide: false, lyrics: null),
        throwsA(isA<FileSystemException>()));
    expect(await archive.readAsBytes(), saved);
  });

  test('reject malformed ZIP structures before installation', () async {
    await write();
    final original = await archive.readAsBytes();
    final edits = <String, void Function(_Member)>{
      'traversal': (m) => m.rename('../song.wav'),
      'absolute': (m) => m.rename('C:/song.wav'),
      'nested archive': (m) => m.rename('archive.zip'),
      'link': (m) =>
          m.data.setUint32(m.central + 38, 0xa1ff0000, Endian.little),
      'directory': (m) => m.bytes[m.central + 38] = 16,
      'compression': (m) => m.bytes[m.central + 10] = 8,
      'encrypted': (m) => m.bytes[m.central + 8] = 1,
      'extra field': (m) => m.bytes[m.central + 30] = 1,
      'local header': (m) => m.bytes[m.local + 8] = 8,
      'local path': (m) => m.bytes[m.local + 30] = 47,
      'bad crc': (m) => m.payload.last ^= 1,
      'invalid SHA-256': (m) {
        m.payload.last ^= 1;
        m.patchCrc();
      },
      'excess entries': (m) => m.bytes[m.bytes.length - 12] = 65,
      'oversized asset': (m) {
        for (final at in [
          m.central + 20,
          m.central + 24,
          m.local + 18,
          m.local + 22
        ]) {
          m.data.setUint32(at, 0xffffffff, Endian.little);
        }
      },
      'duplicate': (m) => _members(m.bytes)['lyrics.lrc']!.rename('guide.wav'),
      'overlap': (m) => m.data.setUint32(
          _members(m.bytes)['guide.wav']!.central + 42, 0, Endian.little),
    };
    for (final edit in edits.entries) {
      final bytes = Uint8List.fromList(original);
      edit.value(_members(bytes)['backing.wav']!);
      await archive.writeAsBytes(bytes);
      await expectLater(read(), throwsFormatException, reason: edit.key);
      expect(packages.listSync(), isEmpty);
    }
    await archive.writeAsBytes(original.sublist(0, original.length - 1));
    await expectLater(read(), throwsFormatException);
  });

  test('reject future schemas and invalid metadata despite valid ZIP CRCs',
      () async {
    await write();
    final original = await archive.readAsBytes();
    for (final change in {
      '"version":1': '"version":2',
      '"frames":48000': '"frames":48001',
      'manual': 'remote',
      '"sampleRate":48000': '"sampleRate":44100',
      '"title"': '"extra"',
      'guide.wav': 'other.wav',
    }.entries) {
      final bytes = Uint8List.fromList(original);
      _members(bytes)['manifest.json']!.replace(change.key, change.value);
      await archive.writeAsBytes(bytes);
      await expectLater(read(), throwsFormatException, reason: change.key);
      expect(packages.listSync(), isEmpty);
    }
  });

  test('verify cue and UTF-8 bounds even when both hashes match', () async {
    await write(lyrics: '[00:00]test');
    final original = await archive.readAsBytes();
    for (final changed in [
      ascii.encode('[00:01]test'),
      ascii.encode('[00:00]test')..last = 255
    ]) {
      final bytes = Uint8List.fromList(original);
      final members = _members(bytes);
      final lyrics = members['lyrics.lrc']!;
      final hash = sha256.convert(lyrics.payload).toString();
      lyrics.payload.setAll(0, changed);
      lyrics.patchCrc();
      members['manifest.json']!
          .replace(hash, sha256.convert(changed).toString());
      await archive.writeAsBytes(bytes);
      await expectLater(read(), throwsFormatException);
      expect(packages.listSync(), isEmpty);
    }
  });

  test('I/O errors during transfer preserve accepted assets and remove staging',
      () async {
    void simulateFailure(double progress) {
      throw const FileSystemException('Simulated storage failure');
    }

    final failure = throwsA(isA<FileSystemException>());
    await expectLater(
        PortablePackage.write(
          output: archive,
          backing: backing,
          title: title,
          provenance: 'manual',
          progress: simulateFailure,
        ),
        failure);
    expect(await archive.exists(), isFalse);
    await write();
    final accepted = await read();
    await expectLater(
        PortablePackage.read(
            archive: archive, packages: packages, progress: simulateFailure),
        failure);
    expect(packages.listSync().single.path, accepted.backing.parent.path);
    expect(await accepted.backing.readAsBytes(), await backing.readAsBytes());
  });

  test('mid-stream cancellation cleans only this job', () async {
    await backing.writeAsBytes(_wav(144000));
    var progress = 0.0;
    final cancelled = throwsA(isA<KaraokeCancelledException>());
    await expectLater(
        PortablePackage.write(
            output: archive,
            backing: backing,
            title: title,
            provenance: 'manual',
            progress: (value) => progress = value,
            cancelled: () => progress > 0),
        cancelled);
    expect(progress, inExclusiveRange(0, 1));
    expect(await archive.exists(), isFalse);
    await write(withGuide: false);
    final accepted = await read();
    progress = 0;
    await expectLater(
        PortablePackage.read(
            archive: archive,
            packages: packages,
            progress: (value) => progress = value,
            cancelled: () => progress > 0),
        cancelled);
    expect(progress, inExclusiveRange(0, 1));
    expect(packages.listSync().single.path, accepted.backing.parent.path);
    expect(await accepted.backing.readAsBytes(), await backing.readAsBytes());
  });
}
