import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:cross_amp/device_link_fixture.dart';
import 'package:cross_amp/services/device_link.dart';
import 'package:cross_amp/services/device_trust_store.dart';
import 'package:cross_amp/services/device_link_player.dart';
import 'package:cross_amp/services/player_controller.dart';

/// This isolated application runs exact production Dart services on Android.
/// AudioBackend and the application/session command-dispatch shell are disclosed
/// stand-ins. They never initialize Rust, request media access, or play audio.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(
      home: Scaffold(
          body: Center(child: Text('CrossAmp isolated device-link proof')))));
  unawaited(_run());
}

Future<void> _run() async {
  final results = <Map<String, dynamic>>[];
  final began = DateTime.now();
  Future<void> proof(String name, Future<void> Function() test) async {
    try {
      await test().timeout(const Duration(seconds: 50));
      results.add({'name': name, 'passed': true});
    } catch (_) {
      results.add({'name': name, 'passed': false});
    }
  }

  await proof('explicit_listener_AEAD_pair_subset_bidirectional_RPC_revoke',
      () async {
    final host = DeviceLink(
        deviceName: 'Android host',
        onRequest: (_, __, ___, guard) async => {'authorized': guard()});
    final client = DeviceLink(
        deviceName: 'Android client',
        onRequest: (_, __, ___, guard) async => {'authorized': guard()});
    try {
      _check(!host.isListening && !client.isListening);
      var rejected = false;
      try {
        await host.start(InternetAddress.anyIPv4);
      } catch (_) {
        rejected = true;
      }
      _check(rejected);
      await host.start(InternetAddress.loopbackIPv4);
      await client.start(InternetAddress.loopbackIPv4);
      final invite = host.createInvitation();
      final future = client
          .connect(invite.code, permissions: {DeviceLinkPermission.control});
      await _until(() => host.pending.isNotEmpty);
      await host.approve(host.pending.single.id,
          permissions: {DeviceLinkPermission.control});
      final peer = await future;
      _check(peer.fingerprint == host.peers.single.fingerprint);
      _check(peer.permissions.length == 1);
      _check((await client.call(peer.id, 'state', {}))['authorized'] == true);
      _check((await host.call(peer.id, 'state', {}))['authorized'] == true);
      rejected = false;
      try {
        await client.call(peer.id, 'media', {});
      } catch (_) {
        rejected = true;
      }
      _check(rejected);
      await host.revoke(peer.id);
      _check(host.peers.isEmpty && client.peers.isEmpty);
      await host.stop();
      _check(!host.isListening && host.invitation == null);
    } finally {
      await host.stop();
      await client.stop();
      host.dispose();
      client.dispose();
    }
  });

  await proof('exact_services_Android_copy_hash_duplicate_ID_and_append_state',
      () async {
    final f = await _Fixture.create();
    try {
      final source = await f.queue(duplicate: true);
      await f.b.importTracks([const TrackItem('existing.wav', 'Existing')],
          mode: SourceAddMode.replaceAndPlay);
      final old = f.b.playback.path;
      await f.transfer();
      _check(f.b.tracks.length == 3 && f.b.playback.path == old);
      _check(f.b.tracks.map((t) => t.queueId).toSet().length == 3);
      final digest = await sha256.bind(source.openRead()).first;
      for (final track in f.b.tracks.skip(1)) {
        _check(track.libraryId == 'android-fixture-library-id');
        _check(track.source.locator != source.path);
        _check(track.source.locator.startsWith(f.receiver.inbox.path));
        _check(
            '${await sha256.bind(File(track.source.locator).openRead()).first}' ==
                '$digest');
      }
      _check(f.b.tracks[1].source.locator != f.b.tracks[2].source.locator);
      final state = await f.sender.link.call(f.peer.id, 'state', {});
      _check(!jsonEncode(state).contains(f.root.path));
    } finally {
      await f.close();
    }
  });

  await proof(
      'playing_handoff_actual_position_seek_before_play_and_source_retained',
      () async {
    final f = await _Fixture.create();
    try {
      await f.queue(duplicate: true);
      await f.ownerA.command('seek', {'ms': 1234});
      final old = f.a.tracks.map((t) => t.path).join('|');
      f.backendB.calls.clear();
      await f.transfer(handoff: true);
      _check(f.a.playback.status == 'paused');
      _check(f.a.tracks.map((t) => t.path).join('|') == old);
      _check(
          f.b.playback.status == 'playing' && f.b.playback.positionMs == 1234);
      _check(f.backendB.calls.indexOf('seek') >= 0);
      _check(
          f.backendB.calls.indexOf('seek') < f.backendB.calls.indexOf('play'));
      _check(f.receiver.offers.single.state == 'done');
      _check(
          f.b.tracks.every((t) => t.libraryId == 'android-fixture-library-id'));
    } finally {
      await f.close();
    }
  });

  await proof('paused_handoff_never_starts_receiver', () async {
    final f = await _Fixture.create();
    try {
      await f.queue();
      await f.ownerA.command('seek', {'ms': 7000});
      await f.ownerA.command('pause', {});
      f.backendB.calls.clear();
      await f.transfer(handoff: true);
      _check(
          f.b.playback.status == 'paused' && f.b.playback.positionMs == 7000);
      _check(!f.backendB.calls.contains('play'));
    } finally {
      await f.close();
    }
  });

  await proof('modeled_local_intent_guard_cancels_transfer_before_publication',
      () async {
    final f = await _Fixture.create();
    try {
      await f.queue();
      final sending = f.sender.send(f.peer, [0]);
      final caught = sending.then((_) => false, onError: (_) => true);
      await _until(() => f.receiver.offers.isNotEmpty);
      final receiving = f.receiver.accept(f.receiver.offers.single);
      await _until(() => f.receiver.offers.single.state == 'receiving');
      // Mirrors the application/session's owner-intent generation, intentionally
      // without importing the entire platform/window/session shell into proof.
      await f.ownerB.command('stop', {});
      await receiving;
      _check(await caught);
      _check(f.receiver.offers.single.state == 'cancelled');
      _check(f.b.tracks.isEmpty && f.b.playback.status == 'stopped');
      _check(!await f.receiver.inbox.exists() ||
          await f.receiver.inbox.list().isEmpty);
    } finally {
      await f.close();
    }
  });

  await proof(
      'revocation_cancels_pending_media_approval_without_queue_mutation',
      () async {
    final f = await _Fixture.create();
    try {
      await f.queue();
      final sending = f.sender.send(f.peer, [0]);
      final caught = sending.then((_) => false, onError: (_) => true);
      await _until(() => f.receiver.offers.isNotEmpty);
      await f.receiver.link.revoke(f.peer.id);
      _check(await caught);
      await f.receiver.accept(f.receiver.offers.single);
      _check(f.b.tracks.isEmpty);
      _check(f.receiver.offers.single.state == 'cancelled');
    } finally {
      await f.close();
    }
  });

  await proof('revocation_invalidates_inflight_Android_RPC_authorization',
      () async {
    final entered = Completer<void>();
    final resume = Completer<void>();
    bool Function()? authorized;
    var mutation = false;
    final host = DeviceLink(
        deviceName: 'Inflight host',
        onRequest: (_, __, ___, guard) async {
          authorized = guard;
          entered.complete();
          await resume.future;
          if (guard()) mutation = true;
          return {};
        });
    final client = DeviceLink(deviceName: 'Inflight client');
    try {
      await host.start(InternetAddress.loopbackIPv4);
      await client.start(InternetAddress.loopbackIPv4);
      final pairing = client.connect(host.createInvitation().code);
      await _until(() => host.pending.isNotEmpty);
      await host.approve(host.pending.single.id);
      final peer = await pairing;
      final call = client.call(peer.id, 'command', {});
      final caught = call.then((_) => false, onError: (_) => true);
      await entered.future;
      _check(authorized!());
      await host.revoke(peer.id);
      _check(!authorized!());
      resume.complete();
      _check(await caught);
      _check(!mutation);
    } finally {
      if (!resume.isCompleted) resume.complete();
      await host.stop();
      await client.stop();
      host.dispose();
      client.dispose();
    }
  });

  await proof('Android_Keystore_reconnect_after_reopen_and_revoke', () async {
    final store = PlatformDeviceTrustStore(Directory.systemTemp);
    final client =
        DeviceLink(deviceName: 'Controller', trustStore: _MemoryStore());
    DeviceLink player() => DeviceLink(
        deviceName: 'Player',
        trustStore: store,
        onRequest: (_, __, ___, guard) async => {'active': guard()});
    var host = player();
    try {
      final ip = InternetAddress.loopbackIPv4;
      await host.start(ip);
      await client.start(ip);
      final pairing = client.connect(host.createInvitation().code,
          permissions: {DeviceLinkPermission.control});
      await _until(() => host.pending.isNotEmpty);
      await host.approve(host.pending.single.id);
      final peer = await pairing;
      await host.remember(peer.id);
      await client.remember(peer.id);
      await client.stop();
      await host.stop();
      host.dispose();
      host = player();
      await host.start(ip);
      _check(host.savedDevices.single['id'] == peer.id && host.peers.isEmpty);
      await client.start(ip);
      await client.reconnect(peer.id);
      final fresh = client.peers.single;
      _check(fresh.id != peer.id && fresh.fingerprint != peer.fingerprint);
      _check((await client.call(fresh.id, 'state', {}))['active'] == true);
      await host.revoke(fresh.id);
      _check(await store.read() == null && client.savedDevices.isEmpty);
    } finally {
      await client.stop();
      await host.clearTrust();
      host.dispose();
      client.dispose();
    }
  });

  final passed =
      Platform.isAndroid && results.every((r) => r['passed'] == true);
  final result = {
    'passed': passed,
    'tests': results.length,
    'checks': results,
    'platform': Platform.operatingSystem,
    'runtime': Platform.version,
    'durationSeconds': DateTime.now().difference(began).inMilliseconds / 1000,
    'scope':
        'Exact production Dart DeviceLink, DeviceLinkPlayer and PlayerController on Android; real HttpServer, AEAD, files, SHA256, queue transfer and handoff handshake. Fake AudioBackend and modeled application owner/intent dispatch. No Rust/JNI audio, production APK, UI, LAN-between-physical-devices or physical-phone claim.',
  };
  await File('${Directory.systemTemp.path}/device-link-proof.json')
      .writeAsString(jsonEncode(result), flush: true);
  // Fixed marker only: do not log invitation keys, queue paths or payloads.
  // ignore: avoid_print
  print('DEVICE_LINK_ANDROID_PROOF ${passed ? 'PASS' : 'FAIL'}');
}

