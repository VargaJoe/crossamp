// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'device_link.dart';

const _chunkSize = 256 * 1024;
// Keep the wire maximum compatible with older controllers. A decoder needs
// the header quickly, and can abandon its first connection as soon as it seeks.
const _headerBytes = 16 * 1024;
const _minReadBytes = 32 * 1024;
const _tracksPerPeer = 4;
const _mime = {
  'mp3': 'audio/mpeg',
  'ogg': 'audio/ogg',
  'flac': 'audio/flac',
  'wav': 'audio/wav',
};
final _random = Random.secure();
String _token() =>
    base64UrlEncode(List.generate(24, (_) => _random.nextInt(256)));

const _unavailable = DeviceLinkException('Device stream unavailable.');

/// Issues temporary read capabilities for tracks selected by the authorized
/// catalog handler. Pin the opened file so later path changes cannot redirect
/// an existing capability to another file.
class DeviceStreamHost {
  final _files = <DevicePeer, Map<String, _TrackFile>>{};
  bool _disposed = false;

  Future<Map<String, dynamic>> publish(DevicePeer peer, File file) async {
    final suffix = p.extension(file.path).toLowerCase();
    if (_disposed ||
        suffix.isEmpty ||
        !_mime.containsKey(suffix.substring(1))) {
      throw _unavailable;
    }
    final files = _files.putIfAbsent(peer, () => {});
    final handle = await file.open();
    try {
      final size = await handle.length();
      if (size <= 0 || !identical(_files[peer], files)) throw _unavailable;
      if (files.length >= _tracksPerPeer) {
        files.remove(files.keys.first)!.close();
      }
      final id = _token();
      files[id] = _TrackFile(handle, size);
      return {'id': id, 'size': size, 'extension': suffix.substring(1)};
    } catch (_) {
      await handle.close();
      rethrow;
    }
  }

  Future<Map<String, dynamic>> read(
      DevicePeer peer, Map<String, dynamic> args) async {
    final file = _files[peer]?[args['id']];
    final offset = args['offset'];
    final length = args['length'];
    if (file == null ||
        offset is! int ||
        length is! int ||
        offset < 0 ||
        length <= 0 ||
        length > _chunkSize ||
        offset > file.size - length) {
      throw _unavailable;
    }
    final bytes = await file.read(offset, length);
    if (file.closed || bytes.length != length) throw _unavailable;
    return {'data': base64Encode(bytes)};
  }

  void revokeMissing(List<DevicePeer> peers) {
    _files.removeWhere((peer, files) {
      if (peers.contains(peer)) return false;
      for (final file in files.values) {
        file.close();
      }
      return true;
    });
  }

  void dispose() {
    _disposed = true;
    revokeMissing(const []);
  }
}

class _TrackFile {
  _TrackFile(this.handle, this.size);
  final RandomAccessFile handle;
  final int size;
  bool closed = false;
  Future<void> _tail = Future.value();

