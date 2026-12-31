import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/device_link.dart';
import 'package:cross_amp/services/device_link_feature.dart';
import 'package:cross_amp/services/device_link_player.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

class _DelayedTimeline extends FakeAudioBackend {
  int? probes;
  bool failProbe = false;

  @override
  Future<Playback> load(String path) async {
    final loaded = await super.load(path);
    if (probes == null || !path.contains('/device-stream/')) return loaded;
    return update(durationMs: 0);
  }

  @override
  Future<Playback> snapshot() async {
    if (state.path.contains('/device-stream/') && probes != null) {
      if (failProbe) return update(status: 'ended');
      if (probes == 0) return update(durationMs: 30000);
      probes = probes! - 1;
    }
    return super.snapshot();
  }
}

Future<void> _until(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 12));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) throw StateError('Timed out.');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory root;
  late PlayerController a, b;
  late PlayerSession sa, sb;
  late DeviceLinkPlayer da, db;
  late DeviceLinkFeatureHost ha, hb;
  late DeviceLinkFeature fa, fb;
  final requests = <String>[];

  DeviceLinkFeature mirror(DeviceLinkFeatureHost host) => DeviceLinkFeature(
      refreshInterval: const Duration(milliseconds: 20),
      request: (operation, arguments) async {
        requests.add(operation);
        // Match an engine RPC boundary: objects and private owner state cannot
        // cross it, and both request and response must survive JSON encoding.
        return Map<String, dynamic>.from(jsonDecode(jsonEncode(
            await host.handle(
                operation,
                Map<String, dynamic>.from(
                    jsonDecode(jsonEncode(arguments)) as Map)))) as Map);
      });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('crossamp-device-feature-');
    a = PlayerController(
        backend: FakeAudioBackend(),
        storage: File('${root.path}/a/queue.json'));
    b = PlayerController(
        backend: _DelayedTimeline(),
        storage: File('${root.path}/b/queue.json'));
    await a.initialize();
    await b.initialize();
    sa = PlayerSession(kind: 'main', rootId: '', window: null, owner: a);
    sb = PlayerSession(kind: 'main', rootId: '', window: null, owner: b);
    da = sa.ensureDeviceLink();
    db = sb.ensureDeviceLink();
    ha = DeviceLinkFeatureHost(da);
    hb = DeviceLinkFeatureHost(db);
    fa = mirror(ha);
    fb = mirror(hb);
    requests.clear();
  });

  tearDown(() async {
    fa.dispose();
    fb.dispose();
    ha.dispose();
    hb.dispose();
    await da.close();
    await db.close();
    sa.dispose();
    sb.dispose();
    await a.save();
    await b.save();
    a.dispose();
    b.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await root.delete(recursive: true);
  });

  Future<void> pair(
      {bool asController = false, Set<DeviceLinkPermission>? grants}) async {
    await fa.start(InternetAddress.loopbackIPv4);
    await fb.start(InternetAddress.loopbackIPv4, outboundOnly: true);
    await fb.createInvitation();
    final connecting = fa.connect(fb.invitation!.code,
        asController: asController,
        permissions: grants ?? DeviceLinkPermission.values.toSet());
    await _until(() => da.link.message.contains('Waiting for the PC'));
    await fb.dialPhone('127.0.0.1:${fa.listeningPort}');
    await _until(() => fb.pending.isNotEmpty);
    expect(fb.pending.single.localController, !asController);
    await fb.approve(fb.pending.single.id,
        permissions: grants ?? DeviceLinkPermission.values.toSet());
    await connecting;
    await _until(() => fa.peers.isNotEmpty && fb.peers.isNotEmpty);
    expect(fa.peers.single.fingerprint, fb.peers.single.fingerprint);
  }

  Future<File> queue() async {
    final file = await File('${root.path}/chosen.wav')
        .writeAsBytes(List.generate(150000, (i) => i % 251));
    await a.importTracks(
        [TrackItem(file.path, 'Selected', 120000, 'Artist', 'Album')],
        mode: SourceAddMode.replaceAndPlay);
    await fa.refresh();
    return file;
  }

  test('remote queue edits target a specific occurrence and revision',
      () async {
    await pair(grants: {DeviceLinkPermission.control});
    final file = await queue();
    await a.importTracks(
        [for (var i = 1; i < 205; i++) TrackItem(file.path, 'Entry $i')],
        mode: SourceAddMode.appendKeepState);
    final peer = fb.peers.single;
    final page = await fb.queuePage(peer, 200);
    expect(page['total'], 205);
    expect(page['items'], hasLength(5));
    expect(jsonEncode(page), isNot(contains(file.path)));
    final playing = a.tracks.first.path;
    final row = a.tracks.last.path;
    await fb.editQueue(peer, page['revision'], 204, to: 0);
    expect(a.tracks.first.path, row);
    expect(a.tracks[a.currentIndex].path, playing);
    expect(a.playback.status, 'playing');
    expect(b.tracks, isEmpty);
    expect(sb.controlling, isFalse);
    await expectLater(
        fb.editQueue(peer, page['revision'], 0), throwsStateError);
    expect(a.tracks, hasLength(205));
    final changed = await fb.queuePage(peer, 0);
    expect(changed['items'], hasLength(40));
    await fb.editQueue(peer, changed['revision'], 0);
    expect(a.tracks, hasLength(204));
    expect(a.tracks.first.path, playing);
    expect(a.playback.status, 'playing');
    await expectLater(
        fa.queuePage(fa.peers.single, 0), throwsA(isA<DeviceLinkException>()));
    await expectLater(fb.enqueue(peer, 'unknown'), throwsStateError);
    expect(a.tracks, hasLength(204));
  });

  test('concurrent queue edits cannot act on shifted rows', () async {
    await pair();
    final file = await queue();
    await a.importTracks(
        [TrackItem(file.path, 'Second'), TrackItem(file.path, 'Third')],
        mode: SourceAddMode.appendKeepState);
    final peer = fb.peers.single;
    final page = await fb.queuePage(peer, 0);
    final edits = await Future.wait([
      for (final index in [1, 2])
        fb
            .editQueue(peer, page['revision'], index, to: 0)
            .then((_) => true, onError: (Object _) => false)
    ]);
    expect(edits.where((ok) => ok), hasLength(1));
    expect(a.tracks, hasLength(3));
    expect(a.tracks[1].title, 'Selected');
  });

  test('shared playlist streams lazily beyond the handle limit and replays',
      () async {
    await pair(grants: {DeviceLinkPermission.share});
    final files = [
      for (var i = 0; i < 6; i++)
        await File('${root.path}/$i.wav').writeAsBytes(List.filled(4096, i))
    ];
    await a.importTracks([
      for (var i = 0; i < files.length; ++i)
        TrackItem(files[i].path, 'Track $i', 120000, 'Artist', 'Album')
    ], mode: SourceAddMode.replaceAndPlay);
    await b.importTracks([TrackItem(files.first.path, 'Local')],
        mode: SourceAddMode.appendKeepState);
    final peer = fb.peers.single;
    await expectLater(
        fb.queuePage(peer, 0), throwsA(isA<DeviceLinkException>()));
    await fa.shareMusic(fa.peers.single, true);
    final page = await fb.browse(peer, 'queue', 'Album', 0);
    final ids =
        (page['items'] as List).map((item) => item['id'] as String).toList();
    final opened = <String>[];
    final handler = da.link.onRequest!;
    da.link.onRequest = (peer, op, args, accepts) {
      if (op == 'stream') opened.add(args['id'] as String);
      return handler(peer, op, args, accepts);
    };
    await fb.listenSelection(peer, ids.reversed.toList());
    expect(opened, [ids.last]);
    expect(a.playback.status, 'playing');
    expect(b.playback.status, 'playing');
    expect(b.currentIndex, 1);
    expect(b.tracks.first.title, 'Local');
    expect(b.tracks[1].title, 'Track 5');
    expect((b.backend as FakeAudioBackend).queued, b.tracks.map((t) => t.path));
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    Future<HttpClientResponse> read(int index) async {
      final req = await client.getUrl(Uri.parse(b.tracks[index].locator));
      req.headers.set('Range', 'bytes=120-122');
      return req.close();
    }

    for (final index in [1, 2, 3, 4, 5, 6, 1]) {
      final response = await read(index);
      expect(response.statusCode, 206);
      expect(
          await response.expand((x) => x).toList(), List.filled(3, 6 - index));
    }
    expect(opened, [...ids.reversed, ids.last]);
    await b.save();
    expect(await b.storage.readAsString(), isNot(contains('device-stream')));
    expect(await db.inbox.exists(), isFalse);
    await fa.shareMusic(fa.peers.single, false);
    final revoked = await read(2);
    expect(revoked.statusCode, 502);
    await revoked.drain<void>();
    await expectLater(fb.listenSelection(peer, ids), throwsStateError);
    expect(b.tracks, hasLength(7));
  });

  test('local player and remote main controls share a single playback state',
      () async {
    await pair();
    await queue();
    await fb.remote(fb.peers.single);
    expect(sa.controlling, isFalse);
    expect(sb.controlling, isTrue);
    expect(sb.playback.status, 'playing');

    await sa.command('pause');
    expect(a.playback.status, 'paused');
    await _until(() => sb.playback.status == 'paused');
    await sb.command('play');
    expect(a.playback.status, 'playing');

    await sa.command('seek', {'ms': 8720});
    await _until(() => sb.playback.positionMs == 8720);
    await sb.command('volume', {'value': 0.35});
    expect(a.playback.volume, closeTo(0.35, 0.001));
    await sa.command('stop');
    expect(a.playback.status, 'stopped');
    await _until(() => sb.playback.status == 'stopped');
    expect(b.tracks, isEmpty);
    expect(b.playback.status, 'stopped');
  });

  test('the joining device can control the inviter without reciprocal access',
      () async {
    await pair(asController: true);
    final file = await queue();
    await b.importTracks(
        [TrackItem(file.path, 'First'), TrackItem(file.path, 'Second')],
        mode: SourceAddMode.replaceAndPlay);
    await fa.remote(fa.peers.single);
    expect(sa.controlling, isTrue);
    expect(a.playback.status, 'paused');
    expect(sa.tracks.first.title, 'First');
    expect(sa.tracks.first.path, isNot(contains(root.path)));
    await sa.command('playIndex', {'index': 1});
    expect(b.currentIndex, 1);
    await sa.command('eq', {'band': 3, 'gain': 4.5});
    expect(b.bands[3], 4.5);
    expect(a.bands[3], 0);
    await sa.command('repeat');
    expect(b.repeat, isTrue);
    await expectLater(fb.remote(fb.peers.single), throwsStateError);
    await expectLater(
        db.link.call(db.link.peers.single.id, 'command', {'op': 'play'}),
        throwsA(isA<DeviceLinkException>()));
    await sa.command('returnLocal');
    expect(sa.controlling, isFalse);
    expect(sa.tracks.single.title, 'Selected');
    expect(a.playback.status, 'paused');
  });

  test(
      'browse is opt-in and streaming serves only selected ranges without saving a URL',
      () async {
    await pair();
    final source = await queue();
    final peer = fb.peers.single;
    await expectLater(
        fb.browse(peer, 'queue', '', 0), throwsA(isA<DeviceLinkException>()));
    await fa.shareMusic(fa.peers.single, true);
    final page = await fb.browse(peer, 'queue', 'art', 0);
    expect(page['total'], 1);
    final id = page['items'].single['id'] as String;
    expect(jsonEncode(page), isNot(contains('chosen.wav')));
    await fb.enqueue(peer, id);
    expect(a.tracks.length, 2);
    await fb.listen(peer, id: id);
    expect(a.playback.status, 'playing');
    expect(b.playback.status, 'playing');
    expect(b.tracks.single.source.isDeviceStream, isTrue);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse(b.tracks.single.locator));
    request.headers.set('Range', 'bytes=2048-4095');
    final response = await request.close();
    expect(response.statusCode, 206);
    expect(await response.expand((x) => x).toList(),
        (await source.readAsBytes()).sublist(2048, 4096));
    await b.save();
    expect(await b.storage.readAsString(), isNot(contains('device-stream')));
    expect(await db.inbox.exists(), isFalse);
    await fa.shareMusic(fa.peers.single, false);
    await expectLater(
        fb.browse(peer, 'queue', '', 0), throwsA(isA<DeviceLinkException>()));
    await fa.shareMusic(fa.peers.single, true);
    await expectLater(fb.listen(peer, id: id), throwsStateError);
  });

  test(
      'online continuation switches to local player at the confirmed source position',
      () async {
    await pair();
    await queue();
    await sa.command('seek', {'ms': 4210});
    await fa.shareMusic(fa.peers.single, true);
    await fb.remote(fb.peers.single);
    await fb.listen(fb.peers.single);
    expect(a.playback.status, 'paused');
    expect(sb.controlling, isFalse);
    expect(b.playback.status, 'playing');
    expect(b.playback.positionMs, 4210);
    expect(b.tracks.single.source.isDeviceStream, isTrue);
    expect(await db.inbox.exists(), isFalse);
  });

  test(
      'waits for Android stream duration before playing from the captured position',
      () async {
    await pair();
    await queue();
    await sa.command('seek', {'ms': 8594});
    await fa.shareMusic(fa.peers.single, true);
    final backend = b.backend as _DelayedTimeline;
    backend.probes = 2;
    backend.calls.clear();
    await fb.listen(fb.peers.single);
    expect(a.playback.status, 'paused');
    expect(b.playback.positionMs, 8594);
    expect(backend.calls.where((op) => op.startsWith('seek:') || op == 'play'),
        ['seek:8594', 'play']);
  });

  test('an unavailable stream timeline must not silently restart at zero',
      () async {
    await pair();
    await queue();
    await sa.command('seek', {'ms': 5000});
    await fa.shareMusic(fa.peers.single, true);
    final backend = b.backend as _DelayedTimeline;
    backend.probes = 1;
    backend.failProbe = true;
    backend.calls.clear();
    await expectLater(fb.listen(fb.peers.single), throwsStateError);
    expect(backend.calls, isNot(contains('play')));
    expect(b.error, contains('Cannot resume'));
  });

  test('local stop cancels a pending continuation before it can seek or play',
      () async {
    await pair();
    await queue();
    await sa.command('seek', {'ms': 5100});
    await fa.shareMusic(fa.peers.single, true);
    final backend = b.backend as _DelayedTimeline;
    backend.probes = 500;
    backend.calls.clear();
    final listening = expectLater(fb.listen(fb.peers.single), throwsStateError);
    await _until(() => backend.probes! < 500);
    await sb.command('stop');
    await listening;
    expect(backend.calls, isNot(contains('seek:5100')));
    expect(backend.calls, isNot(contains('play')));
    expect(b.playback.status, 'stopped');
  });

  test('the offline workflow reuses verified files for a prepared handoff',
      () async {
    await pair();
    await queue();
    final peer = fa.peers.single;
    final sync = fa.send(peer, current: true, sync: true);
    await _until(() => fb.offers.any((o) => o.sync));
    await fb.accept(fb.offers.firstWhere((o) => o.sync));
    await sync;
    await sa.command('seek', {'ms': 6300});
    final handoff = fa.send(peer, current: true, prepared: true);
    await _until(() => fb.offers.any((o) => o.handoff));
    await fb.accept(fb.offers.firstWhere((o) => o.handoff));
    await handoff;
    expect(da.sentBytes, 0);
    expect(b.playback.positionMs, 6300);
    await fb.close();
    expect(await File(b.tracks.single.locator).exists(), isTrue);
  });

  test('a large list keeps the current row and fresh opaque selection',
      () async {
    await pair();
    final file = await queue();
    await a.importTracks(
        List.generate(255, (i) => TrackItem(file.path, 'Track $i')),
        mode: SourceAddMode.replaceAndPlay);
    await a.playIndex(230);
    await fb.remote(fb.peers.single);
    expect(sb.tracks, hasLength(200));
    expect(sb.currentTrack?.title, 'Track 230');
    await sb.command('playIndex', {'index': 199});
    expect(a.currentIndex, 254);
    await fb.revoke(fb.peers.single.id);
    expect(sb.controlling, isFalse);
  });

  test(
      'JSON mirrors pair over a duplex channel and control the existing audio owner',
      () async {
    await fa.refresh();
    expect(da.link.isListening, isFalse);
    expect(db.link.isListening, isFalse);
    await pair();
    await queue();
    await fb.remote(fb.peers.single);
    expect(sb.tracks.single.title, 'Selected');
    await sb.command('volume', {'value': 0.37});
    expect(a.playback.volume, closeTo(0.37, 0.001));
    await sb.command('stop');
    expect(a.playback.status, 'stopped');
    final snapshot = jsonEncode(await hb.handle('snapshot', {}));
    expect(snapshot, isNot(contains(root.path.replaceAll('\\', '\\\\'))));
    expect(snapshot, isNot(contains('"cap"')));
    await fb.revoke(fb.peers.single.id);
    await _until(() => da.link.peers.isEmpty && db.link.peers.isEmpty);
    expect(requests, containsAll(['connect', 'approve', 'remote', 'revoke']));
  });

  test(
      'queue transfer and handoff work through JSON mirrors without file capabilities',
      () async {
    await pair();
    final source = await queue();
    final sending = fa.send(fa.peers.single);
    await _until(() => fb.offers.isNotEmpty);
    final snapshot = jsonEncode(await hb.handle('snapshot', {}));
    expect(snapshot, isNot(contains('"cap"')));
    expect(snapshot, isNot(contains('"sha256"')));
    expect(fb.offers.single.entries.single.keys, ['title']);
    await fb.accept(fb.offers.single);
    await sending;
    expect(await File(b.tracks.single.source.locator).readAsBytes(),
        await source.readAsBytes());
    expect(b.playback.status, isNot('playing'));

    await sa.command('seek', {'ms': 12345});
    final handoff = fa.send(fa.peers.single, handoff: true);
    await _until(() => fb.offers.any((offer) => offer.handoff));
    await fb.accept(fb.offers.firstWhere((offer) => offer.handoff));
    await handoff;
    expect(a.playback.status, 'paused');
    expect(b.playback.status, 'playing');
    expect(b.playback.positionMs, 12345);
    expect(b.tracks, hasLength(1));
  });

  test(
      'pairing cancellation and transfer rejection remain available during owner jobs',
      () async {
    await fa.start(InternetAddress.loopbackIPv4);
    await fb.start(InternetAddress.loopbackIPv4);
    await fb.createInvitation();
    final connecting = fa.connect(fb.invitation!.code,
        permissions: DeviceLinkPermission.values.toSet());
    final rejected = expectLater(connecting, throwsStateError);
    await _until(() => fb.pending.isNotEmpty);
    await fa.cancelConnect();
    await rejected;
    expect(da.link.isConnecting, isFalse);
    // Recreate a pair after cancellation to prove the existing owner is reusable.
    if (db.link.pending.isNotEmpty) await fb.deny(db.link.pending.single.id);
    await fb.createInvitation();
    final reconnecting = fa.connect(fb.invitation!.code,
        permissions: DeviceLinkPermission.values.toSet());
    await _until(() => fb.pending.isNotEmpty);
    await fb.approve(fb.pending.single.id,
        permissions: DeviceLinkPermission.values.toSet());
    await reconnecting;
    await _until(() => fa.peers.isNotEmpty);
    await queue();
    final sending = fa.send(fa.peers.single);
    final declined = expectLater(sending, throwsStateError);
    await _until(() => fb.offers.isNotEmpty);
    await fb.reject(fb.offers.single);
    await declined;
    expect(b.tracks, isEmpty);
    expect(da.sending, isFalse);
  });

  test('owner rejects unrelated commands and unsafe addresses', () async {
    await expectLater(
        ha.handle('command', {'op': 'addFolder'}), throwsFormatException);
    await expectLater(
        ha.handle('start', {'address': '0.0.0.0'}), throwsFormatException);
    await expectLater(
        ha.handle('start', {'address': '8.8.8.8'}), throwsFormatException);
    await expectLater(
        ha.handle('start', {'address': '127.0.0.1', 'outboundOnly': 'false'}),
        throwsFormatException);
    await expectLater(
        ha.handle('dialPhone', {'endpoint': 42}), throwsFormatException);
    expect(da.link.isListening, isFalse);
  });

  test('JSON mirrors preserve outgoing-only mode and dispatch manual dialing',
      () async {
    await fa.start(InternetAddress.loopbackIPv4, outboundOnly: true);
    expect(fa.outboundOnly, isTrue);
    expect(fa.listeningPort, 0);
    await fa.createInvitation();
    expect(fa.invitation, isNotNull);
    await expectLater(fa.dialPhone('not-an-endpoint'), throwsStateError);
    expect(requests, contains('dialPhone'));
    expect(fa.invitation, isNotNull);
    await fa.close();
    await fa.start(InternetAddress.loopbackIPv4, outboundOnly: false);
    expect(fa.outboundOnly, isFalse);
    expect(fa.listeningPort, greaterThan(0));
  });

  test('a disposed child ignores late snapshots without stopping owner linking',
      () async {
    await fa.start(InternetAddress.loopbackIPv4);
    final lateResponse = Completer<Map<String, dynamic>>();
    final child = DeviceLinkFeature(request: (_, __) => lateResponse.future);
    var notifications = 0;
    child.addListener(() => notifications++);
    child.dispose();
    lateResponse.complete(await ha.handle('snapshot', {}));
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 0);
    expect(da.link.isListening, isTrue);
    expect(child.invitation, isNull);
  });

  test('hidden idle mirrors stop polling and can refresh before showing',
      () async {
    var active = false;
    var polls = 0;
    final child = DeviceLinkFeature(
        isActive: () => active,
        refreshInterval: const Duration(milliseconds: 10),
        request: (op, args) {
          polls++;
          return ha.handle(op, args);
        });
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(polls, 0);
    active = true;
    await child.refresh();
    expect(polls, 1);
    active = false;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(polls, 1);
    child.dispose();
  });

  test('an older polling response cannot overwrite a completed action snapshot',
      () async {
    await fa.start(InternetAddress.loopbackIPv4);
    final old = await ha.handle('snapshot', {});
    final delayed = Completer<Map<String, dynamic>>();
    var first = true;
    final child = DeviceLinkFeature(request: (op, args) {
      if (first) {
        first = false;
        return delayed.future;
      }
      return ha.handle(op, args);
    });
    final initial = child.refresh();
    await child.createInvitation();
    final code = child.invitation!.code;
    delayed.complete(old);
    await initial;
    expect(child.invitation!.code, code);
    child.dispose();
  });
}
