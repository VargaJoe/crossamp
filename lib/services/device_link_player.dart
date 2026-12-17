// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'device_link.dart';
import 'player_controller.dart';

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
    if (item['queueId'] != null &&
        (item['queueId'] is! String ||
            !RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(item['queueId']))) {
      throw const FormatException();
    }
  }
  return state;
}

class DeviceOffer {
  DeviceOffer(this.id, this.peer, this.entries, this.handoff);
  final String id;
  final DevicePeer peer;
  final List<Map<String, dynamic>> entries;
  final bool handoff;
  String state = 'approval';
  int bytes = 0;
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
      required String name}) {
    link = DeviceLink(deviceName: name, onRequest: _request);
    link.addListener(_linkChanged);
    _expiry = Timer.periodic(const Duration(seconds: 10), (_) => _expire());
  }
  final PlayerController player;
  final Future<void> Function(String, Map<String, dynamic>) command;
  final Directory inbox;
  late final DeviceLink link;
  final Map<String, _SharedFile> _shared = {};
  final Map<String, DeviceOffer> _offers = {};
  final Map<String, String> _remoteQueueIds = {};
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

  Map<String, dynamic> _state() {
    final current = player.tracks.map((t) => t.path).toSet();
    _remoteQueueIds.removeWhere((path, _) => !current.contains(path));
    return {
      'status': player.playback.status,
      'positionMs': player.playback.positionMs,
      'durationMs': player.playback.durationMs,
      'volume': player.playback.volume,
      'index': player.currentIndex,
      'queue': [
        for (final t in player.tracks.take(200))
          {
            'queueId': _remoteQueueIds.putIfAbsent(t.path, _id),
            'title': t.title,
            'artist': t.artist,
            'album': t.album,
            'libraryId': t.libraryId,
            'live': t.source.isLive,
          }
      ],
    };
  }

  Future<Map<String, dynamic>> _request(DevicePeer peer, String op,
      Map<String, dynamic> args, bool Function() authorized) async {
    bool accepts() => _has(peer) && authorized();
    if (!accepts()) throw StateError('Device disconnected.');
    switch (op) {
      case 'state':
        await player.pollNow();
        return _state();
      case 'command':
        final action = args['op'];
        final values = <String, dynamic>{
          '_deviceAccepts': accepts,
          'system': true
        };
        if (['play', 'playPause', 'pause', 'stop', 'next', 'previous']
            .contains(action)) {
          // Exact transport allowlist, never the general application command API.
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
            if (!source.isRemote) throw const FormatException();
          } else {
            if (e['size'] is! int ||
                e['size'] <= 0 ||
                e['size'] > 512 * 1024 * 1024 ||
                e['cap'] is! String ||
                !RegExp(r'^[a-f0-9]{48}$').hasMatch(e['cap']) ||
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
        final offer =
            DeviceOffer(_id(), peer, entries, args['handoff'] == true);
        _offers[offer.id] = offer;
        message =
            'Incoming ${offer.handoff ? 'handoff' : 'queue'} needs approval.';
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
        if (!accepts()) throw StateError('Media access revoked.');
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
        return {'state': offer.state, 'bytes': offer.bytes};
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
        await command('deviceResume', {
          'tracks': offer.tracks,
          'index': index,
          'ms': position,
          'status': status,
          '_deviceAccepts': () =>
              accepts() && offer.intent!.call() && offer.state == 'committing'
        });
        if (player.error != null || !accepts() || !offer.intent!.call()) {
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

  Future<void> accept(DeviceOffer offer) async {
    if (offer.state != 'approval' || !_has(offer.peer)) return;
    offer.state = 'preparing';
    _notify();
    final context = <String, dynamic>{};
    await command('devicePrepare', {'result': context});
    if (!_has(offer.peer) || offer.state != 'preparing') return;
    offer.intent = context['accepts'] as bool Function();
    bool valid() =>
        _has(offer.peer) && offer.intent!.call() && offer.state == 'receiving';
    offer.state = 'receiving';
    _notify();
    try {
      await inbox.create(recursive: true);
      final tracks = <TrackItem>[];
      for (final entry in offer.entries) {
        if (!valid()) throw StateError('Transfer cancelled.');
        MediaSource source;
        if (entry['remote'] != null) {
          source = MediaSource.fromJson(
              Map<String, dynamic>.from(entry['remote'] as Map));
        } else {
          final file =
              File(p.join(inbox.path, '${_id()}${entry['extension']}'));
          offer.files.add(file);
          final output = await file.open(mode: FileMode.writeOnly);
          try {
            var offset = 0;
            while (offset < entry['size']) {
              if (!valid()) throw StateError('Transfer cancelled.');
              final chunk = await link.call(offer.peer.id, 'media',
                  {'cap': entry['cap'], 'offset': offset});
              final bytes = base64Decode(chunk['data'] as String);
              if (!valid() ||
                  chunk['offset'] != offset ||
                  bytes.isEmpty ||
                  bytes.length > 256 * 1024 ||
                  offset + bytes.length > entry['size']) {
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
          if ('$digest' != entry['sha256'] || !valid()) {
            throw StateError('Media verification failed.');
          }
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
      if (!valid()) throw StateError('Transfer cancelled.');
      offer.tracks = tracks;
      if (offer.handoff) {
        offer.state = 'ready';
        message = 'Files verified. Waiting for the source to pause.';
      } else {
        offer.state = 'committing';
        offer.mayReferenceFiles = true;
        await command('deviceAppend', {
          'tracks': tracks,
          '_deviceAccepts': () =>
              _has(offer.peer) &&
              offer.intent!.call() &&
              offer.state == 'committing'
        });
        if (player.error != null ||
            !_has(offer.peer) ||
            !offer.intent!.call()) {
          throw StateError('Queue changed.');
        }
        offer.state = 'done';
        message = 'Received tracks added to the queue.';
      }
    } catch (_) {
      offer.state = 'cancelled';
      message = 'Transfer cancelled or failed. The source can send again.';
      // Keep complete files if a commit could have published their paths.
      if (offer.tracks.isEmpty) await _clean(offer);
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
    for (final file in offer.files) {
      if (player.tracks.any((t) => t.source.locator == file.path)) continue;
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {/* retry on expiry */}
    }
  }

  Future<void> send(DevicePeer peer, List<int> indices,
      {bool handoff = false}) async {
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
    if (handoff &&
        !listEquals(indices, List.generate(queue.length, (i) => i))) {
      throw StateError('A handoff sends the complete queue.');
    }
    sending = true;
    final caps = <String>[];
    String? transfer;
    _notify();
    try {
      final entries = <Map<String, dynamic>>[];
      var total = 0;
      for (final i in indices) {
        if (!_has(peer)) throw StateError('Device disconnected.');
        final track = queue[i];
        final entry = <String, dynamic>{
          'title': track.title,
          'artist': track.artist,
          'album': track.album,
          'libraryId': track.libraryId
        };
        if (track.source.isRemote) {
          entry['remote'] = track.source.toJson();
        } else {
          final file = File(track.source.locator);
          final ext = p.extension(file.path).toLowerCase();
          final size = await file.length();
          total += size;
          if (!PlayerController.extensions.contains(ext) ||
              size <= 0 ||
              size > 512 * 1024 * 1024 ||
              total > 1024 * 1024 * 1024) {
            throw StateError('Media transfer size or format is unsupported.');
          }
          final digest = await sha256.bind(file.openRead()).first;
          final cap = _id();
          final handle = await file.open();
          _shared[cap] = _SharedFile(peer, handle, size);
          caps.add(cap);
          entry.addAll({
            'cap': cap,
            'extension': ext,
            'size': size,
            'sha256': '$digest'
          });
        }
        entries.add(entry);
      }
      final offered = await link
          .call(peer.id, 'offer', {'entries': entries, 'handoff': handoff});
      transfer = offered['id'] as String;
      final deadline = DateTime.now().add(const Duration(minutes: 10));
      while (DateTime.now().isBefore(deadline) && _has(peer)) {
        final state = await link.call(peer.id, 'receive', {'id': transfer});
        if (state['state'] == 'cancelled') {
          throw StateError('Transfer declined or cancelled.');
        }
        if (!handoff && state['state'] == 'done') {
          message = 'Queue sent.';
          return;
        }
        if (handoff && state['state'] == 'ready') {
          final result = <String, dynamic>{};
          await command('deviceDepart', {
            'paths': queue.map((t) => t.path).toList(),
            '_deviceAccepts': () => _has(peer),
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
          final index = queue.indexWhere((t) => t.path == actual.path);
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
        message =
            'Waiting for approval / transfer (${state['bytes'] ?? 0} bytes).';
        _notify();
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      throw StateError('Transfer expired.');
    } catch (_) {
      message =
          'Transfer was not confirmed. Check both players before resuming.';
      if (transfer != null && _has(peer)) {
        try {
          await link.call(peer.id, 'receive', {'id': transfer, 'cancel': true});
        } catch (_) {}
      }
      rethrow;
    } finally {
      await _reads;
      for (final cap in caps) {
        try {
          await _shared.remove(cap)?.file.close();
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
    link.removeListener(_linkChanged);
    unawaited(close());
    link.dispose();
    super.dispose();
  }
}
