// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

enum LrclibFailure {
  cancelled,
  disposed,
  invalidRequest,
  notFound,
  rateLimited,
  timeout,
  network,
  invalidResponse,
  unavailable,
}

/// Safe to show in the UI: server text, request URLs and searches are omitted.
class LrclibException implements Exception {
  const LrclibException(this.failure, {this.retryAt, this.statusCode});

  final LrclibFailure failure;
  final DateTime? retryAt;
  final int? statusCode;

  String get message => switch (failure) {
        LrclibFailure.cancelled => 'Lyrics request cancelled.',
        LrclibFailure.disposed => 'Lyrics search has been closed.',
        LrclibFailure.invalidRequest =>
          'Enter a search of 1–512 UTF-8 bytes or choose a valid lyrics result.',
        LrclibFailure.notFound => 'These lyrics are no longer available.',
        LrclibFailure.rateLimited =>
          'LRCLIB is limiting requests. Please wait before searching again.',
        LrclibFailure.timeout => 'LRCLIB took too long to respond. Try again.',
        LrclibFailure.network =>
          'Could not connect to LRCLIB. Check your connection and try again.',
        LrclibFailure.invalidResponse =>
          'LRCLIB returned an unsupported or oversized response.',
        LrclibFailure.unavailable =>
          'LRCLIB is temporarily unavailable. Please try again later.',
      };

  @override
  String toString() =>
      statusCode == null ? message : '$message (HTTP $statusCode)';
}

/// A bounded, validated record. Lyric strings are retained exactly as received.
class LrclibEntry {
  const LrclibEntry({
    required this.id,
    required this.trackName,
    required this.artistName,
    required this.albumName,
    required this.duration,
    required this.instrumental,
    required this.syncedLyrics,
    required this.plainLyrics,
  });

  static const maxLyricBytes = 1024 * 1024;
  static const maxMetadataBytes = 4096;
  static const maxId = 9007199254740991;

  final int id;
  final String trackName;
  final String artistName;
  final String albumName;
  final double duration;
  final bool instrumental;
  final String? syncedLyrics;
  final String? plainLyrics;

  bool get hasSyncedLyrics => syncedLyrics?.trim().isNotEmpty ?? false;
  bool get hasPlainLyrics => plainLyrics?.trim().isNotEmpty ?? false;

  factory LrclibEntry.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) throw _invalidResponse;
    final id = value['id'];
    final duration = value['duration'];
    final instrumental = value['instrumental'];
    if (id is! int ||
        id < 1 ||
        id > maxId ||
        duration is! num ||
        !duration.isFinite ||
        duration < 0 ||
        duration > 86400 ||
        instrumental is! bool) {
      throw _invalidResponse;
    }
    String metadata(String name) =>
        _boundedString(value[name], maxMetadataBytes);
    String? lyrics(String name) {
      if (!value.containsKey(name)) throw _invalidResponse;
      return value[name] == null
          ? null
          : _boundedString(value[name], maxLyricBytes);
    }

    return LrclibEntry(
      id: id,
      trackName: metadata('trackName'),
      artistName: metadata('artistName'),
      albumName: metadata('albumName'),
      duration: duration.toDouble(),
      instrumental: instrumental,
      syncedLyrics: lyrics('syncedLyrics'),
      plainLyrics: lyrics('plainLyrics'),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'trackName': trackName,
        'artistName': artistName,
        'albumName': albumName,
        'duration': duration,
        'instrumental': instrumental,
        'syncedLyrics': syncedLyrics,
        'plainLyrics': plainLyrics,
      };
}

const _invalidResponse = LrclibException(LrclibFailure.invalidResponse);

String _boundedString(Object? value, int limit) {
  if (value is! String || !_validString(value, limit)) throw _invalidResponse;
  return value;
}

// Count UTF-8 bytes without allocating another potentially large buffer. JSON
// permits escaped lone surrogates; reject those rather than silently replacing
// them when the preview is later encoded for private storage.
bool _validString(String value, int limit) {
  var bytes = 0;
  for (var i = 0; i < value.length; i++) {
    final unit = value.codeUnitAt(i);
    if (unit < 0x80) {
      bytes++;
    } else if (unit < 0x800) {
      bytes += 2;
    } else if (unit >= 0xd800 && unit <= 0xdbff) {
      if (++i >= value.length) return false;
      final low = value.codeUnitAt(i);
      if (low < 0xdc00 || low > 0xdfff) return false;
      bytes += 4;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      return false;
    } else {
      bytes += 3;
    }
    if (bytes > limit) return false;
  }
  return true;
}