void _check(bool value) {
  if (!value) throw StateError('Proof assertion failed.');
}

Future<void> _until(bool Function() test) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) throw StateError('Proof timed out.');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _MemoryStore implements DeviceTrustStore {
  String? _data;
  @override
  Future<String?> read() async => _data;
  @override
  Future<void> write(String? value) async {
    _data = value;
  }
}

class _Fixture {
  _Fixture(this.root, this.a, this.b, this.backendA, this.backendB, this.ownerA,
      this.ownerB, this.sender, this.receiver, this.peer);
  final Directory root;
  final PlayerController a, b;
  final DeviceProofBackend backendA, backendB;
  final _ProofOwner ownerA, ownerB;
  final DeviceLinkPlayer sender, receiver;
  final DevicePeer peer;

  static Future<_Fixture> create() async {
    final root = await Directory.systemTemp.createTemp('device-link-fixture-');
    final ba = DeviceProofBackend(), bb = DeviceProofBackend();
    final a = PlayerController(
        backend: ba, storage: File('${root.path}/a/queue.json'));
    final b = PlayerController(
        backend: bb, storage: File('${root.path}/b/queue.json'));
    await a.initialize();
    await b.initialize();
    final oa = _ProofOwner(a), ob = _ProofOwner(b);
    final da = DeviceLinkPlayer(
        player: a,
        command: oa.command,
        inbox: Directory('${root.path}/a/inbox'),
        name: 'Android A');
    final db = DeviceLinkPlayer(
        player: b,
        command: ob.command,
        inbox: Directory('${root.path}/b/inbox'),
        name: 'Android B');
    await da.link.start(InternetAddress.loopbackIPv4);
    await db.link.start(InternetAddress.loopbackIPv4);
    final connecting =
        da.link.connect(db.link.createInvitation().code, asController: true);
    await _until(() => db.link.pending.isNotEmpty);
    await db.link.approve(db.link.pending.single.id);
    return _Fixture(root, a, b, ba, bb, oa, ob, da, db, await connecting);
  }

