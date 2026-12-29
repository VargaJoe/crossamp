// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'lyrics.dart';

class KaraokeSong {
  const KaraokeSong({
    required this.recordingId,
    required this.assetId,
    required this.sheet,
    required this.delayMs,
    required this.lyricName,
  });

  /// Content identity of the entire recording, independent of queue occurrence
  /// and file path. Identical bytes at two paths intentionally share lyrics.
  final String recordingId;
  final String assetId;
  final LyricSheet sheet;

  /// Positive user delay displays lyrics later. Separate from imported offset.
  final int delayMs;
  final String lyricName;

  Map<String, dynamic> toJson() => {
        'recordingId': recordingId,
        'assetId': assetId,
        'sheet': sheet.toJson(),
        'delayMs': delayMs,
        'lyricName': lyricName,
      };
}

class KaraokeCancelledException implements Exception {
  const KaraokeCancelledException();

  @override
  String toString() => 'Karaoke operation cancelled.';
}

/// A cancelled token cannot be reused. An active recording worker stops after
/// its bounded read and closes the file before acknowledging cancellation.
class KaraokeCancellationToken {
  bool _cancelled = false;
  final _listeners = <void Function()>{};
  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in _listeners.toList()) {
      listener();
    }
    _listeners.clear();
  }

  void _check() {
    if (_cancelled) throw const KaraokeCancelledException();
  }

  void Function() _listen(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
    return () => _listeners.remove(listener);
  }
}

/// Single-writer, app-private karaoke storage under `root/karaoke-v1`.
///
/// Originals are immutable, content-addressed UTF-8 assets. Each update commits
/// a new small record by a same-directory rename after flushing a staging file.
/// A restart ignores incomplete staging files and falls back from a damaged
/// revision to the previous intact one. Existing player/library files are never
/// read or rewritten. No operation starts playback or changes recording bytes.
class KaraokeRepository {
  KaraokeRepository(Directory root)
      : _directory = Directory(p.join(root.path, 'karaoke-v1'));

  static const maxDelayMs = 10000;
  static const delayStepMs = 50;
  static const _recordLimit = 8192;
  static final _identity = RegExp(r'^sha256:[a-f0-9]{64}$');
  static final _recordName = RegExp(r'^([a-f0-9]{64})\.(\d+)\.json$');

  final Directory _directory;
  Directory get _assets => Directory(p.join(_directory.path, 'assets'));
  Directory get _recordDirectory =>
      Directory(p.join(_directory.path, 'recordings'));
  final _records = <String, List<_Record>>{};
  final _highestRevision = <String, int>{};
  final Map<String, _Fingerprint> _paths = <String, _Fingerprint>{};
  final Map<String, _CachedSheet> _sheets = <String, _CachedSheet>{};
  final _random = Random.secure();
  Future<void> _tail = Future.value();
  bool _initialized = false;

  static int normalizeDelay(int delayMs) =>
      ((delayMs.clamp(-maxDelayMs, maxDelayMs) / delayStepMs).round() *
          delayStepMs);

  Future<void> initialize() => _serial(_ensureInitialized);

  Future<KaraokeSong?> lookup(String recordingPath,
          {KaraokeCancellationToken? cancellation}) =>
      _serial(() async {
        cancellation?._check();
        await _ensureInitialized();
        final fingerprint = await _fingerprint(recordingPath, cancellation);
        cancellation?._check();
        final song = await _loadSong(fingerprint.id);
        cancellation?._check();
        return song;
      });

  Future<KaraokeSong> importLyrics(
          String recordingPath, List<int> bytes, String lyricName,
          {KaraokeCancellationToken? cancellation}) =>
      _storeLyrics(recordingPath, bytes, lyricName, cancellation: cancellation);

  Future<KaraokeSong> saveEditedLyrics(String recordingPath, String text,
          {required String? recordingId,
          required String? assetId,
          required KaraokeCancellationToken cancellation}) =>
      _storeLyrics(recordingPath, utf8.encode(text), 'lyrics-edited.lrc',
          expected: (recordingId: recordingId, assetId: assetId),
          cancellation: cancellation);

