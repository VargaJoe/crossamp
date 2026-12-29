// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'device_link.dart';
import 'device_trust_store.dart';
import 'player_controller.dart';
import 'device_catalog.dart';
import 'device_stream.dart';
import 'media_library.dart';

part 'device_remote.dart';
part 'device_music.dart';

String _id() => List.generate(24,
        (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'))
    .join();

/// Validate peer-controlled state before widget casts and list builders.
Map<String, dynamic> validateDeviceState(Map<String, dynamic> state) {
  final queue = state['queue'];
  if (queue is! List ||
      queue.length > 200 ||
      state['status'] is! String ||
      (state['status'] as String).length > 32) {
    throw const FormatException();
  }
  for (final key in ['index', 'positionMs', 'durationMs']) {
    final value = state[key];
    if (value is! int ||
        value < (key == 'index' ? -1 : 0) ||
        value > 9000000000000) {
      throw const FormatException();
    }
  }
  final volume = state['volume'];
  if (volume is! num || !volume.isFinite || volume < 0 || volume > 1) {
    throw const FormatException();
  }
  for (final item in queue) {
    if (item is! Map) throw const FormatException();
    for (final key in ['title', 'artist', 'album']) {
      if (item[key] is! String || (item[key] as String).length > 4096) {
        throw const FormatException();
      }
    }
    if (item['durationMs'] != null &&
        (item['durationMs'] is! int ||
            !_range(item['durationMs'], 0, 9000000000000))) {
      throw const FormatException();
    }
    if (item['queueId'] != null &&
        (item['queueId'] is! String ||
            !RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(item['queueId']))) {
      throw const FormatException();
    }
  }
  return state;
}

class DeviceOffer {
  DeviceOffer(this.id, this.peer, this.entries, this.handoff,
      {this.sync = false, this.preparedOnly = false});
  final String id;
  final DevicePeer peer;
  final List<Map<String, dynamic>> entries;
  final bool handoff, sync, preparedOnly;
  String state = 'approval';
  int bytes = 0;
  bool needsSync = false;
  List<TrackItem> tracks = [];
  final List<File> files = [];
  bool Function()? intent;
  // Publishing a queue is asynchronous. Once a commit begins, files may be
  // referenced by the owner before Dart publishes its updated queue snapshot.
  bool mayReferenceFiles = false;
  DateTime expires = DateTime.now().add(const Duration(minutes: 10));
}

class _SharedFile {
  _SharedFile(this.peer, this.file, this.size);
  final DevicePeer peer;
  final RandomAccessFile file;
  final int size;
}

/// Media access is an explicit, temporary capability for the selected queue
/// entries. A peer never supplies a local path or a SAF document/tree URI.
class DeviceLinkPlayer extends ChangeNotifier {
  DeviceLinkPlayer(
      {required this.player,
      required this.command,
      required this.inbox,
      this.library,
      this.onRemoteChanged,
      required String name}) {
    link = DeviceLink(
        deviceName: name,
        onRequest: _request,
        trustStore: PlatformDeviceTrustStore.forProfile(player.storage.parent));
    link.addListener(_linkChanged);
    _expiry = Timer.periodic(const Duration(seconds: 10), (_) => _expire());
  }
  final PlayerController player;
  final Future<void> Function(String, Map<String, dynamic>) command;
  final Directory inbox;
  final Future<MediaLibrary> Function()? library;
  final VoidCallback? onRemoteChanged;
  late final DeviceRemote remote = DeviceRemote(this);
  late final DeviceMusic music = DeviceMusic(this);
  int sentBytes = 0, totalBytes = 0;
  late final DeviceLink link;
  final Map<String, _SharedFile> _shared = {};
  final Map<String, DeviceOffer> _offers = {};
  final Map<String, String> _remoteQueueIds = {};
  String? _queueRevision;
  List<String> _queuePaths = const [];
  List<DeviceOffer> get offers => List.unmodifiable(_offers.values);
  String? message;
  bool sending = false, _disposed = false;
  late final Timer _expiry;

  bool _has(DevicePeer peer) =>
      !_disposed && link.peers.any((value) => identical(peer, value));
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _linkChanged() {
    if (link.peers.isEmpty) {
      _queuePaths = const [];
      _queueRevision = null;
      _remoteQueueIds.clear();
    }
    if (remote.active && !_has(remote.peer!)) remote.leave();
    music.prune();
    for (final offer in _offers.values) {
      if (!_has(offer.peer) && !['done', 'cancelled'].contains(offer.state)) {
        offer.state = 'cancelled';
        unawaited(_clean(offer));
      }
    }
    _notify();
  }

  void _expire() {
    for (final offer in _offers.values) {
      if (DateTime.now().isAfter(offer.expires) && offer.state != 'done') {
        offer.state = 'cancelled';
        unawaited(_clean(offer));
      }
    }
    _offers.removeWhere((_, offer) =>
        DateTime.now().isAfter(offer.expires) &&
        ['done', 'cancelled'].contains(offer.state));
    _notify();
  }

  // Issue a random revision for the ordered occurrences, independent of the
  // now-playing window. A playback tick or metadata update is not an edit.
  String _revision() {
    final paths = player.tracks.map((t) => t.path).toList();
    if (!listEquals(paths, _queuePaths)) {
      _queuePaths = paths;
      _queueRevision = null;
    }
    return _queueRevision ??= _id();
  }

  Map<String, dynamic> _queuePage(dynamic requested) {
    if (requested is! int || requested < 0) throw const FormatException();
    final total = player.tracks.length;
    const size = DeviceCatalog.pageSize;
    final offset = min(requested, max(0, total - 1)) ~/ size * size;
    return {
      'revision': _revision(),
      'total': total,
      'offset': offset,
      'current': player.currentIndex,
      'items': [
        for (final t in player.tracks.skip(offset).take(size))
          {
            'title': DeviceCatalog.display(t.title, limit: 160),
            'artist': DeviceCatalog.display(t.artist, limit: 120),
          }
      ],
    };
  }

  Future<Map<String, dynamic>> _editQueue(
      Map<String, dynamic> args, bool Function() accepts) async {
    final index = args['index'];
    final to = args['to'];
    final moving = args['op'] == 'queueMove';
    bool validIndex(dynamic i) =>
        i is int && i >= 0 && i < player.tracks.length;
    if (args['revision'] != _revision() ||
        !validIndex(index) ||
        (moving && (!validIndex(to) || to == index))) {
      throw StateError('Queue changed.');
    }
    // A concurrent edit can already be waiting in the player's command lane.
    // Admit the operation only inside that lane, immediately before publishing.
    var admitted = false;
    bool admit() => admitted = accepts() && args['revision'] == _revision();
    if (moving) {
      await command('reorder', {
        'old': index,
        'new': to > index ? to + 1 : to,
        '_deviceAccepts': admit,
      });
    } else {
      await command('removeIndices', {
        'indices': [index],
        '_deviceAccepts': admit,
      });
    }
    if (!admitted || !accepts() || player.error != null) {
      throw StateError('Queue edit unavailable.');
    }
    return {'ok': true};
  }

  Map<String, dynamic> _state() {
    // Keep a bounded window around the playing row, even on large queues.
    final start = (player.currentIndex - 100)
        .clamp(0, max(0, player.tracks.length - 200))
        .toInt();
    final visible = player.tracks.skip(start).take(200);
    final current = visible.map((t) => t.path).toSet();
    _remoteQueueIds.removeWhere((path, _) => !current.contains(path));
    return {
      'status': player.playback.status,
      'positionMs': player.playback.positionMs,
      'durationMs': player.playback.durationMs,
      'volume': player.playback.volume,
      'balance': player.playback.balance,
      'bands': player.bands,
      'preamp': player.preamp,
      'eqEnabled': player.eqEnabled,
      'shuffle': player.shuffle,
      'repeat': player.repeat,
      'index': player.currentIndex - start,
      'queue': [
        for (final t in visible)
          {
            'queueId': _remoteQueueIds.putIfAbsent(t.path, _id),
            'title': DeviceCatalog.display(t.title, limit: 160),
            'artist': DeviceCatalog.display(t.artist, limit: 120),
            'album': DeviceCatalog.display(t.album, limit: 120),
            'durationMs': t.durationMs,
            'live': t.source.isLive,
          }
      ],
    };
  }

  Future<Map<String, dynamic>> _request(DevicePeer peer, String op,
      Map<String, dynamic> args, bool Function() authorized) async {
    bool accepts() => _has(peer) && authorized();
    if (!accepts()) throw StateError('Device disconnected.');
    if (peer.localController &&
        const {'state', 'command', 'catalog', 'stream', 'stream.read'}
            .contains(op)) {
      throw StateError('Only the controller can request player actions.');
    }
    switch (op) {
      case 'catalog':
      case 'stream':
      case 'stream.read':
        return music.serve(peer, op, args, accepts);
      case 'state':
        await player.pollNow();
        return _state();
      case 'command':
        final action = args['op'];
        if (action == 'queuePage') return _queuePage(args['offset']);
        if (action == 'queueMove' || action == 'queueRemove') {
          return _editQueue(args, accepts);
        }
        final values = <String, dynamic>{
          '_deviceAccepts': accepts,
          'system': true
        };
        if ([
          'play',
          'playPause',
          'pause',
          'stop',
          'next',
          'previous',
          'shuffle',
          'repeat'
        ].contains(action)) {
          // Exact transport allowlist, never the general application command API.
        } else if (action == 'balance') {
          if (!_range(args['value'], -1, 1)) throw const FormatException();
          values['value'] = args['value'];
        } else if (action == 'eq') {
          final band = args['band'];
          if (band != null) {
            if (band is! int ||
                band < 0 ||
                band >= 10 ||
                !_gain(args['gain'])) {
              throw const FormatException();
            }
            values['band'] = band;
            values['gain'] = args['gain'];
          } else if (_gain(args['preamp'])) {
            values['preamp'] = args['preamp'];
          } else if (args['enabled'] is bool) {
            values['enabled'] = args['enabled'];
          } else if (args['reset'] == true) {
            values['reset'] = true;
          } else {
            throw const FormatException();
          }
        } else if (action == 'departStream' || action == 'enqueue') {
          return music.control(peer, args, accepts);
        } else if (action == 'seek') {
          final ms = args['ms'];
          if (ms is! int || ms < 0 || ms > 9000000000000) {
            throw const FormatException();
          }
          values['ms'] = ms;
        } else if (action == 'volume') {
          final v = args['value'];
          if (v is! num || !v.isFinite || v < 0 || v > 1) {
            throw const FormatException();
          }
          values['value'] = v;
        } else if (action == 'jumpTo') {
          final qid = args['queueId'];
          final track = player.tracks
              .where((t) =>
                  _remoteQueueIds[t.path] != null &&
                  _remoteQueueIds[t.path] == qid)
              .firstOrNull;
          if (track == null) throw StateError('Queue changed.');
          values['path'] = track.path;
        } else {
          throw StateError('Command not allowed.');
        }
        await command(action as String, values);
        if (player.error != null || !accepts()) {
          throw StateError('Command failed.');
        }
        return _state();
      case 'offer':
      case 'offer.sync':
      case 'offer.prepared':
        // Distinct operations prevent older receivers from interpreting a
        // sync as a queue append or a prepared handoff as a file transfer.
        final sync = op == 'offer.sync';
        final preparedOnly = op == 'offer.prepared';
        final handoff = args['handoff'] == true;
        if ((sync && handoff) ||
            (preparedOnly && !handoff) ||
            ((sync || preparedOnly) &&
                !peer.permissions.contains(DeviceLinkPermission.share))) {
          throw const FormatException();
        }
        // Keep terminal status for recent senders without retaining an
        // unbounded history of peer-controlled manifests.
        while (_offers.length >= 16) {
          final old = _offers.values
              .where((o) => ['done', 'cancelled'].contains(o.state))
              .firstOrNull;
          if (old == null) throw StateError('Transfer history is full.');
          _offers.remove(old.id);
        }
        if (_offers.values
            .any((o) => !['done', 'cancelled'].contains(o.state))) {
          throw StateError('Another transfer needs attention.');
        }
        final raw = args['entries'];
        if (raw is! List || raw.isEmpty || raw.length > 100) {
          throw const FormatException();
        }
        final entries = [
          for (final item in raw) Map<String, dynamic>.from(item as Map)
        ];
        var size = 0;
        for (final e in entries) {
          for (final k in ['title', 'artist', 'album', 'libraryId']) {
            if (e[k] != null &&
                (e[k] is! String || (e[k] as String).length > 4096)) {
              throw const FormatException();
            }
          }
          if (e['remote'] != null) {
            final source = MediaSource.fromJson(
                Map<String, dynamic>.from(e['remote'] as Map));
            if (sync || !source.isRemote || source.isDeviceStream) {
              throw const FormatException();
            }
          } else {
            if (e['size'] is! int ||
                e['size'] <= 0 ||
                e['size'] > 512 * 1024 * 1024 ||
                (preparedOnly
                    ? e.containsKey('cap')
                    : e['cap'] is! String ||
                        !RegExp(r'^[a-f0-9]{48}$').hasMatch(e['cap'])) ||
                e['sha256'] is! String ||
                !RegExp(r'^[a-f0-9]{64}$').hasMatch(e['sha256']) ||
                !PlayerController.extensions.contains(e['extension'])) {
              throw const FormatException();
            }
            size += e['size'] as int;
          }
        }
        if (size > 1024 * 1024 * 1024) {
          throw StateError('Transfer exceeds 1 GiB.');
        }
        final offer = DeviceOffer(_id(), peer, entries, handoff,
            sync: sync, preparedOnly: preparedOnly);
        _offers[offer.id] = offer;
        message = sync
            ? 'Offline sync needs approval.'
            : 'Incoming ${offer.handoff ? 'handoff' : 'queue'} needs approval.';
        _notify();
        return {'id': offer.id, 'state': offer.state};
      case 'media':
        final cap = _shared[args['cap']];
        final offset = args['offset'];
        if (cap == null ||
            !identical(cap.peer, peer) ||
            offset is! int ||
            offset < 0 ||
            offset >= cap.size) {
          throw StateError('Media access is unavailable.');
        }
        // Independent positional file handles prevent concurrent requests from
        // changing another request's cursor; reads are serialized below.
        final bytes = await _readShared(cap, offset);
        if (!accepts() || !identical(cap, _shared[args['cap']])) {
          throw StateError('Media access revoked.');
        }
        sentBytes = min(totalBytes, sentBytes + bytes.length);
        _notify();
        return {'offset': offset, 'data': base64Encode(bytes)};
      case 'receive':
        final offer = _ownedOffer(peer, args['id']);
        if (args['cancel'] == true && offer.state != 'done') {
          offer.state = 'cancelled';
          await _clean(offer);
          _notify();
        }
        if (offer.intent?.call() == false &&
            !['done', 'cancelled'].contains(offer.state)) {
          offer.state = 'cancelled';
          await _clean(offer);
        }
        return {
          'state': offer.state,
          'bytes': offer.bytes,
          if (offer.needsSync) 'needsSync': true,
        };
      case 'commit':
        final offer = _ownedOffer(peer, args['id']);
        if (offer.state == 'done') return {'state': 'done'};
        if (!offer.handoff ||
            offer.state != 'ready' ||
            offer.intent?.call() != true) {
          throw StateError('Handoff is no longer ready.');
        }
        final index = args['index'],
            position = args['positionMs'],
            status = args['status'];
        if (index is! int ||
            index < 0 ||
            index >= offer.tracks.length ||
            position is! int ||
            position < 0 ||
            position > 9000000000000 ||
            !['playing', 'paused', 'stopped'].contains(status)) {
          throw const FormatException();
        }
        offer.state = 'committing'; // duplicate packets can never start twice
        offer.mayReferenceFiles = true;
        remote.leave();
        await command('deviceResume', {
          'tracks': offer.tracks,
          'index': index,
          'ms': position,
          'status': status,
          '_deviceAccepts': () =>
              accepts() && offer.intent!.call() && offer.state == 'committing'
        });
        if (player.error != null ||
            !accepts() ||
            offer.state != 'committing' ||
            !offer.intent!.call()) {
          offer.state = 'cancelled';
          // Queue may now reference the completed inbox files; retain them.
          throw StateError('Handoff could not resume.');
        }
        offer.state = 'done';
        message = 'Playback received on this device.';
        _notify();
        return {'state': 'done', ..._state()};
      default:
        throw StateError('Operation not allowed.');
    }
  }

  Future<void> _reads = Future.value();
  Future<List<int>> _readShared(_SharedFile cap, int offset) {
    final result = Completer<List<int>>();
    _reads = _reads.then((_) async {
      try {
        if (!_has(cap.peer)) throw StateError('Device disconnected.');
        await cap.file.setPosition(offset);
        result
            .complete(await cap.file.read(min(256 * 1024, cap.size - offset)));
      } catch (e, s) {
        result.completeError(e, s);
      }
    });
    return result.future;
  }

  DeviceOffer _ownedOffer(DevicePeer peer, Object? id) {
    final offer = _offers[id];
    if (offer == null ||
        !identical(offer.peer, peer) ||
        DateTime.now().isAfter(offer.expires)) {
      throw StateError('Transfer expired.');
    }
    return offer;
  }

  // Only validated digests and allowlisted extensions enter a cache path.
  // Never rely on a remote library ID, a filename, or file size alone.
  Future<File> _receiveFile(DeviceOffer offer, Map<String, dynamic> entry,
      bool Function() valid) async {
    final extension = entry['extension'] as String;
    final size = entry['size'] as int;
    final hash = entry['sha256'] as String;
    final cached = File(p.join(inbox.path, '$hash$extension'));
    if (offer.preparedOnly || offer.sync) {
      final type = await FileSystemEntity.type(cached.path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        if (await cached.length() == size &&
            (await sha256.bind(cached.openRead()).first).toString() == hash) {
          return cached;
        }
      } else if (type != FileSystemEntityType.notFound) {
        throw StateError('Invalid offline file.');
      }
      if (offer.preparedOnly) {
        offer.needsSync = true;
        throw StateError('Sync this track first.');
      }
    }

    if (!valid()) throw StateError('Transfer cancelled.');
    // Cleanup only owns unique temporary files, never a shared cache path.
    final file =
        File(p.join(inbox.path, '${_id()}${offer.sync ? '.part' : extension}'));
    offer.files.add(file);
    final output = await file.open(mode: FileMode.writeOnly);
    try {
      var offset = 0;
      while (offset < size) {
        if (!valid()) throw StateError('Transfer cancelled.');
        final chunk = await link.call(
            offer.peer.id, 'media', {'cap': entry['cap'], 'offset': offset});
        final bytes = base64Decode(chunk['data'] as String);
        if (!valid() ||
            chunk['offset'] != offset ||
            bytes.isEmpty ||
            bytes.length > 256 * 1024 ||
            offset + bytes.length > size) {
          throw const FormatException();
        }
        await output.writeFrom(bytes);
        offset += bytes.length;
        offer.bytes += bytes.length;
        _notify();
      }
      await output.flush();
    } finally {
      await output.close();
    }
    final digest = await sha256.bind(file.openRead()).first;
    if ('$digest' != hash || !valid()) {
      throw StateError('Media verification failed.');
    }
    if (!offer.sync) return file;
    // Publish atomically after closing and verifying. Complete tracks survive
    // a later failure in the batch and can be reused on the next attempt.
    final result = await file.rename(cached.path);
    offer.files.remove(file);
    return result;
  }

  Future<void> accept(DeviceOffer offer) async {
    if (offer.state != 'approval' ||
        !identical(_offers[offer.id], offer) ||
        !_has(offer.peer) ||
        DateTime.now().isAfter(offer.expires)) {
      return;
    }
    offer.state = 'preparing';
    _notify();
    bool valid(String state) =>
        _has(offer.peer) &&
        offer.state == state &&
        DateTime.now().isBefore(offer.expires) &&
        offer.intent?.call() != false;
    try {
      // Sync must not reserve a playback intent, cancel a local transport
      // command or invalidate focus recovery while files are being prepared.
      if (!offer.sync) {
        final context = <String, dynamic>{};
        await command('devicePrepare', {'result': context});
        offer.intent = context['accepts'] as bool Function();
      }
      if (!valid('preparing')) throw StateError('Transfer cancelled.');
      offer.state = 'receiving';
      _notify();
      await inbox.create(recursive: true);
      if (await FileSystemEntity.type(inbox.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw StateError('Invalid inbox.');
      }
      final tracks = <TrackItem>[];
      final verified = <String, File>{};
      for (final entry in offer.entries) {
        if (!valid('receiving')) throw StateError('Transfer cancelled.');
        MediaSource source;
        if (entry['remote'] != null) {
          source = MediaSource.fromJson(
              Map<String, dynamic>.from(entry['remote'] as Map));
        } else {
          final key =
              "${entry['sha256']}:${entry['size']}${entry['extension']}";
          final file = verified[key] ??
              await _receiveFile(offer, entry, () => valid('receiving'));
          if (offer.sync || offer.preparedOnly) verified[key] = file;
          source = MediaSource.localFile(file.path);
        }
        tracks.add(TrackItem.fromSource(
            source,
            entry['title'] as String? ?? 'Received track',
            0,
            entry['artist'] as String? ?? '',
            entry['album'] as String? ?? '',
            false,
            entry['libraryId'] as String?));
      }
      if (!valid('receiving')) throw StateError('Transfer cancelled.');
      if (offer.sync) {
        final present = player.tracks.map((t) => t.locator).toSet();
        tracks.removeWhere((t) => !present.add(t.locator));
      }
      offer.tracks = tracks;
      if (offer.handoff) {
        offer.state = 'ready';
        message = 'Files verified. Waiting for the source to pause.';
      } else {
        offer.state = 'committing';
        if (tracks.isNotEmpty) {
          offer.mayReferenceFiles = true;
          await command('deviceAppend',
              {'tracks': tracks, '_deviceAccepts': () => valid('committing')});
          if (player.error != null ||
              !valid('committing') ||
              (offer.sync &&
                  tracks.any((t) =>
                      !player.tracks.any((q) => q.locator == t.locator)))) {
            throw StateError('Queue changed.');
          }
        }
        offer.state = 'done';
        message = offer.sync
            ? 'Tracks available offline.'
            : 'Received tracks added to the queue.';
      }
    } catch (_) {
      offer.state = 'cancelled';
      message = offer.needsSync
          ? 'Offline file missing or damaged. Sync the tracks first.'
          : 'Transfer cancelled or failed. The source can send again.';
      await _clean(offer);
    }
    _notify();
  }

  Future<void> reject(DeviceOffer offer) async {
    if (offer.state == 'done' || offer.state == 'committing') return;
    offer.state = 'cancelled';
    await _clean(offer);
    _notify();
  }

  Future<void> _clean(DeviceOffer offer) async {
    if (offer.mayReferenceFiles) return;
    for (final file in List.of(offer.files)) {
      if (player.tracks.any((t) => t.source.locator == file.path)) continue;
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {/* retry on expiry */}
    }
  }

  Future<void> send(DevicePeer peer, List<int> indices,
      {bool handoff = false,
      bool sync = false,
      bool preparedOnly = false}) async {
    handoff = handoff || preparedOnly;
    if (sync && handoff) {
      throw StateError('Prepare offline files separately from handoff.');
    }
    if (sending) throw StateError('A transfer is already running.');
    if (!_has(peer) ||
        !peer.permissions.contains(DeviceLinkPermission.receive) ||
        !peer.permissions.contains(DeviceLinkPermission.share)) {
      throw StateError('Pair with receive and share permissions.');
    }
    final queue = List<TrackItem>.of(player.tracks);
    if (indices.isEmpty ||
        indices.length > 100 ||
        indices.any((i) => i < 0 || i >= queue.length)) {
      throw StateError('Choose 1–100 queue entries.');
    }
    indices = List.of(indices);
    final single = handoff && indices.length == 1 && queue.length > 1;
    if (handoff &&
        !(preparedOnly && single && indices.single == player.currentIndex) &&
        !listEquals(indices, List.generate(queue.length, (i) => i))) {
      throw StateError('Hand off the queue or the prepared current track.');
    }
    if (indices.any((i) => queue[i].source.isDeviceStream)) {
      throw StateError('Temporary device streams cannot be shared.');
    }
    if (indices.any((i) => DeviceCatalog.isKaraokeAsset(queue[i].locator))) {
      throw StateError(
          'Use an exported WAV or karaoke package to share this track.');
    }
    if (sync) {
      indices.removeWhere((i) => queue[i].source.isRemote);
      if (indices.isEmpty) throw StateError('Choose local tracks to sync.');
    }
    sending = true;
    sentBytes = totalBytes = 0;
    message =
        preparedOnly ? 'Checking prepared tracks.' : 'Preparing transfer.';
    final caps = <String>[];
    String? transfer;
    var needsSync = false;
    _notify();
    try {
      final entries = <Map<String, dynamic>>[];
      final digests = <String, String>{};
      final unique = <String>{};
      var total = 0;
      for (final i in indices) {
        if (!_has(peer)) throw StateError('Device disconnected.');
        final track = queue[i];
        final entry = <String, dynamic>{
          'title': DeviceCatalog.display(track.title),
          'artist': DeviceCatalog.display(track.artist),
          'album': DeviceCatalog.display(track.album),
          if (!sync && !preparedOnly) 'libraryId': track.libraryId
        };
        if (track.source.isRemote) {
          entry['remote'] = track.source.toJson();
        } else {
          final file = File(track.source.locator);
          final ext = p.extension(file.path).toLowerCase();
          final size = await file.length();
          if (!PlayerController.extensions.contains(ext) ||
              size <= 0 ||
              size > 512 * 1024 * 1024) {
            throw StateError('Media transfer size or format is unsupported.');
          }
          final digest = digests[file.path] ??=
              (await sha256.bind(file.openRead()).first).toString();
          if (!_has(peer)) throw StateError('Device disconnected.');
          if (sync && !unique.add('$digest$ext')) continue;
          total += size;
          if (total > 1024 * 1024 * 1024) {
            throw StateError('Transfer exceeds 1 GiB.');
          }
          if (!preparedOnly) {
            final cap = _id();
            final handle = await file.open();
            _shared[cap] = _SharedFile(peer, handle, size);
            caps.add(cap);
            entry['cap'] = cap;
            totalBytes = total;
          }
          entry.addAll({'extension': ext, 'size': size, 'sha256': digest});
        }
        entries.add(entry);
      }
      if (!_has(peer)) throw StateError('Device disconnected.');
      final operation = sync
          ? 'offer.sync'
          : preparedOnly
              ? 'offer.prepared'
              : 'offer';
      final offered = await link
          .call(peer.id, operation, {'entries': entries, 'handoff': handoff});
      transfer = offered['id'] as String;
      final deadline = DateTime.now().add(const Duration(minutes: 10));
      while (DateTime.now().isBefore(deadline) && _has(peer)) {
        final state = await link.call(peer.id, 'receive', {'id': transfer});
        if (state['state'] == 'cancelled') {
          needsSync = preparedOnly && state['needsSync'] == true;
          if (needsSync) {
            throw StateError('Sync missing or damaged tracks first.');
          }
          throw StateError('Transfer declined or cancelled.');
        }
        if (!handoff && state['state'] == 'done') {
          message = sync
              ? 'Local tracks ready offline. $sentBytes bytes sent.'
              : 'Queue sent.';
          return;
        }
        if (handoff && state['state'] == 'ready') {
          final result = <String, dynamic>{};
          await command('deviceDepart', {
            'paths': queue.map((t) => t.path).toList(),
            '_deviceAccepts': () =>
                _has(peer) &&
                (!single || player.playback.path == queue[indices.single].path),
            'result': result
          });
          final actual = result['playback'] as Playback?;
          final departureValid = result['accepts'] as bool Function()?;
          if (actual == null ||
              player.error != null ||
              departureValid?.call() != true ||
              !_has(peer)) {
            throw StateError('Source changed before handoff.');
          }
          final index = indices.indexWhere((i) => queue[i].path == actual.path);
          if (index < 0) throw StateError('Source changed before handoff.');
          // No automatic resume after an ambiguous response: the remote device
          // may already have started. Source remains paused, with its queue.
          final done = await link.call(peer.id, 'commit', {
            'id': transfer,
            'index': index,
            'positionMs': actual.positionMs,
            'status': actual.status
          });
          if (done['state'] != 'done') {
            throw StateError('Handoff not confirmed.');
          }
          message = 'Playback handed off. This device is paused.';
          return;
        }
        message = preparedOnly
            ? 'Waiting for approval and offline file verification.'
            : 'Waiting for approval / transfer ($sentBytes bytes).';
        _notify();
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      throw StateError('Transfer expired.');
    } catch (_) {
      message = needsSync
          ? 'Sync missing or damaged tracks first.'
          : 'Transfer was not confirmed. Check both players before resuming.';
      if (transfer != null && _has(peer)) {
        try {
          await link.call(peer.id, 'receive', {'id': transfer, 'cancel': true});
        } catch (_) {}
      }
      rethrow;
    } finally {
      final handles = caps.map(_shared.remove).toList();
      await _reads;
      for (final cap in handles) {
        try {
          await cap?.file.close();
        } catch (_) {}
      }
      sending = false;
      _notify();
    }
  }

  Future<void> close() async {
    await link.stop();
    for (final offer in _offers.values) {
      await _clean(offer);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry.cancel();
    remote.leave();
    music.dispose();
    link.removeListener(_linkChanged);
    unawaited(close());
    link.dispose();
    super.dispose();
  }
}