  Future<File> queue({bool duplicate = false}) async {
    final file = File('${root.path}/synthetic.wav');
    await file.writeAsBytes(List.generate(524325, (i) => (i * 17) % 251),
        flush: true);
    final item = TrackItem(file.path, 'Android fixture', 20000,
        'Fixture artist', 'Fixture album', true, 'android-fixture-library-id');
    await a.importTracks([item, if (duplicate) item],
        mode: SourceAddMode.replaceAndPlay);
    return file;
  }

  Future<void> transfer({bool handoff = false}) async {
    final sending = sender.send(peer, List.generate(a.tracks.length, (i) => i),
        handoff: handoff);
    await _until(() => receiver.offers.isNotEmpty);
    _check(receiver.offers.single.state == 'approval');
    await receiver.accept(receiver.offers.single);
    await sending;
  }

  Future<void> close() async {
    ownerA.active = false;
    ownerB.active = false;
    await sender.close();
    await receiver.close();
    sender.dispose();
    receiver.dispose();
    await a.save();
    await b.save();
    a.dispose();
    b.dispose();
  }
}

/// Thin disclosed dispatch stand-in. The called controller methods are exact
/// production code. The full PlayerSession and platform/audio owner are verified
/// separately by the parent integration/native proofs.
class _ProofOwner {
  _ProofOwner(this.player);
  final PlayerController player;
  int intent = 0;
  bool active = true;
  Future<void> command(String operation, Map<String, dynamic> args) async {
    if ({
      'devicePrepare',
      'deviceDepart',
      'play',
      'playPause',
      'pause',
      'stop',
      'next',
      'previous',
      'seek'
    }.contains(operation)) intent++;
    final captured = intent;
    final guard = args['_deviceAccepts'] as bool Function()?;
    bool accepts() => active && captured == intent && guard?.call() != false;
    switch (operation) {
      case 'devicePrepare':
        (args['result'] as Map)['accepts'] = accepts;
      case 'deviceAppend':
        await player.importTracks((args['tracks'] as List).cast<TrackItem>(),
            mode: SourceAddMode.appendKeepState, accepts: accepts);
      case 'deviceDepart':
        (args['result'] as Map)['accepts'] = accepts;
        (args['result'] as Map)['playback'] = await player.departDevice(
            (args['paths'] as List).cast<String>(),
            accepts: accepts);
      case 'deviceResume':
        await player.resumeDevice((args['tracks'] as List).cast<TrackItem>(),
            args['index'] as int, args['ms'] as int, args['status'] as String,
            accepts: accepts);
      case 'play':
        await player.play(accepts: accepts);
      case 'playPause':
        await player.playPause(accepts: accepts);
      case 'pause':
        await player.pause(accepts: accepts);
      case 'stop':
        await player.stop(accepts: accepts);
      case 'seek':
        await player.seek(Duration(milliseconds: args['ms'] as int),
            accepts: accepts);
      case 'volume':
        await player.setVolume((args['value'] as num).toDouble(),
            accepts: accepts);
      case 'next':
        await player.next(accepts: accepts);
      case 'previous':
        await player.previous(accepts: accepts);
      default:
        throw StateError('Unsupported proof command.');
    }
  }
}
