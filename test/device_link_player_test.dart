import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/services/device_link.dart';
import 'package:cross_amp/services/device_link_player.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

class _GatedBackend extends FakeAudioBackend {
  Completer<void>? pauseGate, pauseStarted, queueGate, queueStarted;
  Playback? pauseReply;
  @override
  Future<Playback> pause() async {
    if (pauseStarted?.isCompleted == false) pauseStarted!.complete();
    await pauseGate?.future;
    if (pauseReply != null) return state = pauseReply!;
    return super.pause();
  }

  @override
  Future<Playback> queue(List<String> paths, bool shuffle, bool repeat) async {
    if (queueStarted?.isCompleted == false) queueStarted!.complete();
    await queueGate?.future;
    return super.queue(paths, shuffle, repeat);
  }
}

Future<void> waitFor(bool Function() done) async {
  final until = DateTime.now().add(const Duration(seconds: 12));
  while (!done()) {
    if (DateTime.now().isAfter(until)) throw StateError('Condition timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory root;
  late PlayerController a, b;
  late FakeAudioBackend ba, bb;
  late PlayerSession sa, sb;
  late DeviceLinkPlayer da, db;
  late DevicePeer peer;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('crossamp-device-test-');
    ba = _GatedBackend();
    bb = _GatedBackend();
    a = PlayerController(
        backend: ba, storage: File('${root.path}/a/queue.json'));
    b = PlayerController(
        backend: bb, storage: File('${root.path}/b/queue.json'));
    await a.initialize();
    await b.initialize();
    sa = PlayerSession(kind: 'main', rootId: '', window: null, owner: a);
    sb = PlayerSession(kind: 'main', rootId: '', window: null, owner: b);
    da = sa.ensureDeviceLink();
    db = sb.ensureDeviceLink();
    await da.link.start(InternetAddress.loopbackIPv4);
    await db.link.start(InternetAddress.loopbackIPv4);
    final connecting = da.link.connect(db.link.createInvitation().code);
    await waitFor(() => db.link.pending.isNotEmpty);
    await db.link.approve(db.link.pending.single.id);
    peer = await connecting;
  });
  tearDown(() async {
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
  Future<File> queue({bool play = true, bool duplicate = false}) async {
    final file = File('${root.path}/chosen.wav');
    await file.writeAsBytes(List.generate(150000, (i) => i % 251));
    final item = TrackItem(file.path, 'Selected', 120000, 'Artist', 'Album',
        true, 'library-user-id');
    await a.importTracks([item, if (duplicate) item],
        mode: play
            ? SourceAddMode.replaceAndPlay
            : SourceAddMode.appendKeepState);
    return file;
  }

  Future<void> transfer({bool handoff = false}) async {
    final sending = da.send(peer, List.generate(a.tracks.length, (i) => i),
        handoff: handoff);
    await waitFor(() => db.offers.isNotEmpty);
    expect(db.offers.single.state, 'approval');
    await db.accept(db.offers.single);
    await sending;
  }

  test(
      'real HTTP verified transfer preserves IDs, creates own copies and appends without playback',
      () async {
    final source = await queue(duplicate: true);
    await b.importTracks([const TrackItem('old.wav', 'Existing')],
        mode: SourceAddMode.replaceAndPlay);
    final old = b.playback.path;
    await transfer();
    expect(b.tracks.length, 3);
    expect(b.playback.path, old);
    expect(b.tracks.skip(1).map((t) => t.libraryId),
        everyElement('library-user-id'));
    expect(b.tracks.map((t) => t.queueId).toSet().length, 3);
    for (final t in b.tracks.skip(1)) {
      expect(t.source.locator, isNot(source.path));
      expect(await File(t.source.locator).readAsBytes(),
          await source.readAsBytes());
    }
  });
  test(
      'handoff uses actual paused position, seeks before playing, keeps source queue',
      () async {
    await queue(duplicate: true);
    await sa.command('seek', {'ms': 12345});
    final sourcePaths = a.tracks.map((t) => t.path).toList();
    bb.calls.clear();
    await transfer(handoff: true);
    expect(a.playback.status, 'paused');
    expect(a.tracks.map((t) => t.path), sourcePaths);
    expect(b.playback.status, 'playing');
    expect(b.playback.positionMs, 12345);
    expect(bb.calls.indexOf('seek:12345'), lessThan(bb.calls.indexOf('play')));
    expect(b.tracks.map((t) => t.libraryId), everyElement('library-user-id'));
    expect(db.offers.single.state, 'done');
  });
  test('paused handoff never starts receiver playback', () async {
    await queue();
    await a.seek(const Duration(seconds: 7));
    await a.pause();
    bb.calls.clear();
    await transfer(handoff: true);
    expect(b.playback.status, 'paused');
    expect(b.playback.positionMs, 7000);
    expect(bb.calls, isNot(contains('play')));
  });
  test('remote command exact allowlist, no locator disclosure, one controller',
      () async {
    await queue();
    await expectLater(da.link.call(peer.id, 'command', {'op': 'play'}),
        throwsA(isA<DeviceLinkException>()));
    final state = await db.link.call(db.link.peers.single.id, 'state', {});
    expect(jsonEncode(state), isNot(contains(root.path)));
    // da peer points to db; db peer points back to da.
    final reverse = db.link.peers.single;
    await db.link.call(reverse.id, 'command', {'op': 'pause'});
    expect(a.playback.status, 'paused');
    await db.link.call(reverse.id, 'command', {'op': 'seek', 'ms': 9000});
    expect(a.playback.positionMs, 9000);
    await expectLater(
        db.link.call(reverse.id, 'command', {'op': 'files', 'path': 'secret'}),
        throwsA(isA<DeviceLinkException>()));
    await expectLater(
        db.link.call(reverse.id, 'media', {'cap': root.path, 'offset': 0}),
        throwsA(isA<DeviceLinkException>()));
  });
  test('untrusted local locator offer is rejected and cannot read filesystem',
      () async {
    await expectLater(
        da.link.call(peer.id, 'offer', {
          'entries': [
            {
              'title': 'bad',
              'remote': {'kind': 'localFile', 'locator': root.path}
            }
          ]
        }),
        throwsA(isA<DeviceLinkException>()));
    expect(db.offers, isEmpty);
  });
  test('decline leaves both queues intact', () async {
    await queue();
    final sending = da.send(peer, [0], handoff: true);
    final failed = expectLater(sending, throwsA(anything));
    await waitFor(() => db.offers.isNotEmpty);
    await db.reject(db.offers.single);
    await failed;
    expect(a.playback.status, 'playing');
    expect(b.tracks, isEmpty);
  });
  test('receiver local Stop invalidates a staged handoff', () async {
    await queue();
    // Manual protocol retains control over the exact staged/commit boundary.
    final entry = {
      'title': 'Live',
      'remote': {'kind': 'liveStream', 'locator': 'https://example.com/radio'}
    };
    final offered = await da.link.call(peer.id, 'offer', {
      'entries': [entry],
      'handoff': true
    });
    await db.accept(db.offers.single);
    expect(db.offers.single.state, 'ready');
    await sb.command('stop');
    await expectLater(
        da.link.call(peer.id, 'commit', {
          'id': offered['id'],
          'index': 0,
          'positionMs': 0,
          'status': 'playing'
        }),
        throwsA(isA<DeviceLinkException>()));
    expect(bb.calls, isNot(contains('play')));
  });
  test('revoke while owner load is pending prevents delayed remote Play',
      () async {
    await queue();
    await a.stop();
    ba.loadGate = Completer();
    ba.loadStarted = Completer();
    a.playback = const Playback(); // force serialized load path
    ba.state = const Playback();
    final reverse = db.link.peers.single;
    final pending = db.link.call(reverse.id, 'command', {'op': 'play'});
    final failed = expectLater(pending, throwsA(anything));
    await ba.loadStarted!.future;
    await da.link.revoke(peer.id);
    ba.loadGate!.complete();
    await failed;
    expect(ba.calls.where((c) => c == 'play').length,
        1); // initial queue playback only
  });

  test('source Stop during native departure pause prevents remote commit',
      () async {
    await queue();
    final backend = ba as _GatedBackend;
    backend.pauseGate = Completer();
    backend.pauseStarted = Completer();
    final sending = da.send(peer, [0], handoff: true);
    final failed = expectLater(sending, throwsA(anything));
    await waitFor(() => db.offers.isNotEmpty);
    await db.accept(db.offers.single);
    await backend.pauseStarted!.future;
    final stopped = sa.command('stop');
    backend.pauseGate!.complete();
    await stopped;
    await failed;
    expect(a.playback.status, 'stopped');
    expect(bb.calls, isNot(contains('play')));
  });

  test('revoke during native queue publish retains files it may reference',
      () async {
    await queue();
    final backend = bb as _GatedBackend;
    backend.queueGate = Completer();
    backend.queueStarted = Completer();
    final sending = da.send(peer, [0], handoff: true);
    final failed = expectLater(sending, throwsA(anything));
    await waitFor(() => db.offers.isNotEmpty);
    await db.accept(db.offers.single);
    await backend.queueStarted!.future;
    final files = List<File>.of(db.offers.single.files);
    await db.link.revoke(db.link.peers.single.id);
    backend.queueGate!.complete();
    await failed;
    await waitFor(() => b.tracks.isNotEmpty);
    expect(await files.single.exists(), isTrue);
    expect(bb.calls, isNot(contains('play')));
  });

  test('revoked remote Seek cannot start after its snapshot wait', () async {
    await queue();
    ba.calls.clear();
    ba.snapshotGate = Completer();
    final response = db.link
        .call(db.link.peers.single.id, 'command', {'op': 'seek', 'ms': 4500});
    final failed = expectLater(response, throwsA(anything));
    await waitFor(() => ba.calls.contains('snapshot'));
    await da.link.revoke(peer.id);
    ba.snapshotGate!.complete(ba.state);
    await failed;
    expect(ba.calls, isNot(contains('seek:4500')));
  });

  test('peer UI state schema rejects malformed, huge and nonfinite values', () {
    final valid = <String, dynamic>{
      'queue': [],
      'index': -1,
      'status': 'stopped',
      'positionMs': 0,
      'durationMs': 0,
      'volume': 0.5
    };
    expect(validateDeviceState(valid), same(valid));
    for (final invalid in [
      {...valid, 'queue': true},
      {...valid, 'volume': 'bad'},
      {...valid, 'volume': double.nan},
      {...valid, 'positionMs': double.infinity},
      {...valid, 'queue': List.filled(201, {})},
      {
        ...valid,
        'queue': [
          {'title': true}
        ]
      },
    ]) {
      expect(() => validateDeviceState(invalid), throwsFormatException);
    }
  });

  test('EOF reached during departure cannot restart the receiver at zero',
      () async {
    await queue();
    (ba as _GatedBackend).pauseReply = Playback(
        path: a.playback.path,
        status: 'ended',
        positionMs: 120000,
        durationMs: 120000);
    final sending = da.send(peer, [0], handoff: true);
    final failed = expectLater(sending, throwsA(anything));
    await waitFor(() => db.offers.isNotEmpty);
    await db.accept(db.offers.single);
    await failed;
    expect(bb.calls, isNot(contains('play')));
  });

  test('a native advance during departure cannot hand off the next occurrence',
      () async {
    await queue(duplicate: true);
    (ba as _GatedBackend).pauseReply = Playback(
        path: a.tracks.last.path, status: 'paused', durationMs: 120000);
    final sending = da.send(peer, [0, 1], handoff: true);
    final failed = expectLater(sending, throwsStateError);
    await waitFor(() => db.offers.isNotEmpty);
    await db.accept(db.offers.single);
    await failed;
    expect(bb.calls, isNot(contains('play')));
    expect(b.tracks, isEmpty);
  });

  test('local Stop while publishing a shared playlist prevents a late load',
      () async {
    await queue();
    da.music.share(peer, true);
    final source = db.link.peers.single;
    final page = await db.music.browse(source, {'source': 'queue'});
    final backend = bb as _GatedBackend;
    backend.queueGate = Completer();
    backend.queueStarted = Completer();
    final failed = expectLater(
        db.music
            .listenSelection(source, [page['items'].single['id'] as String]),
        throwsStateError);
    await backend.queueStarted!.future;
    final stop = sb.command('stop');
    backend.queueGate!.complete();
    await stop;
    await failed;
    expect(bb.calls.where((c) => c.startsWith('load:')), isEmpty);
    expect(bb.calls, isNot(contains('play')));
    expect(b.playback.status, 'stopped');
  });

  test('disconnect while loading a single stream prevents a late start',
      () async {
    await queue();
    da.music.share(peer, true);
    final source = db.link.peers.single;
    final page = await db.music.browse(source, {'source': 'queue'});
    bb.loadStarted = Completer();
    bb.loadGate = Completer();
    final failed = expectLater(
        db.music.listen(source, id: page['items'].single['id'] as String),
        throwsStateError);
    await bb.loadStarted!.future;
    await db.link.revoke(source.id);
    bb.loadGate!.complete();
    await failed;
    expect(bb.calls, isNot(contains('play')));
    expect(b.playback.status, 'paused');
  });

  test('selecting remote controls supersedes a pending stream request',
      () async {
    await queue();
    da.music.share(peer, true);
    final source = db.link.peers.single;
    final page = await db.music.browse(source, {'source': 'queue'});
    final started = Completer<void>();
    final release = Completer<void>();
    final handler = da.link.onRequest!;
    da.link.onRequest = (peer, op, args, accepts) async {
      if (op == 'stream') {
        started.complete();
        await release.future;
      }
      return handler(peer, op, args, accepts);
    };
    final failed = expectLater(
        db.music.listen(source, id: page['items'].single['id'] as String),
        throwsStateError);
    await started.future;
    await db.remote.select(source);
    release.complete();
    await failed;
    expect(db.remote.active, isTrue);
    expect(b.tracks, isEmpty);
    expect(bb.calls, isNot(contains('play')));
  });

  test('returning to the same remote never replays old queued commands',
      () async {
    await queue();
    final source = db.link.peers.single;
    await db.remote.select(source);
    final started = Completer<void>();
    final release = Completer<void>();
    final handler = da.link.onRequest!;
    var polls = 0;
    da.link.onRequest = (peer, op, args, accepts) async {
      if (op == 'state') polls++;
      if (op == 'command' && args['op'] == 'volume') {
        started.complete();
        await release.future;
      }
      return handler(peer, op, args, accepts);
    };
    final volume = db.remote.send('volume', {'value': 0.3});
    await started.future;
    final stale = db.remote.send('stop', {});
    await db.remote.refresh();
    expect(polls, 0);
    db.remote.leave();
    await db.remote.select(source);
    release.complete();
    await Future.wait([volume, stale]);
    expect(a.playback.status, 'playing');
    expect(ba.calls, isNot(contains('stop')));
  });

  test('ordinary file and radio entries have opaque usable remote jump IDs',
      () async {
    final file = await queue();
    await a.clear();
    await a.addFiles([file.path]);
    expect(a.tracks.single.queueId, isNull);
    final reverse = db.link.peers.single;
    var state = await db.link.call(reverse.id, 'state', {});
    final id = (state['queue'] as List).single['queueId'];
    expect(id, isA<String>());
    await db.link.call(reverse.id, 'command', {'op': 'jumpTo', 'queueId': id});
    expect(a.playback.status, 'playing');
    await a.addSource(MediaSource.remote('https://example.com/radio'),
        mode: SourceAddMode.appendAndPlay);
    state = await db.link.call(reverse.id, 'state', {});
    await db.link.call(reverse.id, 'command',
        {'op': 'jumpTo', 'queueId': (state['queue'] as List).first['queueId']});
    expect(a.playback.path, a.tracks.first.path);
  });

  test('device departure cancels a pending radio retry on the source',
      () async {
    await queue();
    const live = 'crossamp-live:https://example.com/radio';
    ba.failingPath = live;
    await a.addSource(MediaSource.remote('https://example.com/radio'),
        mode: SourceAddMode.appendAndPlay);
    ba.failingPath = null;
    expect(a.radioConnectionState, contains('Reconnecting'));
    final captured = await a.departDevice(a.tracks.map((t) => t.path).toList(),
        accepts: () => true);
    expect(captured, isNotNull);
    expect(a.radioConnectionState, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(a.playback.status, 'paused');
  });

  test('recent terminal manifests remain bounded under repeated peer offers',
      () async {
    for (var i = 0; i < 20; i++) {
      final offered = await da.link.call(peer.id, 'offer', {
        'entries': [
          {
            'title': 'Radio',
            'remote': {
              'kind': 'liveStream',
              'locator': 'https://example.com/radio'
            }
          }
        ]
      });
      await da.link
          .call(peer.id, 'receive', {'id': offered['id'], 'cancel': true});
    }
    expect(db.offers.length, lessThanOrEqualTo(16));
  });

  test('double acceptance appends an offer exactly once', () async {
    await da.link.call(peer.id, 'offer', {
      'entries': [
        {
          'title': 'Radio',
          'remote': {
            'kind': 'liveStream',
            'locator': 'https://example.com/radio'
          }
        }
      ]
    });
    final offer = db.offers.single;
    await Future.wait([db.accept(offer), db.accept(offer)]);
    expect(b.tracks.length, 1);
    expect(offer.state, 'done');
  });

  Future<DeviceOffer> prepare(List<int> indices,
      {bool handoff = false, bool fails = false}) async {
    final before = db.offers.length;
    final sending =
        da.send(peer, indices, sync: !handoff, preparedOnly: handoff);
    final checked = fails ? expectLater(sending, throwsStateError) : sending;
    await waitFor(() => db.offers.length > before);
    final offer = db.offers.last;
    expect(offer.preparedOnly, handoff);
    expect(offer.sync, !handoff);
    if (handoff) {
      expect(offer.entries.any((e) => e.containsKey('cap')), isFalse);
    }
    await db.accept(offer);
    await checked;
    expect(offer.state, fails ? 'cancelled' : 'done');
    return offer;
  }

  test(
      'sync deduplicates content without interrupting either player; prepared queue keeps repeats',
      () async {
    final file = await queue(duplicate: true);
    await b.importTracks([const TrackItem('old.wav', 'Playing')],
        mode: SourceAddMode.replaceAndPlay);
    final before = b.playback.path;
    final sync = await prepare([0, 1]);
    expect(sync.bytes, await file.length());
    expect(da.sentBytes, sync.bytes);
    expect(b.tracks.length, 2);
    expect(b.playback.path, before);
    expect(b.playback.status, 'playing');
    expect(a.playback.status, 'playing');
    final cached = b.tracks.last.locator;
    expect(await File(cached).readAsBytes(), await file.readAsBytes());
    expect((await prepare([0, 1])).bytes, 0);
    expect(da.sentBytes, 0);
    expect(b.tracks.length, 2);
    await a.jumpTo(a.tracks.last.path);
    await a.seek(const Duration(seconds: 9));
    final handoff = await prepare([0, 1], handoff: true);
    expect(handoff.bytes, 0);
    expect(da.sentBytes, 0);
    expect(da.totalBytes, 0);
    expect(a.playback.status, 'paused');
    expect(b.tracks.map((t) => t.locator), [cached, cached]);
    expect(b.tracks.map((t) => t.queueId).toSet().length, 2);
    expect(b.currentIndex, 1);
    expect(b.playback.positionMs, 9000);
  });

  test(
      'only selected track is cached; current handoff reuses verified bytes across restart',
      () async {
    await queue();
    final next = await File('${root.path}/next.wav').writeAsBytes([1, 2, 3]);
    await a.importTracks([TrackItem(next.path, 'Second')],
        mode: SourceAddMode.appendAndPlay);
    expect((await prepare([1])).bytes, 3);
    final cached = b.tracks.single.locator;
    expect(bb.calls, isNot(contains('play')));
    await db.close();
    sb.dispose();
    await b.save();
    b.dispose();
    b = PlayerController(
        backend: bb, storage: File('${root.path}/b/queue.json'));
    await b.initialize();
    sb = PlayerSession(kind: 'main', rootId: '', window: null, owner: b);
    db = sb.ensureDeviceLink();
    await db.link.start(InternetAddress.loopbackIPv4);
    final connecting = da.link.connect(db.link.createInvitation().code);
    await waitFor(() => db.link.pending.isNotEmpty);
    await db.link.approve(db.link.pending.single.id);
    peer = await connecting;
    expect(b.tracks.single.locator, cached);
    await b.clear();
    final missing = await prepare([0, 1], handoff: true, fails: true);
    expect(missing.needsSync, isTrue);
    expect(missing.bytes, 0);
    expect(a.playback.status, 'playing');
    expect(b.tracks, isEmpty);
    await prepare([1], handoff: true);
    expect(b.tracks.single.locator, cached);
    expect(b.currentIndex, 0);
    expect(a.tracks.length, 2);
    expect(a.playback.status, 'paused');
    expect(b.playback.status, 'playing');
    expect(da.sentBytes, 0);
  });

  test(
      'same-size damaged content blocks departure and resync repairs it without duplicate queue entries',
      () async {
    final file = await queue();
    await prepare([0]);
    final cached = File(b.tracks.single.locator);
    await cached.writeAsBytes(List.filled(await file.length(), 1));
    await prepare([0], handoff: true, fails: true);
    expect(ba.calls, isNot(contains('pause')));
    expect(da.sentBytes, 0);
    expect((await prepare([0])).bytes, await file.length());
    expect(b.tracks.length, 1);
    expect(await cached.readAsBytes(), await file.readAsBytes());
    expect(await db.inbox.list().length, 1);
  });

  test(
      'offline sync excludes URLs and only a prepared handoff can resume a remote source directly',
      () async {
    await queue();
    await a.addSource(MediaSource.remote('https://example.com/radio'),
        mode: SourceAddMode.appendAndPlay);
    await expectLater(da.send(peer, [1], sync: true), throwsStateError);
    expect((await prepare([0, 1])).entries.length, 1);
    expect(b.tracks.single.source.isRemote, isFalse);
    final handoff = await prepare([1], handoff: true);
    expect(handoff.bytes, 0);
    expect(b.tracks.single.source.locator, 'https://example.com/radio');
    expect(b.playback.status, 'playing');
  });

  test(
      'current-only departure is cancelled when source track changes during approval',
      () async {
    await queue(duplicate: true);
    await prepare([0]);
    final sending = da.send(peer, [0], preparedOnly: true);
    final failed = expectLater(sending, throwsStateError);
    await waitFor(() => db.offers.length == 2);
    await a.jumpTo(a.tracks.last.path);
    await db.accept(db.offers.last);
    await failed;
    expect(a.currentIndex, 1);
    expect(a.playback.status, 'playing');
    expect(bb.calls, isNot(contains('play')));
  });

  test(
      'new operations reject forged capabilities, modes, stream URLs and untrusted paths',
      () async {
    final entry = {
      'size': 1,
      'extension': '.wav',
      'sha256': 'e' * 64,
    };
    final radio = {
      'remote': {'kind': 'liveStream', 'locator': 'https://example.com/radio'}
    };
    for (final (op, handoff, item) in [
      ('offer.sync', false, radio),
      ('offer.sync', true, entry),
      ('offer.prepared', false, entry),
      ('offer.prepared', true, {...entry, 'cap': 'a' * 48}),
      ('offer.prepared', true, {...entry, 'sha256': '../outside'}),
      ('offer.prepared', true, {...entry, 'extension': '/../outside.wav'}),
      (
        'offer.prepared',
        true,
        {
          'remote': {
            'kind': 'httpMedia',
            'locator': 'http://127.0.0.1:1234/device-stream/private'
          }
        }
      ),
    ]) {
      await expectLater(
          da.link.call(peer.id, op, {
            'handoff': handoff,
            'entries': [item]
          }),
          throwsA(isA<DeviceLinkException>()));
    }
    expect(db.offers, isEmpty);
  });
}
