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
        backend: FakeAudioBackend(),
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

  Future<void> pair() async {
    await fa.start(InternetAddress.loopbackIPv4);
    await fb.start(InternetAddress.loopbackIPv4);
    await fb.createInvitation();
    final connecting = fa.connect(fb.invitation!.code,
        permissions: DeviceLinkPermission.values.toSet());
    await _until(() => fb.pending.isNotEmpty);
    await fb.approve(fb.pending.single.id,
        permissions: DeviceLinkPermission.values.toSet());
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

  test('JSON mirrors pair over real HTTP and control the existing audio owner',
      () async {
    await fa.refresh();
    expect(da.link.isListening, isFalse);
    expect(db.link.isListening, isFalse);
    await pair();
    await queue();
    await _until(() =>
        fb.remoteState(fb.peers.single.id)?['queue'] is List &&
        (fb.remoteState(fb.peers.single.id)!['queue'] as List).isNotEmpty);
    await fb.control(fb.peers.single, 'volume', {'value': 0.37});
    expect(a.playback.volume, closeTo(0.37, 0.001));
    await fb.control(fb.peers.single, 'stop', {});
    expect(a.playback.status, 'stopped');
    final snapshot = jsonEncode(await hb.handle('snapshot', {}));
    expect(snapshot, isNot(contains(root.path.replaceAll('\\', '\\\\'))));
    expect(snapshot, isNot(contains('"cap"')));
    await fb.revoke(fb.peers.single.id);
    await _until(() => da.link.peers.isEmpty && db.link.peers.isEmpty);
    expect(requests, containsAll(['connect', 'approve', 'control', 'revoke']));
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
    expect(da.link.isListening, isFalse);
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