/// Explicit-search-only LRCLIB access. Requests run sequentially with a 250 ms
/// pause after each response; failures are never retried automatically.
///
/// Production always uses verified HTTPS at lrclib.net. The optional test origin
/// accepts numeric loopback addresses only, without credentials, paths or query.
class LrclibClient {
  LrclibClient({
    Uri? testBaseUri,
    this.timeout = const Duration(seconds: 15),
  }) : _baseUri = _origin(testBaseUri) {
    if (timeout <= Duration.zero || timeout > const Duration(seconds: 15)) {
      throw ArgumentError(
          'LRCLIB timeout must be between zero and 15 seconds.');
    }
  }

  static const userAgent = 'CrossAmp/0.1.0 (https://crossamp.vargajoe.eu/)';
  static const maxResponseBytes = 4 * 1024 * 1024;
  static const maxSearchResults = 20;
  static const requestSpacing = Duration(milliseconds: 250);

  final Duration timeout;
  final Uri _baseUri;
  final _clock = Stopwatch()..start();
  final _pending = <_LrclibRequest<dynamic>>{};
  Future<void> _tail = Future.value();
  int _nextStartMicros = 0;
  DateTime? _retryAt;
  LrclibFailure _cooldownFailure = LrclibFailure.rateLimited;
  int? _cooldownStatusCode;
  bool _disposed = false;

  static Uri _origin(Uri? testOrigin) {
    if (testOrigin == null) return Uri.https('lrclib.net');
    final address = InternetAddress.tryParse(testOrigin.host);
    if (testOrigin.scheme != 'http' ||
        address == null ||
        !address.isLoopback ||
        testOrigin.userInfo.isNotEmpty ||
        testOrigin.hasQuery ||
        testOrigin.hasFragment ||
        (testOrigin.path.isNotEmpty && testOrigin.path != '/') ||
        testOrigin.port < 1) {
      throw ArgumentError(
          'The LRCLIB test origin must be numeric HTTP loopback.');
    }
    return testOrigin.replace(path: '');
  }

  Future<List<LrclibEntry>> search(String query) {
    final text = query.trim();
    if (text.isEmpty ||
        !_validString(text, 512) ||
        text.codeUnits.any((unit) => unit < 32 || unit == 127)) {
      return Future.error(const LrclibException(LrclibFailure.invalidRequest));
    }
    return _enqueue((request) async {
      final value = await _json(
          request,
          _baseUri.replace(path: '/api/search', queryParameters: {
            'q': text,
          }));
      if (value is! List || value.length > maxSearchResults) {
        throw _invalidResponse;
      }
      return List<LrclibEntry>.unmodifiable(value.map(LrclibEntry.fromJson));
    });
  }

  Future<LrclibEntry> get(int id) {
    if (id < 1 || id > LrclibEntry.maxId) {
      return Future.error(const LrclibException(LrclibFailure.invalidRequest));
    }
    return _enqueue((request) async {
      final entry = LrclibEntry.fromJson(
          await _json(request, _baseUri.replace(path: '/api/get/$id')));
      if (entry.id != id) throw _invalidResponse;
      return entry;
    });
  }

  /// Abort active I/O and invalidate every call already queued. New calls work.
  void cancel() {
    for (final request in _pending.toList()) {
      request.stop(const LrclibException(LrclibFailure.cancelled));
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final request in _pending.toList()) {
      request.stop(const LrclibException(LrclibFailure.disposed));
    }
  }

  Future<T> _enqueue<T>(Future<T> Function(_LrclibRequest<T>) operation) {
    if (_disposed) {
      return Future.error(const LrclibException(LrclibFailure.disposed));
    }
    final request = _LrclibRequest<T>();
    _pending.add(request);
    _tail = _tail.then((_) async {
      try {
        request.check();
        final value = await operation(request);
        request.check();
        if (!request.result.isCompleted) request.result.complete(value);
      } catch (error, stack) {
        if (!request.result.isCompleted) {
          request.result.completeError(error, stack);
        }
      } finally {
        request.close();
        _pending.remove(request);
      }
    });
    return request.result.future;
  }

  void _checkCooldown() {
    final retryAt = _retryAt;
    if (retryAt != null && DateTime.now().toUtc().isBefore(retryAt)) {
      throw LrclibException(_cooldownFailure,
          retryAt: retryAt, statusCode: _cooldownStatusCode);
    }
  }