  Future<KaraokeSong> _storeLyrics(
      String recordingPath, List<int> bytes, String lyricName,
      {({String? recordingId, String? assetId})? expected,
      KaraokeCancellationToken? cancellation}) {
    // Snapshot at the API boundary: callers can release or reuse their buffer.
    if (bytes.length > LyricSheet.maxBytes) {
      return Future.error(
          const FormatException('Lyrics exceed the 1 MiB UTF-8 limit.'));
    }
    final original = List<int>.of(bytes, growable: false);
    return _serial(() async {
      cancellation?._check();
      final sheet = LyricSheet.parse(original);
      final name = expected != null && !sheet.timed
          ? 'lyrics-edited.txt'
          : p.basename(lyricName);
      if (utf8.encode(name).length > 1024) {
        throw const FormatException('The lyric filename is too long.');
      }
      await _ensureInitialized();
      final fingerprint = await _fingerprint(recordingPath, cancellation);
      cancellation?._check();
      final previous = await _loadSong(fingerprint.id);
      if (expected != null &&
          ((expected.recordingId != null &&
                  expected.recordingId != fingerprint.id) ||
              expected.assetId != previous?.assetId)) {
        throw StateError(
            'The recording or its lyrics changed. Reopen the editor.');
      }
      final assetId = 'sha256:${sha256.convert(original)}';
      await _storeAsset(assetId, original, sheet);
      cancellation?._check();
      final record = _nextRecord(
        recordingId: fingerprint.id,
        assetId: assetId,
        delayMs: previous?.delayMs ?? 0,
        lyricName: name.isEmpty ? 'Lyrics' : name,
      );
      await _commit(record, cancellation: cancellation);
      return _song(record, sheet);
    });
  }

