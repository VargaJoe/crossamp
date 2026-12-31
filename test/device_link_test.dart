import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cross_amp/services/device_link.dart';
import 'package:cross_amp/services/device_trust_store.dart';

class _PairStore implements DeviceTrustStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String? data) async {
    value = data;
  }
}

void main() {
  final links = <DeviceLink>[];

  DeviceLink link(String name,
      {DeviceLinkHandler? handler, Duration? timeout}) {
    final value = DeviceLink(
      deviceName: name,
      onRequest: handler,
      requestTimeout: timeout ?? const Duration(seconds: 3),
    );
    links.add(value);
    return value;
  }

  Future<void> startAll(Iterable<DeviceLink> values) async {
    for (final value in values) {
      await value.start(InternetAddress.loopbackIPv4);
    }
  }

  tearDown(() async {
    for (final value in links) {
      await value.stop();
      value.dispose();
    }
    links.clear();
  });

  test(
      'construction never starts a listener and linking requires explicit start',
      () async {
    final value = link('Local');
    expect(value.isListening, isFalse);
    expect(value.listeningAddress, isNull);
    expect(value.listeningPort, isNull);
    expect(value.peers, isEmpty);
    expect(value.createInvitation, throwsA(isA<DeviceLinkException>()));
    await expectLater(
        value.connect('invalid'), throwsA(isA<DeviceLinkException>()));
  });

  test('only selected private numeric IPv4 addresses can listen', () async {
    final value = link('Local');
    for (final address in [
      InternetAddress.anyIPv4,
      InternetAddress.anyIPv6,
      InternetAddress.loopbackIPv6,
      InternetAddress('8.8.8.8'),
      InternetAddress('169.254.1.2'),
    ]) {
      await expectLater(
          value.start(address), throwsA(isA<DeviceLinkException>()));
    }
    expect(DeviceLink.isAllowedAddress(InternetAddress('10.1.2.3')), isTrue);
    expect(DeviceLink.isAllowedAddress(InternetAddress('172.31.2.3')), isTrue);
    expect(DeviceLink.isAllowedAddress(InternetAddress('192.168.1.2')), isTrue);
    expect(DeviceLink.isAllowedAddress(InternetAddress('172.32.2.3')), isFalse);
    await value.start(InternetAddress.loopbackIPv4);
    expect(value.listeningAddress, InternetAddress.loopbackIPv4);
    expect(value.listeningPort, greaterThan(0));
  });

  test('approved pairing binds same fingerprint and supports bidirectional RPC',
      () async {
    final a = link('Kitchen',
        handler: (peer, op, args, allowed) async => {
              'device': 'Kitchen',
              'op': op,
              'authorized': allowed(),
            });
    final b = link('Desk',
        handler: (peer, op, args, allowed) async => {
              'device': 'Desk',
              'value': args['value'],
            });
    await startAll([a, b]);
    final peer = await _pair(a, b);
    expect(a.peers.single.deviceName, 'Desk');
    expect(b.peers.single.deviceName, 'Kitchen');
    expect(peer.fingerprint, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(peer.fingerprint, a.peers.single.fingerprint);
    expect(peer.permissions, DeviceLinkPermission.values.toSet());
    expect(a.invitation, isNull);
    expect(a.pending, isEmpty);
    expect(await b.call(peer.id, 'state', {}), {
      'device': 'Kitchen',
      'op': 'state',
      'authorized': true,
    });
    expect(await a.call(peer.id, 'command', {'value': 42}), {
      'device': 'Desk',
      'value': 42,
    });
  });

  test(
      'owner may accept only a requested subset and permissions apply both ways',
      () async {
    var handled = 0;
    final a = link('A', handler: (_, __, ___, ____) async {
      handled++;
      return {};
    });
    final b = link('B');
    await startAll([a, b]);
    final future = b.connect(a.createInvitation().code, permissions: {
      DeviceLinkPermission.control,
      DeviceLinkPermission.receive,
    });
    await _until(() => a.pending.isNotEmpty);
    expect(a.pending.single.requestedPermissions, {
      DeviceLinkPermission.control,
      DeviceLinkPermission.receive,
    });
    await expectLater(
      a.approve(a.pending.single.id, permissions: {DeviceLinkPermission.share}),
      throwsA(isA<DeviceLinkException>()),
    );
    await a.approve(a.pending.single.id,
        permissions: {DeviceLinkPermission.control});
    final peer = await future;
    expect(peer.permissions, {DeviceLinkPermission.control});
    await b.call(peer.id, 'command', {});
    expect(handled, 1);
    for (final op in ['offer', 'media', 'receive', 'commit', 'arbitrary']) {
      await expectLater(
          b.call(peer.id, op, {}), throwsA(isA<DeviceLinkException>()));
      await expectLater(
          a.call(peer.id, op, {}), throwsA(isA<DeviceLinkException>()));
    }
    expect(handled, 1);
  });

  test('outgoing source matches the explicitly selected callback listener',
      () async {
    final host = link('A');
    final client =
        link('B', handler: (_, __, ___, ____) async => {'callback': true});
    await startAll([host, client]);
    final peer = await _pair(host, client);
    InternetAddress? source;
    await IOOverrides.runZoned(
      () => host.call(peer.id, 'state', {}),
      socketStartConnect: (address, port,
          {sourceAddress, sourcePort = 0}) async {
        source = sourceAddress as InternetAddress?;
        final socket =
            await Socket.connect(address, port, sourceAddress: sourceAddress);
        return ConnectionTask.fromSocket(Future.value(socket), socket.destroy);
      },
    );
    expect(source, host.listeningAddress);
    expect(host.peers.single.address.address, '127.0.0.1');
    expect(host.peers.single.port, client.listeningPort);
    expect(await host.call(peer.id, 'state', {}), {'callback': true});
  });

  test('authenticated bulk RPC does not consume the unauthenticated rate limit',
      () async {
    var count = 0;
    final host = link('A', handler: (_, __, ___, ____) async {
      count++;
      return {};
    });
    await startAll([host]);
    final raw = await _rawPair(host);
    for (var batch = 0; batch < 325; batch++) {
      final requests = <Future<_RawResponse>>[];
      for (var i = 0; i < 4; i++) {
        requests.add(raw.post('rpc', await raw.rpcPacket('media', {})));
      }
      for (final response in await Future.wait(requests)) {
        expect(response.status, HttpStatus.ok);
      }
    }
    expect(count, 1300);
  });

  test('denial consumes invitation and returns a safe error', () async {
    final a = link('A');
    final b = link('B');
    await startAll([a, b]);
    final code = a.createInvitation().code;
    final future = b.connect(code);
    final expectation = expectLater(
      future,
      throwsA(
          isA<DeviceLinkException>().having((e) => e.code, 'code', 'denied')),
    );
    await _until(() => a.pending.isNotEmpty);
    a.deny(a.pending.single.id);
    await expectation;
    expect(a.peers, isEmpty);
    expect(a.invitation, isNull);
    await expectLater(b.connect(code), throwsA(isA<DeviceLinkException>()));
  });

  test('expiry invalidates invitations and pending approvals', () async {
    var now = DateTime.utc(2026, 10, 28);
    final a = DeviceLink(deviceName: 'A', now: () => now);
    final b = DeviceLink(deviceName: 'B', now: () => now);
    links.addAll([a, b]);
    await startAll([a, b]);
    final code = a.createInvitation().code;
    final future = b.connect(code);
    final expectation =
        expectLater(future, throwsA(isA<DeviceLinkException>()));
    await _until(() => a.pending.isNotEmpty);
    final pendingId = a.pending.single.id;
    now = now.add(const Duration(minutes: 3));
    expect(a.invitation, isNull);
    expect(a.pending, isEmpty);
    await expectLater(
        a.approve(pendingId), throwsA(isA<DeviceLinkException>()));
    await expectation;
    await expectLater(b.connect(code), throwsA(isA<DeviceLinkException>()));
  });

  test('wrong invitation key cannot create a pending request or consume code',
      () async {
    final a = link('A');
    final b = link('B');
    await startAll([a, b]);
    final invitation = a.createInvitation();
    final value = _invitation(invitation.code);
    value['key'] = _encode(List.filled(32, 0));
    final wrong = 'crossamp-link:${_encode(utf8.encode(jsonEncode(value)))}';
    await expectLater(b.connect(wrong), throwsA(isA<DeviceLinkException>()));
    expect(a.pending, isEmpty);
    expect(a.invitation, same(invitation));
    await _pair(a, b, code: invitation.code);
  });

  test('rejects DNS/public destinations before making network requests',
      () async {
    final value = link('Local');
    await startAll([value]);
    final template = _invitation(value.createInvitation().code);
    for (final address in [
      'example.com',
      '8.8.8.8',
      '0.0.0.0',
      '::1',
      '2130706433'
    ]) {
      template['address'] = address;
      final code =
          'crossamp-link:${_encode(utf8.encode(jsonEncode(template)))}';
      await expectLater(
          value.connect(code), throwsA(isA<DeviceLinkException>()));
    }
  });

  test(
      'cancelConnect interrupts approval wait and permits later explicit attempts',
      () async {
    final a = link('A');
    final b = link('B');
    await startAll([a, b]);
    final future = b.connect(a.createInvitation().code);
    final expectation = expectLater(
      future,
      throwsA(isA<DeviceLinkException>()
          .having((e) => e.code, 'code', 'cancelled')),
    );
    await _until(() => a.pending.isNotEmpty);
    b.cancelConnect();
    expect(b.isConnecting, isFalse);
    await expectation;
    expect(a.pending, isEmpty);
    expect(a.peers, isEmpty);
    await _pair(a, b);
  });

  test('an undelivered approval cannot be replaced or remembered', () async {
    final store = _PairStore();
    final host = DeviceLink(deviceName: 'Player', trustStore: store);
    links.add(host);
    await startAll([host]);
    final raw = _RawDevice(host, host.createInvitation().code);
    expect(
        (await raw.post('pair', await raw.pairPacket())).status, HttpStatus.ok);
    final peer = await host.approve(host.pending.single.id);
    expect(host.createInvitation, throwsA(isA<DeviceLinkException>()));
    await expectLater(
        host.remember(peer.id), throwsA(isA<DeviceLinkException>()));
    expect(store.value, isNull);
    final poll = await raw
        .seal(raw.proof, raw.attemptId, _randomId(), 'poll-request', {});
    expect((await raw.post('poll', poll)).status, HttpStatus.ok);
    await host.remember(peer.id);
    expect(store.value, isNotNull);
    final cancel = await raw.seal(raw.proof, raw.attemptId, _randomId(),
        'poll-request', {'cancel': true});
    expect((await raw.post('poll', cancel)).status, HttpStatus.ok);
    expect(host.peers, isEmpty);
    expect(host.savedDevices, isEmpty);
    expect(store.value, isNull);
    expect(host.createInvitation, returnsNormally);
  });

  test('proof-authenticated cancellation removes an already approved orphan',
      () async {
    final host = link('A');
    await startAll([host]);
    final raw = await _rawPair(host);
    expect(host.peers, hasLength(1));
    final cancel = await raw.seal(
      raw.proof,
      raw.attemptId,
      _randomId(),
      'poll-request',
      {'cancel': true},
    );
    expect((await raw.post('poll', cancel)).status, HttpStatus.ok);
    expect(host.peers, isEmpty);
    expect(host.pending, isEmpty);
    expect((await raw.post('rpc', await raw.rpcPacket('state', {}))).status,
        HttpStatus.forbidden);
  });

  test('eight peers is a hard listener connection limit', () async {
    final host = link('A');
    await startAll([host]);
    for (var i = 0; i < DeviceLink.maxPeers; i++) {
      await _rawPair(host);
    }
    expect(host.peers, hasLength(DeviceLink.maxPeers));
    expect(host.createInvitation, throwsA(isA<DeviceLinkException>()));
  });

  test(
      'authenticated wire is ciphertext and request replay cannot repeat mutation',
      () async {
    var mutations = 0;
    final host =
        link('HOST PRIVATE NAME', handler: (_, op, args, allowed) async {
      mutations++;
      return {'answer': 'PRIVATE RESPONSE'};
    });
    await startAll([host]);
    final raw = await _rawPair(host);
    final packet =
        await raw.rpcPacket('command', {'secret': 'PRIVATE ARGUMENT'});
    final wire = jsonEncode(packet);
    expect(wire, isNot(contains('PRIVATE ARGUMENT')));
    expect(wire, isNot(contains('command')));
    final first = await raw.post('rpc', packet);
    expect(first.status, HttpStatus.ok);
    expect(jsonEncode(first.value), isNot(contains('PRIVATE RESPONSE')));
    expect(mutations, 1);
    final replay = await raw.post('rpc', packet);
    expect(replay.status, HttpStatus.forbidden);
    expect(mutations, 1);
    final changedId = Map<String, dynamic>.of(packet)
      ..['request'] = _randomId();
    expect((await raw.post('rpc', changedId)).status, HttpStatus.badRequest);
    expect(mutations, 1);
  });

  test('tampered ciphertext and wrong-direction packets fail authentication',
      () async {
    var handled = 0;
    final host = link('A', handler: (_, __, ___, ____) async {
      handled++;
      return {};
    });
    await startAll([host]);
    final raw = await _rawPair(host);
    final packet = await raw.rpcPacket('command', {});
    final body = _decode(packet['body'] as String);
    body[0] ^= 1;
    packet['body'] = _encode(body);
    expect((await raw.post('rpc', packet)).status, HttpStatus.badRequest);
    final reflected = await raw.rpcPacket('command', {}, direction: 'host');
    expect((await raw.post('rpc', reflected)).status, HttpStatus.badRequest);
    expect(handled, 0);
  });

  test(
      'receiver enforces permissions even when a peer bypasses outgoing checks',
      () async {
    var handled = 0;
    final host = link('A', handler: (_, __, ___, ____) async {
      handled++;
      return {};
    });
    await startAll([host]);
    final raw =
        await _rawPair(host, permissions: {DeviceLinkPermission.control});
    final packet = await raw.rpcPacket('media', {'path': 'PRIVATE PATH'});
    final response = await raw.post('rpc', packet);
    expect(response.status, HttpStatus.ok);
    final value =
        await raw.openRpc(response.value!, packet['request'] as String);
    expect(value, {'ok': false, 'error': 'permission'});
    expect(handled, 0);
  });

  test(
      'untrusted advertised address is ignored; only actual remote IP and port used',
      () async {
    final host = link('A');
    await startAll([host]);
    await _rawPair(host, advertisedAddress: '8.8.8.8');
    expect(host.peers.single.address, InternetAddress.loopbackIPv4);
    expect(host.peers.single.port, 43210);
  });

  test(
      'pair invitation replay cannot create another approval or overwrite first',
      () async {
    final host = link('A');
    await startAll([host]);
    final raw = _RawDevice(host, host.createInvitation().code);
    final packet = await raw.pairPacket();
    expect((await raw.post('pair', packet)).status, HttpStatus.ok);
    final pending = host.pending.single;
    expect((await raw.post('pair', packet)).status, HttpStatus.forbidden);
    expect(host.pending.single, same(pending));
    expect(host.createInvitation, throwsA(isA<DeviceLinkException>()));
  });

  test(
      'revocation invalidates in-flight authorization before a delayed mutation',
      () async {
    final entered = Completer<void>();
    final resume = Completer<void>();
    var mutated = false;
    bool Function()? stillAuthorized;
    final a = link('A', handler: (_, __, ___, allowed) async {
      stillAuthorized = allowed;
      entered.complete();
      await resume.future;
      if (allowed()) mutated = true;
      return {};
    });
    final b = link('B');
    await startAll([a, b]);
    final peer = await _pair(a, b);
    final future = b.call(peer.id, 'command', {});
    final expectation =
        expectLater(future, throwsA(isA<DeviceLinkException>()));
    await entered.future;
    expect(stillAuthorized!(), isTrue);
    await a.revoke(peer.id);
    expect(stillAuthorized!(), isFalse);
    expect(a.peers, isEmpty);
    expect(b.peers, isEmpty);
    resume.complete();
    await expectation;
    expect(mutated, isFalse);
    await expectLater(
        b.call(peer.id, 'state', {}), throwsA(isA<DeviceLinkException>()));
  });

  test(
      'stop closes listener, forgets sessions and invalidates handler authorization',
      () async {
    final entered = Completer<void>();
    final resume = Completer<void>();
    bool Function()? authorized;
    final a = link('A', handler: (_, __, ___, allowed) async {
      authorized = allowed;
      entered.complete();
      await resume.future;
      return {};
    });
    final b = link('B');
    await startAll([a, b]);
    final peer = await _pair(a, b);
    final oldPort = a.listeningPort!;
    final call = b.call(peer.id, 'command', {});
    final expectation = expectLater(call, throwsA(isA<DeviceLinkException>()));
    await entered.future;
    await a.stop();
    expect(authorized!(), isFalse);
    expect(a.isListening, isFalse);
    expect(a.peers, isEmpty);
    expect(a.pending, isEmpty);
    expect(a.invitation, isNull);
    resume.complete();
    await expectation;
    final rebound =
        await HttpServer.bind(InternetAddress.loopbackIPv4, oldPort);
    await rebound.close(force: true);
    await a.start(InternetAddress.loopbackIPv4);
    await expectLater(
        a.call(peer.id, 'state', {}), throwsA(isA<DeviceLinkException>()));
  });

  test('mutating timeout is never retried and late handlers lose authorization',
      () async {
    var attempts = 0;
    bool Function()? allowed;
    final resume = Completer<void>();
    final a = link('A', timeout: const Duration(milliseconds: 120),
        handler: (_, __, ___, check) async {
      attempts++;
      allowed = check;
      await resume.future;
      return {};
    });
    final b = link('B', timeout: const Duration(milliseconds: 200));
    await startAll([a, b]);
    final peer = await _pair(a, b);
    await expectLater(
        b.call(peer.id, 'command', {}), throwsA(isA<DeviceLinkException>()));
    expect(attempts, 1);
    expect(allowed!(), isFalse);
    resume.complete();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(attempts, 1);
  });

  test('revoking while an outgoing packet encrypts prevents its dispatch',
      () async {
    var mutations = 0;
    final a = link('A', handler: (_, __, ___, ____) async {
      mutations++;
      return {};
    });
    final b = link('B');
    await startAll([a, b]);
    final peer = await _pair(a, b);
    final pending = b.call(peer.id, 'command', {});
    final caught = expectLater(pending, throwsA(isA<DeviceLinkException>()));
    await b.revoke(peer.id);
    await caught;
    expect(mutations, 0);
    expect(a.peers, isEmpty);
  });

  test('handler errors never disclose private exception messages', () async {
    final a = link('A', handler: (_, __, ___, ____) async {
      throw StateError('C:/PRIVATE/KEYS secret-token');
    });
    final b = link('B');
    await startAll([a, b]);
    final peer = await _pair(a, b);
    await expectLater(
      b.call(peer.id, 'command', {}),
      throwsA(isA<DeviceLinkException>().having(
          (e) => e.message, 'safe error', 'The remote request failed.')),
    );
  });

  test('body bounds reject oversized requests and allow 256 KiB chunks',
      () async {
    final a = link('A',
        handler: (_, __, args, ____) async =>
            {'length': (args['chunk'] as String).length});
    final b = link('B');
    await startAll([a, b]);
    final peer = await _pair(a, b);
    final chunk = base64Encode(List.filled(256 * 1024, 4));
    expect(await b.call(peer.id, 'receive', {'chunk': chunk}),
        {'length': chunk.length});
    await expectLater(
      b.call(peer.id, 'receive', {'chunk': 'x' * DeviceLink.maxBodyBytes}),
      throwsA(
          isA<DeviceLinkException>().having((e) => e.code, 'code', 'bounds')),
    );
    final client = HttpClient();
    try {
      final request = await client.postUrl(
          Uri.parse('http://127.0.0.1:${a.listeningPort}/crossamp/link/rpc'));
      request.contentLength = DeviceLink.maxBodyBytes + 1;
      request.add(List.filled(DeviceLink.maxBodyBytes + 1, 0));
      final response = await request.close();
      expect(response.statusCode, HttpStatus.badRequest);
      await response.drain<void>();
    } finally {
      client.close(force: true);
    }
  });

  test('per-peer in-flight bound prevents additional handler executions',
      () async {
    final resume = Completer<void>();
    var entered = 0;
    final host = link('A', handler: (_, __, ___, ____) async {
      entered++;
      await resume.future;
      return {};
    });
    await startAll([host]);
    final raw = await _rawPair(host);
    final calls = <Future<_RawResponse>>[];
    for (var i = 0; i < 4; i++) {
      calls.add(raw.post('rpc', await raw.rpcPacket('command', {})));
    }
    await _until(() => entered == 4);
    final extra = await raw.post('rpc', await raw.rpcPacket('command', {}));
    expect(extra.status, HttpStatus.forbidden);
    expect(entered, 4);
    resume.complete();
    for (final future in calls) {
      expect((await future).status, HttpStatus.ok);
    }
  });
}

Future<DevicePeer> _pair(DeviceLink host, DeviceLink client,
    {String? code}) async {
  final future = client.connect(code ?? host.createInvitation().code);
  await _until(() => host.pending.isNotEmpty);
  await host.approve(host.pending.single.id);
  return future;
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for the device protocol.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
List<int> _decode(String value) => base64Url.decode(base64Url.normalize(value));
Map<String, dynamic> _invitation(String code) =>
    jsonDecode(utf8.decode(_decode(code.substring('crossamp-link:'.length))))
        as Map<String, dynamic>;
final _random = Random.secure();
List<int> _randomBytes(int count) =>
    List.generate(count, (_) => _random.nextInt(256));
String _randomId() => _encode(_randomBytes(16));

Future<_RawDevice> _rawPair(
  DeviceLink host, {
  Set<DeviceLinkPermission> permissions = const {
    DeviceLinkPermission.control,
    DeviceLinkPermission.receive,
    DeviceLinkPermission.share
  },
  String? advertisedAddress,
}) async {
  final raw = _RawDevice(host, host.createInvitation().code);
  final packet = await raw.pairPacket(
      permissions: permissions, advertisedAddress: advertisedAddress);
  expect((await raw.post('pair', packet)).status, HttpStatus.ok);
  await host.approve(host.pending.single.id, permissions: permissions);
  final pollId = _randomId();
  final poll =
      await raw.seal(raw.proof, raw.attemptId, pollId, 'poll-request', {});
  final response = await raw.post('poll', poll);
  final value = await raw.open(
      raw.proof, response.value!, raw.attemptId, pollId, 'poll-response');
  raw.sessionId = value['session'] as String;
  raw.key = SecretKey(_decode(value['key'] as String));
  return raw;
}

/// A protocol-speaking peer lets tests attack receiver checks independently of
/// the safe public client's outgoing checks. It never opens arbitrary paths.
class _RawDevice {
  _RawDevice(this.host, String code) : invitation = _invitation(code);
  final DeviceLink host;
  final Map<String, dynamic> invitation;
  final String attemptId = _randomId();
  final List<int> proofBytes = _randomBytes(32);
  late final SecretKey proof = SecretKey(proofBytes);
  final Cipher cipher = Chacha20.poly1305Aead();
  late String sessionId;
  late SecretKey key;

  Future<Map<String, dynamic>> pairPacket({
    Set<DeviceLinkPermission> permissions = const {
      DeviceLinkPermission.control
    },
    String? advertisedAddress,
  }) =>
      seal(
        SecretKey(_decode(invitation['key'] as String)),
        invitation['id'] as String,
        _randomId(),
        'pair-request',
        {
          'attempt': attemptId,
          'proof': _encode(proofBytes),
          'device': 'Raw peer',
          'port': 43210,
          'address': advertisedAddress,
          'permissions': permissions.map((p) => p.name).toList(),
        },
      );

  Future<Map<String, dynamic>> rpcPacket(String op, Map<String, dynamic> args,
          {String direction = 'client'}) =>
      seal(key, sessionId, _randomId(), 'rpc-request-$direction',
          {'op': op, 'args': args});

  Future<Map<String, dynamic>> openRpc(
          Map<String, dynamic> packet, String requestId) =>
      open(key, packet, sessionId, requestId, 'rpc-response-client');

  Future<Map<String, dynamic>> seal(SecretKey key, String id, String requestId,
      String purpose, Map<String, dynamic> value) async {
    final box = await cipher.encrypt(
      utf8.encode(jsonEncode(value)),
      secretKey: key,
      nonce: _randomBytes(12),
      aad: _aad(id, requestId, purpose),
    );
    return {
      'v': 1,
      'id': id,
      'request': requestId,
      'nonce': _encode(box.nonce),
      'body': _encode(box.cipherText),
      'mac': _encode(box.mac.bytes),
    };
  }

  Future<Map<String, dynamic>> open(SecretKey key, Map<String, dynamic> packet,
      String id, String requestId, String purpose) async {
    final plaintext = await cipher.decrypt(
      SecretBox(_decode(packet['body'] as String),
          nonce: _decode(packet['nonce'] as String),
          mac: Mac(_decode(packet['mac'] as String))),
      secretKey: key,
      aad: _aad(id, requestId, purpose),
    );
    return jsonDecode(utf8.decode(plaintext)) as Map<String, dynamic>;
  }

  List<int> _aad(String id, String requestId, String purpose) => utf8
      .encode('crossamp-device-link-v1\u0000$purpose\u0000$id\u0000$requestId');

  Future<_RawResponse> post(
      String endpoint, Map<String, dynamic> packet) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.postUrl(Uri.parse(
          'http://127.0.0.1:${host.listeningPort}/crossamp/link/$endpoint'));
      request
        ..followRedirects = false
        ..persistentConnection = false;
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(packet));
      final response = await request.close();
      final body = await utf8.decodeStream(response);
      return _RawResponse(response.statusCode,
          body.isEmpty ? null : jsonDecode(body) as Map<String, dynamic>);
    } finally {
      client.close(force: true);
    }
  }
}

class _RawResponse {
  _RawResponse(this.status, this.value);
  final int status;
  final Map<String, dynamic>? value;
}
