// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_amp/services/device_link.dart';
import 'package:cross_amp/services/device_stream.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory folder;
  late File file;
  final audio = _wave();
  late DeviceStreamHost host;
  late DeviceStreamClient client;
  late DevicePeer sender, receiver;
  final source = DeviceLink(deviceName: 'Library');
  final player = DeviceLink(deviceName: 'Listener');
  final http = HttpClient()..findProxy = (_) => 'DIRECT';
  late Map<String, dynamic> manifest;
  final reads = <Map<String, dynamic>>[];

  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('crossamp-stream-');
    file = await File('${folder.path}/private track.WAV').writeAsBytes(audio);
    await source.start(InternetAddress.loopbackIPv4);
    await player.start(InternetAddress.loopbackIPv4);
    final connecting = player.connect(source.createInvitation().code);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (source.pending.isEmpty) {
      if (DateTime.now().isAfter(deadline)) fail('Pairing timed out.');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await source.approve(source.pending.single.id);
    sender = await connecting;
    receiver = source.peers.single;
    source.onRequest = (peer, op, args, allowed) async {
      if (op != 'stream.read' || !allowed()) throw StateError('Denied');
      final result = await host.read(peer, args);
      if (!allowed()) throw StateError('Revoked');
      return result;
    };
  });

  setUp(() async {
    reads.clear();
    host = DeviceStreamHost();
    client = DeviceStreamClient();
    manifest = await host.publish(receiver, file);
  });

  tearDown(() {
    client.dispose();
    host.dispose();
  });

  tearDownAll(() async {
    http.close(force: true);
    for (final link in [source, player]) {
      await link.stop();
      link.dispose();
    }
    await folder.delete(recursive: true);
  });

  Future<String> open() => client.open(sender, manifest, (args) {
        reads.add(args);
        return player.call(sender.id, 'stream.read', args);
      });

  Future<HttpClientResponse> request(String url,
      {String method = 'GET', String? range}) async {
    final req = await http.openUrl(method, Uri.parse(url));
    if (range != null) req.headers.set('Range', range);
    return req.close();
  }

  test('HEAD probes metadata without disclosing paths or reading audio',
      () async {
    expect(manifest.keys, unorderedEquals(['id', 'size', 'extension']));
    expect(manifest['extension'], 'wav');
    final url = await open();
    expect(url,
        matches(r'^http://127\.0\.0\.1:\d+/device-stream/[\w-]{32}\.wav$'));
    expect(url, isNot(contains(manifest['id'])));
    final head = await request(url, method: 'HEAD');
    expect(head.statusCode, 200);
    expect(head.contentLength, audio.length);
    expect(head.headers.contentType!.mimeType, 'audio/wav');
    expect(head.headers.value('accept-ranges'), 'bytes');
    expect(await head.isEmpty, isTrue);
    expect((await request(url, method: 'POST')).statusCode, 405);
    expect((await request('${url}x')).statusCode, 404);
    expect(reads, isEmpty);
  });

  test('encrypted range seeks fetch only requested bytes', () async {
    final url = await open();
    final end = audio.length - 1;
    for (final (range, first, last) in [
      ('bytes=350000-350012', 350000, 350012),
      ('bytes=0-43', 0, 43),
      ('bytes=-23', end - 22, end),
      ('bytes=${end - 30}-', end - 30, end),
      ('bytes=$end-999999', end, end),
    ]) {
      final response = await request(url, range: range);
      expect(response.statusCode, 206);
      expect(response.headers.value('content-range'),
          'bytes $first-$last/${audio.length}');
      expect(await response.expand((b) => b).toList(),
          audio.sublist(first, last + 1));
      expect(reads.last,
          {'id': manifest['id'], 'offset': first, 'length': last - first + 1});
    }
    expect(reads, hasLength(5));
  });

  test('ordinary GET streams bounded chunks across the authenticated link',
      () async {
    final before = await folder.list().length;
    final response = await request(await open());
    expect(response.statusCode, 200);
    final bytes =
        await response.fold(BytesBuilder(), (buffer, b) => buffer..add(b));
    expect(bytes.takeBytes(), audio);
    expect(reads.take(4).map((r) => r['length']), everyElement(16384));
    expect(reads[4]['length'], 32768);
    expect(
        reads.map((r) => r['length']), everyElement(lessThanOrEqualTo(262144)));
    expect(await folder.list().length, before);
  });

  test('fast sequential reads grow, evict old blocks and retain the header',
      () async {
    const size = 3 * 1024 * 1024;
    final url =
        await client.open(sender, {...manifest, 'size': size}, (args) async {
      reads.add(args);
      return {'data': base64Encode(Uint8List(args['length'] as int))};
    });
    await (await request(url)).drain<void>();
    expect(reads.map((r) => r['length']), contains(256 * 1024));
    reads.clear();
    await (await request(url, range: 'bytes=0-43')).drain<void>();
    expect(reads.map((r) => r['length']), [1]);
    reads.clear();
    await (await request(url, range: 'bytes=100000-100199')).drain<void>();
    expect(reads.map((r) => r['length']), [1, 200]);
    expect(reads.last['offset'], 100000);
  });

  test('decoder reopen and unaligned seeks reuse bytes only after a live check',
      () async {
    final url = await open();
    await (await request(url)).drain<void>();
    reads.clear();
    for (final (start, end) in [(0, 16383), (130007, 200003)]) {
      final response = await request(url, range: 'bytes=$start-$end');
      expect(response.statusCode, 206);
      expect(await response.expand((x) => x).toList(),
          audio.sublist(start, end + 1));
    }
    expect(reads.map((r) => r['length']), [1, 1]);
    host.revokeMissing([]);
    final blocked = await request(url, range: 'bytes=0-4095');
    expect(blocked.statusCode, 502);
    expect(await blocked.isEmpty, isTrue);
  });

  test('an evicted playlist handle reloads without stale bytes', () async {
    final replacement = await File('${folder.path}/other.wav')
        .writeAsBytes(List<int>.filled(audio.length, 7));
    final url = await client.openDeferred(
        sender,
        () => host.publish(receiver, replacement),
        (args) => host.read(receiver, args),
        initial: manifest);
    await (await request(url)).drain<void>();
    host.revokeMissing([]);
    final fresh = await request(url, range: 'bytes=0-63');
    expect(await fresh.expand((x) => x).toList(), List<int>.filled(64, 7));
  });

  test('overlapping decoder requests share a pending block', () async {
    final block = Completer<void>();
    final started = Completer<void>();
    final reopened = Completer<void>();
    var probes = 0;
    var pendingReads = 0;
    final url = await client.open(sender, manifest, (args) async {
      if (args['length'] == 1 && ++probes == 2) reopened.complete();
      if (args['offset'] == 100000) {
        pendingReads++;
        if (!started.isCompleted) started.complete();
        await block.future;
      }
      return host.read(receiver, args);
    });
    await (await request(url, range: 'bytes=0-16383')).drain<void>();
    Future<List<int>> getBlock() async {
      final response = await request(url, range: 'bytes=100000-116383');
      return response.expand((bytes) => bytes).toList();
    }

    final first = getBlock();
    await started.future;
    final second = getBlock();
    await reopened.future;
    await Future<void>.delayed(Duration.zero);
    block.complete();
    for (final bytes in await Future.wait([first, second])) {
      expect(bytes, audio.sublist(100000, 116384));
    }
    expect(pendingReads, 1);
  });

  test('invalid and multi-range requests never reach the host', () async {
    final url = await open();
    for (final range in [
      'bytes=2-1',
      'bytes=0-1,4-5',
      'bytes=-0',
      'bytes=-',
      'bytes=${audio.length}-',
      'items=1-3'
    ]) {
      final result = await request(url, range: range);
      expect(result.statusCode, 416);
      expect(result.headers.value('content-range'), 'bytes */${audio.length}');
      await result.drain<void>();
    }
    expect(reads, isEmpty);
  });

  test('capabilities require the issuing session and exact bounded reads',
      () async {
    final args = {'id': manifest['id'], 'offset': 0, 'length': 10};
    final denied = throwsA(isA<DeviceLinkException>());
    await expectLater(host.read(sender, args), denied);
    for (final bad in [
      {'id': file.path},
      {'offset': -1},
      {'length': 0},
      {'length': 262145},
      {'offset': audio.length - 9},
    ]) {
      await expectLater(host.read(receiver, {...args, ...bad}), denied);
    }
    host.revokeMissing([receiver]);
    expect(base64Decode((await host.read(receiver, args))['data']),
        audio.take(10));
    host.revokeMissing([]);
    await expectLater(host.read(receiver, args), denied);
  });

  test('oldest handles expire and revocation stops new requests', () async {
    final first = await open();
    final args = {'id': manifest['id'], 'offset': 0, 'length': 1};
    late String last;
    for (var i = 0; i < 4; i++) {
      manifest = await host.publish(receiver, file);
      last = await open();
    }
    await expectLater(
        host.read(receiver, args), throwsA(isA<DeviceLinkException>()));
    expect((await request(first)).statusCode, 404);
    client.revokeMissing([sender]);
    expect((await request(last, method: 'HEAD')).statusCode, 200);
    client.revokeMissing([]);
    await expectLater(request(last), throwsA(isA<IOException>()));
    expect(reads, isEmpty);
  });

  test('malformed manifests and short upstream reads fail closed', () async {
    for (final bad in [
      {'size': 0},
      {'extension': '../wav'},
      {'id': 'path'}
    ]) {
      await expectLater(
          client.open(sender, {...manifest, ...bad}, (_) async => {}),
          throwsA(isA<DeviceLinkException>()));
    }
    final url =
        await client.open(sender, manifest, (_) async => {'data': 'AQ=='});
    final response = await request(url, range: 'bytes=0-2');
    expect(response.statusCode, 502);
    expect(await response.isEmpty, isTrue);
  });

  test('revocation interrupts an in-flight read without sending its bytes',
      () async {
    final started = Completer<void>();
    final pending = Completer<Map<String, dynamic>>();
    final url = await client.open(sender, manifest, (_) {
      started.complete();
      return pending.future;
    });
    final result = expectLater(() async {
      final response = await request(url, range: 'bytes=0-2');
      await response.drain<void>();
    }(), throwsA(isA<IOException>()));
    await started.future;
    client.revokeMissing([]);
    pending.complete({'data': 'AQID'});
    await result;
  });

  for (final deferred in [false, true]) {
    test(
        'FFmpeg decodes a seek through the encrypted stream (deferred: $deferred)',
        () async {
      final url = deferred
          ? await client.openDeferred(
              sender,
              () => host.publish(receiver, file),
              (args) => player.call(sender.id, 'stream.read', args))
          : await open();
      final result = await Process.run(
          'ffmpeg',
          [
            '-v',
            'error',
            '-ss',
            '4',
            '-i',
            url,
            '-t',
            '0.1',
            '-f',
            's16le',
            'pipe:1'
          ],
          stdoutEncoding: null);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(
          result.stdout, audio.sublist(44 + 4 * 88200, 44 + 4 * 88200 + 8820));
    }, skip: Platform.environment['CROSSAMP_TEST_FFMPEG'] != '1');
  }
}

// Five seconds of deterministic mono PCM with a standard WAV header.
Uint8List _wave() {
  const size = 5 * 44100 * 2;
  final bytes = Uint8List(size + 44);
  final data = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bytes.setRange(8, 16, 'WAVEfmt '.codeUnits);
  bytes.setRange(36, 40, 'data'.codeUnits);
  data
    ..setUint32(4, size + 36, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 44100, Endian.little)
    ..setUint32(28, 88200, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, size, Endian.little);
  for (var i = 44; i < bytes.length; i++) {
    bytes[i] = i % 251;
  }
  return bytes;
}