  Future<KaraokeSong> setDelay(String recordingId, int delayMs) =>
      _serial(() async {
        if (!_identity.hasMatch(recordingId)) {
          throw ArgumentError.value(recordingId, 'recordingId');
        }
        await _ensureInitialized();
        final previous = await _loadSong(recordingId);
        if (previous == null) throw StateError('No lyrics for this recording.');
        final normalized = normalizeDelay(delayMs);
        if (previous.delayMs == normalized) return previous;
        final record = _nextRecord(
          recordingId: recordingId,
          assetId: previous.assetId,
          delayMs: normalized,
          lyricName: previous.lyricName,
        );
        await _commit(record);
        return _song(record, previous.sheet);
      });

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    await _assets.create(recursive: true);
    await _recordDirectory.create(recursive: true);
    final records = <String, List<_Record>>{};
    await for (final entry in _recordDirectory.list(followLinks: false)) {
      if (entry is! File) continue;
      final filename = _recordName.firstMatch(p.basename(entry.path));
      if (filename == null) continue;
      final revision = int.tryParse(filename[2]!);
      if (revision == null || revision < 1) continue;
      final id = 'sha256:${filename[1]}';
      _highestRevision[id] = max(_highestRevision[id] ?? 0, revision);
      try {
        final bytes = await _readBounded(entry, _recordLimit);
        final value = jsonDecode(utf8.decode(bytes));
        final record = _Record.fromJson(value, entry);
        if (record.recordingId != 'sha256:${filename[1]}' ||
            record.revision.toString() != filename[2]) {
          continue;
        }
        records.putIfAbsent(record.recordingId, () => []).add(record);
      } on FormatException {
        // An interrupted or damaged revision must not hide an older commit.
      } on FileSystemException {
        // A disappearing/unreadable entry is likewise not a valid commit.
      }
    }
    for (final values in records.values) {
      values.sort((a, b) => b.revision.compareTo(a.revision));
    }
    _records
      ..clear()
      ..addAll(records);
    _initialized = true;
  }

  Future<_Fingerprint> _fingerprint(
      String path, KaraokeCancellationToken? cancellation) async {
    cancellation?._check();
    final file = File(p.normalize(File(path).absolute.path));
    final stat = _FileSignature.fromStat(await file.stat(), file.path);
    final cached = _paths.remove(file.path);
    if (cached != null && cached.signature == stat) {
      _paths[file.path] = cached;
      return cached;
    }
    var result = await _hashRecording(file.path, cancellation);
    // Two accepted packages may share identical backing PCM but have different
    // languages or guide tracks. Keep their editable lyric revisions separate.
    final id = p.basename(file.parent.path);
    if (p.equals(file.parent.parent.path,
            p.join(_directory.parent.absolute.path, 'packages')) &&
        p.basename(file.path) == 'backing.wav' &&
        RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) {
      final digest = sha256.convert(utf8.encode('package:$id:${result.id}'));
      result = _Fingerprint('sha256:$digest', result.signature);
    }
    cancellation?._check();
    if (_FileSignature.fromStat(await file.stat(), file.path) !=
        result.signature) {
      throw FileSystemException(
          'Recording changed while its identity was being checked.', file.path);
    }
    _paths[file.path] = result;
    while (_paths.length > 256) {
      _paths.remove(_paths.keys.first);
    }
    return result;
  }

  File _assetFile(String id) =>
      File(p.join(_assets.path, '${id.substring(7)}.utf8'));

  Future<void> _storeAsset(String id, List<int> bytes, LyricSheet sheet) async {
    final file = _assetFile(id);
    if (await file.exists()) {
      final existing = await _readBounded(file, LyricSheet.maxBytes);
      if ('sha256:${sha256.convert(existing)}' != id) {
        throw const FormatException('A stored lyric original is damaged.');
      }
    } else {
      await _atomicNewFile(file, bytes);
    }
    _cacheSheet(id, sheet, await file.stat());
  }

  Future<LyricSheet> _loadSheet(String assetId) async {
    final file = _assetFile(assetId);
    final signature = _FileSignature.fromStat(await file.stat(), file.path);
    final cached = _sheets.remove(assetId);
    if (cached != null && cached.signature == signature) {
      _sheets[assetId] = cached;
      return cached.sheet;
    }
    final bytes = await _readBounded(file, LyricSheet.maxBytes);
    if ('sha256:${sha256.convert(bytes)}' != assetId) {
      throw const FormatException('A stored lyric original is damaged.');
    }
    final sheet = LyricSheet.parse(bytes);
    final after = await file.stat();
    if (_FileSignature.fromStat(after, file.path) != signature) {
      throw const FormatException(
          'A stored lyric original changed while read.');
    }
    _cacheSheet(assetId, sheet, after);
    return sheet;
  }

  void _cacheSheet(String id, LyricSheet sheet, FileStat stat) {
    _sheets.remove(id);
    _sheets[id] = _CachedSheet(sheet, _FileSignature.fromStat(stat, id));
    while (_sheets.length > 16) {
      _sheets.remove(_sheets.keys.first);
    }
  }

  Future<KaraokeSong?> _loadSong(String id) async {
    final records = _records[id];
    if (records == null || records.isEmpty) return null;
    for (final record in records) {
      try {
        return _song(record, await _loadSheet(record.assetId));
      } on FileSystemException {
        // Prefer the prior accepted original if the latest asset is absent.
      } on FormatException {
        // Corruption is not permission to overwrite an accepted original.
      }
    }
    throw const FormatException('No intact lyric original for this recording.');
  }

  KaraokeSong _song(_Record record, LyricSheet sheet) => KaraokeSong(
        recordingId: record.recordingId,
        assetId: record.assetId,
        sheet: sheet,
        delayMs: record.delayMs,
        lyricName: record.lyricName,
      );

  _Record _nextRecord({
    required String recordingId,
    required String assetId,
    required int delayMs,
    required String lyricName,
  }) {
    final revision = (_highestRevision[recordingId] ?? 0) + 1;
    return _Record(
      recordingId: recordingId,
      assetId: assetId,
      delayMs: delayMs,
      lyricName: lyricName,
      revision: revision,
      file: File(p.join(
          _recordDirectory.path, '${recordingId.substring(7)}.$revision.json')),
    );
  }

  Future<void> _commit(_Record record,
      {KaraokeCancellationToken? cancellation}) async {
    await _atomicNewFile(record.file, utf8.encode(jsonEncode(record.toJson())),
        cancellation: cancellation);
    final records = _records.putIfAbsent(record.recordingId, () => []);
    records.insert(0, record);
    _highestRevision[record.recordingId] = record.revision;
    // Keep two previous commits for recovery, without accumulating a new record
    // forever for every 50 ms delay adjustment. Originals are never pruned.
    // Also keep the newest reference to each previously accepted original.
    final retainedAssets = records.take(3).map((r) => r.assetId).toSet();
    var index = 3;
    while (index < records.length) {
      final old = records[index];
      if (retainedAssets.add(old.assetId)) {
        index++;
        continue;
      }
      try {
        await old.file.delete();
        records.removeAt(index);
      } on FileSystemException {
        break; // A committed update succeeds even if housekeeping is denied.
      }
    }
  }

  Future<void> _atomicNewFile(File target, List<int> bytes,
      {KaraokeCancellationToken? cancellation}) async {
    if (await target.exists()) {
      throw StateError('Karaoke storage already has this revision.');
    }
    final nonce = List.generate(4, (_) => _random.nextInt(1 << 32))
        .map((n) => n.toRadixString(16).padLeft(8, '0'))
        .join();
    final temporary = File('${target.path}.$nonce.tmp');
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      // This repository has one serialized writer. Unique destinations avoid
      // deleting the last accepted record before a Windows rename succeeds.
      if (await target.exists()) {
        throw StateError('Karaoke storage has another active writer.');
      }
      cancellation?._check();
      await temporary.rename(target.path);
    } finally {
      try {
        if (await temporary.exists()) await temporary.delete();
      } on FileSystemException {
        // Staging files are never considered commits on the next startup.
      }
    }
  }
}