  Future<Object?> _json(_LrclibRequest<dynamic> operation, Uri uri) async {
    operation.check();
    _checkCooldown();
    final waitMicros = _nextStartMicros - _clock.elapsedMicroseconds;
    if (waitMicros > 0) {
      await operation
          .wait(Future<void>.delayed(Duration(microseconds: waitMicros)));
    }
    operation.check();
    _checkCooldown();
    operation.timer = Timer(timeout,
        () => operation.stop(const LrclibException(LrclibFailure.timeout)));
    final client = HttpClient()..connectionTimeout = timeout;
    operation.client = client;
    try {
      final request = await operation.wait(client.getUrl(uri));
      operation.request = request;
      operation.check();
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await operation.wait(request.close());
      final status = response.statusCode;
      if (status == HttpStatus.tooManyRequests ||
          (status == HttpStatus.serviceUnavailable &&
              response.headers.value(HttpHeaders.retryAfterHeader) != null)) {
        _retryAt =
            _retryDate(response.headers.value(HttpHeaders.retryAfterHeader));
        _cooldownFailure = status == HttpStatus.tooManyRequests
            ? LrclibFailure.rateLimited
            : LrclibFailure.unavailable;
        _cooldownStatusCode = status;
        throw LrclibException(_cooldownFailure,
            retryAt: _retryAt, statusCode: status);
      }
      if (status == HttpStatus.notFound) {
        throw LrclibException(LrclibFailure.notFound, statusCode: status);
      }
      if (status >= 300 && status < 400) {
        throw LrclibException(LrclibFailure.invalidResponse,
            statusCode: status);
      }
      if (status != HttpStatus.ok) {
        throw LrclibException(LrclibFailure.unavailable, statusCode: status);
      }
      final type = response.headers.contentType;
      if (type == null ||
          type.mimeType.toLowerCase() != 'application/json' ||
          (type.charset != null && type.charset!.toLowerCase() != 'utf-8') ||
          response.contentLength > maxResponseBytes) {
        throw _invalidResponse;
      }
      final bytes = BytesBuilder(copy: false);
      final iterator = StreamIterator<List<int>>(response);
      try {
        while (await operation.wait(iterator.moveNext())) {
          operation.check();
          if (bytes.length + iterator.current.length > maxResponseBytes) {
            throw _invalidResponse;
          }
          bytes.add(iterator.current);
        }
      } finally {
        unawaited(iterator.cancel());
      }
      operation.check();
      return jsonDecode(utf8.decode(bytes.takeBytes(), allowMalformed: false));
    } on LrclibException {
      rethrow;
    } on FormatException {
      throw _invalidResponse;
    } on IOException {
      operation.check();
      throw const LrclibException(LrclibFailure.network);
    } finally {
      _nextStartMicros =
          _clock.elapsedMicroseconds + requestSpacing.inMicroseconds;
      operation.close();
    }
  }

  static DateTime _retryDate(String? value) {
    final now = DateTime.now().toUtc();
    if (value != null) {
      final text = value.trim();
      if (RegExp(r'^\d+$').hasMatch(text)) {
        final seconds = int.tryParse(text);
        // A maliciously huge value must not wrap a Duration and shorten a ban.
        if (seconds == null || seconds > 3153600000) {
          return DateTime.utc(9999);
        }
        return now.add(Duration(seconds: seconds));
      }
      try {
        final date = HttpDate.parse(text).toUtc();
        return date.isAfter(now) ? date : now;
      } on HttpException {
        // HttpDate reports malformed dates as HttpException.
      } on FormatException {
        // Missing or invalid rate-limit advice gets a conservative pause.
      }
    }
    return now.add(const Duration(seconds: 60));
  }
}

class _LrclibRequest<T> {
  final result = Completer<T>();
  final _stopped = Completer<void>();
  LrclibException? _reason;
  HttpClient? client;
  HttpClientRequest? request;
  Timer? timer;

  void check() {
    final reason = _reason;
    if (reason != null) throw reason;
  }

  Future<R> wait<R>(Future<R> future) => Future.any([
        future,
        _stopped.future.then<R>((_) => throw _reason!),
      ]);

  void stop(LrclibException reason) {
    if (_reason != null || result.isCompleted) return;
    _reason = reason;
    // Closing a socket can synchronously finish its stream. Claim the result
    // before that cleanup, so the close cannot race the cancellation outcome.
    result.completeError(reason);
    _stopped.complete();
    close();
  }

  void close() {
    timer?.cancel();
    timer = null;
    request?.abort();
    request = null;
    client?.close(force: true);
    client = null;
  }
}