  // Seek and read share one cursor, even when a decoder opens a second
  // connection before cancelling its previous request.
  Future<List<int>> read(int offset, int length) {
    final result = _tail.then((_) async {
      if (closed) throw _unavailable;
      await handle.setPosition(offset);
      return handle.read(length);
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  void close() {
    closed = true;
    unawaited(_tail.then((_) => handle.close()).catchError((Object _) {}));
  }
}

typedef DeviceStreamRead = Future<Map<String, dynamic>> Function(
    Map<String, dynamic>);

class _Manifest {
  _Manifest(this.id, this.size, this.mime);
  final String id;
  final int size;
  final String mime;

  factory _Manifest.parse(Map<String, dynamic> manifest) {
    final id = manifest['id'];
    final size = manifest['size'];
    final mime = _mime[manifest['extension']];
    if (id is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(id) ||
        size is! int ||
        size <= 0 ||
        mime == null) {
      throw _unavailable;
    }
    return _Manifest(id, size, mime);
  }
}

class _Route {
  _Route(this.peer, this.manifest, this.read, [this.resolve]);
  final DevicePeer peer;
  final _Manifest? manifest;
  final DeviceStreamRead read;
  final Future<Map<String, dynamic>> Function()? resolve;
  final responses = <HttpResponse>{};

  // A playlist can be much longer than the host's open handle limit. Acquire
  // a fresh capability on demand, including on a replay after eviction.
  Future<_Manifest>? _opening;
  Future<_Manifest> acquire() async {
    if (manifest != null) return manifest!;
    return _opening ??= resolve!().then(_Manifest.parse);
  }

  Future<Uint8List> fetch(_Manifest file, int offset, int length) async {
    final chunk = await read({
      'id': file.id,
      'offset': offset,
      'length': length,
    });
    final data = chunk['data'];
    if (data is! String || data.length != ((length + 2) ~/ 3) * 4) {
      throw _unavailable;
    }
    final bytes = base64Decode(data);
    if (bytes.length != length) throw _unavailable;
    return bytes;
  }

  void release(HttpResponse response) {
    responses.remove(response);
    if (responses.isEmpty) _opening = null;
  }

  void close() {
    for (final response in responses) {
      unawaited(_finish(response));
    }
    responses.clear();
  }
}

// Only the most recently opened stream retains bytes, never the whole queue.
// Keep the header and a bounded rolling window, including on fast links.
class _ReadWindow {
  _ReadWindow(this.route, this.file);
  final _Route route;
  final _Manifest file;
  final _blocks = <int, Uint8List>{};
  final _pending = <(int, int), Future<Uint8List>>{};

  Future<Uint8List> fetch(int offset, int length) {
    final key = (offset, length);
    return _pending.putIfAbsent(key, () async {
      try {
        final bytes = await route.fetch(file, offset, length);
        // A replacement decoder may need this block even if the socket
        // which requested it closed while it was on the wire.
        remember(offset, bytes);
        return bytes;
      } finally {
        _pending.remove(key);
      }
    });
  }

  void remember(int offset, Uint8List bytes) {
    if (bytes.length < _headerBytes) return;
    _blocks[offset] = bytes;
    while (_blocks.values.fold<int>(0, (n, b) => n + b.length) > 1024 * 1024) {
      _blocks.remove(_blocks.keys.firstWhere((key) => key != 0));
    }
  }

  Uint8List? at(int offset, int end) {
    for (final entry in _blocks.entries) {
      final skip = offset - entry.key;
      if (skip < 0 || skip >= entry.value.length) continue;
      return Uint8List.sublistView(
          entry.value, skip, min(entry.value.length, end - entry.key + 1));
    }
    return null;
  }
}

/// Loopback adapter for the native HTTP decoders. Neither the file path nor
/// its Device Link capability is exposed to the decoder.
class DeviceStreamClient {
  final _routes = <String, _Route>{};
  _ReadWindow? _window;
  Future<HttpServer>? _listener;
  bool _disposed = false;

  Future<String> open(DevicePeer peer, Map<String, dynamic> manifest,
      DeviceStreamRead read) async {
    final route = _Route(peer, _Manifest.parse(manifest), read);
    final previous = _routes.keys.where(
        (key) => _routes[key]!.peer == peer && _routes[key]!.manifest != null);
    if (previous.length >= _tracksPerPeer) {
      _close(_routes.remove(previous.first)!);
    }
    return _register(route, manifest['extension']);
  }

  Future<String> openDeferred(DevicePeer peer,
      Future<Map<String, dynamic>> Function() resolve, DeviceStreamRead read,
      {Map<String, dynamic>? initial}) {
    // At most the current playlist and its replacement while preparing.
    if (_routes.values
            .where((r) => r.peer == peer && r.resolve != null)
            .length >=
        200) {
      throw _unavailable;
    }
    final route = _Route(peer, null, read, resolve);
    if (initial != null) {
      route._opening = Future.value(_Manifest.parse(initial));
    }
    return _register(route, initial?['extension'] ?? 'audio');
  }

  void discard(Iterable<String> urls) {
    for (final url in urls) {
      final route = _routes.remove(Uri.parse(url).path);
      if (route != null) _close(route);
    }
  }

  void _close(_Route route) {
    if (_window?.route == route) _window = null;
    route.close();
  }

  Future<_ReadWindow> _openRead(_Route route, List<String>? range) async {
    final previous = _window;
    if (previous != null &&
        previous.route == route &&
        previous._blocks.isNotEmpty &&
        _range(range, previous.file.size) != null) {
      // Bytes must never turn a revoked stream into an offline copy. Confirm
      // the exact session and file capability before serving a new request.
      try {
        await route.fetch(previous.file, 0, 1);
        return previous;
      } on DeviceLinkException {
        if (_window == previous) _window = null;
        if (route.resolve == null || route.responses.isEmpty) rethrow;
        // A deferred playlist entry may have lost its host handle. Resolve
        // it again through the catalog, without reusing any previous bytes.
      }
    }
    return _ReadWindow(route, await route.acquire());
  }

  Future<String> _register(_Route route, String extension) async {
    if (_disposed) throw _unavailable;
    final path = '/device-stream/${_token()}.$extension';
    _routes[path] = route;
    final listener = _listener ??= _bind();
    try {
      final server = await listener;
      if (!_routes.containsKey(path)) throw _unavailable;
      return 'http://127.0.0.1:${server.port}$path';
    } catch (_) {
      _routes.remove(path)?.close();
      if (_routes.isEmpty && identical(_listener, listener)) _listener = null;
      rethrow;
    }
  }

  Future<HttpServer> _bind() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.idleTimeout = const Duration(seconds: 10);
    server.listen(_serve, onError: (Object _) {});
    return server;
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    final route = _routes[request.uri.path];
    var started = false;
    var cancelled = false;
    void disconnected() {
      cancelled = true;
      route?.release(response);
    }

    unawaited(response.done.then<void>((_) => disconnected(),
        onError: (Object _) => disconnected()));
    try {
      response.persistentConnection = false;
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (route == null ||
          request.uri.hasQuery ||
          request.headers.host != '127.0.0.1') {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
        return;
      }
      final ranges = request.headers[HttpHeaders.rangeHeader];
      // Media3 reopens the same URL on seek and then asks for the target
      // range. Its abandoned socket may still be waiting for a flush. Retire
      // that read before it occupies a slot needed by the next track.
      if (Platform.isAndroid &&
          request.method == 'GET' &&
          (ranges == null ||
              (ranges.length == 1 &&
                  RegExp(r'^bytes=\d+-$').hasMatch(ranges.single)))) {
        route.close();
      }
      final active = _routes.values
          .where((r) => r.peer == route.peer)
          .fold(0, (n, r) => n + r.responses.length);
      if (active >= 3) {
        response.statusCode = HttpStatus.serviceUnavailable;
        return;
      }
      route.responses.add(response);
      final window = request.method == 'HEAD'
          ? _ReadWindow(route, await route.acquire())
          : await _openRead(route, ranges);
      if (cancelled || !route.responses.contains(response)) return;
      final manifest = window.file;
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      final range = _range(ranges, manifest.size);
      if (range == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers
            .set(HttpHeaders.contentRangeHeader, 'bytes */${manifest.size}');
        return;
      }
      final (start, end) = range;
      if (ranges != null) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${manifest.size}');
      }
      response.headers.set(HttpHeaders.contentTypeHeader, manifest.mime);
      response.contentLength = end - start + 1;
      if (request.method == 'HEAD') return;
      _window = window;

      // Wait for socket backpressure before requesting another encrypted
      // chunk. A cancelled seek may leave at most one outstanding RPC.
      var readSize = _minReadBytes;
      for (var offset = start; offset <= end;) {
        var bytes = window.at(offset, end);
        if (bytes == null) {
          // Leave room for a seek or a control request while the decoder
          // probes the beginning of a new range on a slow wireless link.
          final probing = offset - start < 4 * _headerBytes;
          final length =
              min(probing ? _headerBytes : readSize, end - offset + 1);
          final elapsed = Stopwatch()..start();
          bytes = await window.fetch(offset, length);
          if (cancelled || !route.responses.contains(response)) return;
          // Return to full-size reads on fast links to conserve the session's
          // request budget. Each new range starts small again.
          if (!probing && elapsed.elapsedMilliseconds < 100) {
            readSize = min(readSize * 2, _chunkSize);
          } else if (elapsed.elapsedMilliseconds > 300) {
            readSize = max(readSize ~/ 2, _minReadBytes);
          }
        }
        started = true;
        response.add(bytes);
        await response.flush().timeout(const Duration(seconds: 10));
        if (cancelled || !route.responses.contains(response)) return;
        offset += bytes.length;
      }
    } catch (_) {
      if (!started &&
          !cancelled &&
          route?.responses.contains(response) == true) {
        response.statusCode = HttpStatus.badGateway;
        response.headers.removeAll(HttpHeaders.contentRangeHeader);
        response.contentLength = 0;
      }
    } finally {
      route?.release(response);
      await _finish(response);
    }
  }

  void revokeMissing(List<DevicePeer> peers) {
    _routes.removeWhere((_, route) {
      if (peers.contains(route.peer)) return false;
      _close(route);
      return true;
    });
    if (_routes.isEmpty) {
      final listener = _listener;
      _listener = null;
      if (listener != null) {
        unawaited(listener.then<void>((server) async {
          await server.close(force: true);
        }).catchError((Object _) {}));
      }
    }
  }

  void dispose() {
    _disposed = true;
    revokeMissing(const []);
  }
}

Future<void> _finish(HttpResponse response) async {
  try {
    await response.close();
  } catch (_) {
    // The decoder cancelled its request or a remote read was interrupted.
  }
}

// Single inclusive ranges, including open-ended and suffix requests.
(int, int)? _range(List<String>? values, int size) {
  if (values == null) return (0, size - 1);
  if (values.length != 1) return null;
  final match = RegExp(r'^bytes=(\d*)-(\d*)$', caseSensitive: false)
      .firstMatch(values.single);
  if (match == null) return null;
  final start = int.tryParse(match[1]!);
  final end = int.tryParse(match[2]!);
  if (match[1]!.isEmpty) {
    if (end == null || end == 0) return null;
    return (max(0, size - end), size - 1);
  }
  if (start == null || start >= size) return null;
  if (match[2]!.isEmpty) return (start, size - 1);
  if (end == null || end < start) return null;
  return (start, min(size - 1, end));
}