class _Record {
  const _Record({
    required this.recordingId,
    required this.assetId,
    required this.delayMs,
    required this.lyricName,
    required this.revision,
    required this.file,
  });

  final String recordingId, assetId, lyricName;
  final int delayMs, revision;
  final File file;

  factory _Record.fromJson(Object? value, File file) {
    if (value is! Map<String, dynamic> ||
        value['version'] != 1 ||
        value['recordingId'] is! String ||
        !KaraokeRepository._identity.hasMatch(value['recordingId'] as String) ||
        value['assetId'] is! String ||
        !KaraokeRepository._identity.hasMatch(value['assetId'] as String) ||
        value['lyricName'] is! String ||
        utf8.encode(value['lyricName'] as String).length > 1024 ||
        value['delayMs'] is! int ||
        (value['delayMs'] as int).abs() > KaraokeRepository.maxDelayMs ||
        (value['delayMs'] as int) % KaraokeRepository.delayStepMs != 0 ||
        value['revision'] is! int ||
        (value['revision'] as int) < 1) {
      throw const FormatException('Unsupported karaoke recording record.');
    }
    return _Record(
      recordingId: value['recordingId'] as String,
      assetId: value['assetId'] as String,
      delayMs: value['delayMs'] as int,
      lyricName: value['lyricName'] as String,
      revision: value['revision'] as int,
      file: file,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'recordingId': recordingId,
        'assetId': assetId,
        'lyricName': lyricName,
        'delayMs': delayMs,
        'revision': revision,
      };
}

class _CachedSheet {
  const _CachedSheet(this.sheet, this.signature);
  final LyricSheet sheet;
  final _FileSignature signature;
}

class _Fingerprint {
  const _Fingerprint(this.id, this.signature);
  final String id;
  final _FileSignature signature;
}

class _FileSignature {
  const _FileSignature(this.size, this.modified, this.changed, this.mode);
  factory _FileSignature.fromStat(FileStat stat, String path) {
    if (stat.type != FileSystemEntityType.file) {
      throw FileSystemException('A local recording file is required.', path);
    }
    return _FileSignature(stat.size, stat.modified.microsecondsSinceEpoch,
        stat.changed.microsecondsSinceEpoch, stat.mode);
  }
  final int size, modified, changed, mode;

  @override
  bool operator ==(Object other) =>
      other is _FileSignature &&
      size == other.size &&
      modified == other.modified &&
      changed == other.changed &&
      mode == other.mode;

  @override
  int get hashCode => Object.hash(size, modified, changed, mode);
}

Future<List<int>> _readBounded(File file, int maximum) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (builder.length + chunk.length > maximum) {
      throw const FormatException('Stored karaoke file exceeds its limit.');
    }
    builder.add(chunk);
  }
  return builder.takeBytes();
}

class _HashRequest {
  const _HashRequest(this.path, this.reply);
  final String path;
  final SendPort reply;
}

Future<_Fingerprint> _hashRecording(
    String path, KaraokeCancellationToken? cancellation) async {
  cancellation?._check();
  final port = ReceivePort();
  final result = Completer<_Fingerprint>();
  // Worker errors may complete while Isolate.spawn is still awaited.
  result.future.ignore();
  Isolate? worker;
  SendPort? cancelPort;
  var cancelRequested = false;
  final subscription = port.listen((Object? message) {
    if (result.isCompleted) return;
    if (message is List && message.length == 2 && message[0] == 'ready') {
      cancelPort = message[1] as SendPort;
      if (cancelRequested) cancelPort!.send(null);
    } else if (message is List &&
        message.isNotEmpty &&
        message[0] == 'cancelled') {
      result.completeError(const KaraokeCancelledException());
    } else if (message is List && message.length == 6 && message[0] == 'ok') {
      if (cancelRequested) {
        result.completeError(const KaraokeCancelledException());
        return;
      }
      result.complete(_Fingerprint(
          message[1] as String,
          _FileSignature(message[2] as int, message[3] as int,
              message[4] as int, message[5] as int)));
    } else {
      result.completeError(FileSystemException(
          message is List && message.length >= 2
              ? message[1].toString()
              : 'Recording identity worker exited without a result.',
          path));
    }
  });
  final removeListener = cancellation?._listen(() {
    cancelRequested = true;
    cancelPort?.send(null);
  });
  try {
    worker = await Isolate.spawn(_hashWorker, _HashRequest(path, port.sendPort),
        onError: port.sendPort, onExit: port.sendPort, errorsAreFatal: true);
    return await result.future;
  } finally {
    removeListener?.call();
    worker?.kill(priority: Isolate.immediate);
    await subscription.cancel();
    port.close();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// Only one 64 KiB recording chunk is held at a time, outside the UI isolate.
Future<void> _hashWorker(_HashRequest request) async {
  final cancelPort = ReceivePort();
  var cancelled = false;
  final subscription = cancelPort.listen((_) => cancelled = true);
  request.reply.send(['ready', cancelPort.sendPort]);
  RandomAccessFile? handle;
  List<Object> response;
  try {
    final file = File(request.path);
    final before = _FileSignature.fromStat(await file.stat(), request.path);
    handle = await file.open();
    if (await handle.length() != before.size) {
      throw const FileSystemException('Recording changed before hashing.');
    }
    final digest = _DigestSink();
    final sink = sha256.startChunkedConversion(digest);
    var read = 0;
    while (true) {
      if (cancelled) throw const KaraokeCancelledException();
      final chunk = await handle.read(64 * 1024);
      if (cancelled) throw const KaraokeCancelledException();
      if (chunk.isEmpty) break;
      sink.add(chunk);
      read += chunk.length;
      if (read > before.size) {
        throw const FileSystemException('Recording changed during hashing.');
      }
    }
    sink.close();
    final after = _FileSignature.fromStat(await file.stat(), request.path);
    if (before != after ||
        read != before.size ||
        await handle.length() != before.size) {
      throw const FileSystemException('Recording changed during hashing.');
    }
    response = [
      'ok',
      'sha256:${digest.value}',
      after.size,
      after.modified,
      after.changed,
      after.mode,
    ];
  } catch (error) {
    response = error is KaraokeCancelledException
        ? ['cancelled']
        : ['error', error.toString()];
  } finally {
    await handle?.close();
    await subscription.cancel();
    cancelPort.close();
  }
  request.reply.send(response);
}
