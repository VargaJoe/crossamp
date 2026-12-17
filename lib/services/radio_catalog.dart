// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'player_controller.dart' show MediaSource;
import 'feature_rpc.dart';

/// Station identities come from stationuuid, never a mirror's numeric ID.
class RadioStation {
  RadioStation({
    required String id,
    required String name,
    required String url,
    String favicon = '',
    String country = '',
    String countryCode = '',
    String language = '',
    List<String> tags = const [],
  })  : id = _requiredText(id, 6000),
        name = _requiredText(name, 512),
        url = MediaSource.remote(url).locator,
        favicon = _safeLogo(favicon),
        country = _text(country, 128),
        countryCode = _text(countryCode, 2).toUpperCase(),
        language = _text(language, 256),
        tags = List.unmodifiable(tags
            .take(32)
            .map((tag) => _text(tag, 64))
            .where((tag) => tag.isNotEmpty)
            .toSet());

  final String id, name, url, favicon, country, countryCode, language;
  final List<String> tags;
  MediaSource get source => MediaSource.remote(url);
  bool get isManual => id.startsWith('manual:');

  factory RadioStation.manual({required String name, required String url}) {
    final locator = MediaSource.remote(url).locator;
    return RadioStation(
      id: 'manual:${base64Url.encode(utf8.encode(locator))}',
      name: name,
      url: locator,
    );
  }

  factory RadioStation.fromJson(Map<String, dynamic> data) => RadioStation(
        id: _requiredString(data['id']),
        name: _requiredString(data['name']),
        url: _requiredString(data['url']),
        favicon: _string(data['favicon']),
        country: _string(data['country']),
        countryCode: _string(data['countryCode']),
        language: _string(data['language']),
        tags: data['tags'] is List
            ? (data['tags'] as List).whereType<String>().toList()
            : const [],
      );

  factory RadioStation.fromCatalogJson(Map<String, dynamic> data) {
    final id = _requiredString(data['stationuuid']).trim();
    if (!RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
            caseSensitive: false)
        .hasMatch(id)) {
      throw const FormatException('The station has no valid station UUID.');
    }
    String? url;
    for (final candidate in [data['url_resolved'], data['url']]) {
      if (candidate is! String || candidate.trim().isEmpty) continue;
      try {
        url = MediaSource.remote(candidate).locator;
        break;
      } on FormatException {
        // A broken resolved URL does not discard a valid original stream.
      }
    }
    if (url == null) {
      throw const FormatException('The station has no valid stream URL.');
    }
    return RadioStation(
      id: id.toLowerCase(),
      name: _requiredString(data['name']),
      url: url,
      favicon: _string(data['favicon']),
      country: _string(data['country']),
      countryCode: _string(data['countrycode']),
      language: _string(data['language']),
      tags: _string(data['tags']).split(','),
    );
  }

  RadioStation copyWith({
    String? name,
    String? url,
    String? favicon,
    String? country,
    String? countryCode,
    String? language,
    List<String>? tags,
  }) =>
      RadioStation(
        id: id,
        name: name ?? this.name,
        url: url ?? this.url,
        favicon: favicon ?? this.favicon,
        country: country ?? this.country,
        countryCode: countryCode ?? this.countryCode,
        language: language ?? this.language,
        tags: tags ?? this.tags,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'favicon': favicon,
        'country': country,
        'countryCode': countryCode,
        'language': language,
        'tags': tags,
      };
}

class RadioSearch {
  const RadioSearch({
    this.name = '',
    this.country = '',
    this.language = '',
    this.tag = '',
    this.limit = 50,
  });
  final String name, country, language, tag;
  final int limit;

  Map<String, String> get parameters {
    final parameters = <String, String>{
      'limit': limit.clamp(1, 100).toString(),
      'hidebroken': 'true',
      'order': 'name',
    };
    for (final entry in {
      'name': name,
      'country': country,
      'language': language,
      'tag': tag,
    }.entries) {
      final value = entry.value.trim();
      if (value.length > 200 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
        throw const FormatException(
            'Search filters must be at most 200 characters.');
      }
      if (value.isNotEmpty) {
        if (entry.key == 'country' &&
            RegExp(r'^[a-zA-Z]{2}$').hasMatch(value)) {
          parameters['countrycode'] = value.toUpperCase();
        } else {
          parameters[entry.key] = value;
        }
      }
    }
    return parameters;
  }
}

class RadioSearchCancelled implements Exception {
  const RadioSearchCancelled();
  @override
  String toString() => 'Radio search cancelled.';
}

class RadioCatalogException implements Exception {
  const RadioCatalogException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Read-only Radio Browser client. No click, vote or station-edit endpoints.
class RadioCatalog {
  RadioCatalog({
    List<Uri>? servers,
    this.timeout = const Duration(seconds: 8),
    this.maxAttempts = 3,
    this.maxResponseBytes = 2 * 1024 * 1024,
    Random? random,
    Future<List<Uri>> Function()? serverDiscovery,
  })  : _configuredServers = servers?.map(_serverOrigin).toSet().toList(),
        _random = random ?? Random(),
        _serverDiscovery = serverDiscovery {
    if (timeout <= Duration.zero ||
        maxAttempts < 1 ||
        maxAttempts > 5 ||
        maxResponseBytes < 1) {
      throw ArgumentError('Invalid radio catalogue limits.');
    }
  }

  static const userAgent =
      'CrossAmp/0.1.0 (Radio Browser; desktop and Android)';
  final Duration timeout;
  final int maxAttempts, maxResponseBytes;
  final List<Uri>? _configuredServers;
  final Random _random;
  final Future<List<Uri>> Function()? _serverDiscovery;
  List<Uri>? _cachedServers;
  DateTime? _discoveredAt;
  _RadioRequest? _pending;
  bool _disposed = false;

  Future<List<RadioStation>> search(RadioSearch query) async {
    if (_disposed) throw StateError('Radio catalogue is disposed.');
    final parameters = query.parameters;
    cancel();
    final operation = _RadioRequest();
    _pending = operation;
    try {
      final servers = List<Uri>.of(await operation.wait(_servers(operation)))
        ..shuffle(_random);
      for (final server in servers.take(maxAttempts)) {
        operation.check();
        try {
          final json = await operation.wait(_json(
            operation,
            server.replace(
                path: '/json/stations/search', queryParameters: parameters),
          ));
          if (json is! List) {
            throw const FormatException(
                'The catalogue returned invalid station data.');
          }
          final stations = <String, RadioStation>{};
          for (final row in json) {
            if (row is! Map<String, dynamic>) continue;
            try {
              final station = RadioStation.fromCatalogJson(row);
              stations.putIfAbsent(station.id, () => station);
            } on FormatException {
              // Invalid public records are isolated from the remaining results.
            }
            if (stations.length >= query.limit.clamp(1, 100)) break;
          }
          return List.unmodifiable(stations.values);
        } catch (_) {
          operation.check();
          // Retry a different mirror; never loop indefinitely on one server.
        }
      }
      _cachedServers = null;
      throw const RadioCatalogException(
          'Radio Browser is unavailable. Try again or use a saved station.');
    } finally {
      operation.close();
      if (identical(_pending, operation)) _pending = null;
    }
  }

  Future<List<Uri>> _servers(_RadioRequest operation) async {
    if (_configuredServers != null) return _configuredServers;
    if (_cachedServers != null &&
        _discoveredAt != null &&
        DateTime.now().difference(_discoveredAt!) < const Duration(hours: 1)) {
      return _cachedServers!;
    }
    final servers = _serverDiscovery != null
        ? await _serverDiscovery().timeout(timeout)
        : await _discover(operation);
    operation.check();
    _cachedServers = servers.map(_serverOrigin).toSet().take(20).toList();
    _discoveredAt = DateTime.now();
    return _cachedServers!;
  }

  Future<List<Uri>> _discover(_RadioRequest operation) async {
    try {
      final addresses =
          await InternetAddress.lookup('all.api.radio-browser.info')
              .timeout(timeout);
      operation.check();
      final names = await Future.wait(addresses.take(12).map((address) async {
        try {
          return (await address.reverse().timeout(timeout)).host;
        } catch (_) {
          return '';
        }
      }));
      operation.check();
      final servers = names.where(_isMirrorName).map((name) => Uri.https(name));
      if (servers.isNotEmpty) return servers.toList();
    } on RadioSearchCancelled {
      rethrow;
    } catch (_) {
      operation.check();
    }
    // DNS-restricted networks can still discover the current mirror list.
    final json = await _json(
        operation, Uri.https('all.api.radio-browser.info', '/json/servers'));
    if (json is! List) {
      throw const RadioCatalogException(
          'Radio Browser server discovery failed.');
    }
    return json
        .whereType<Map<String, dynamic>>()
        .map((row) => _string(row['name']))
        .where(_isMirrorName)
        .map((name) => Uri.https(name))
        .toSet()
        .take(20)
        .toList();
  }

  Future<Object?> _json(_RadioRequest operation, Uri uri) async {
    final client = HttpClient()..connectionTimeout = timeout;
    operation.clients.add(client);
    HttpClientRequest? request;
    final timer = Timer(timeout, () {
      request?.abort(
          const RadioCatalogException('Radio Browser request timed out.'));
      client.close(force: true);
    });
    try {
      request = await client.getUrl(uri).timeout(timeout);
      operation.check();
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw const RadioCatalogException('Radio Browser request failed.');
      }
      if (response.contentLength > maxResponseBytes) {
        throw const RadioCatalogException(
            'Radio Browser response is too large.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        operation.check();
        if (bytes.length + chunk.length > maxResponseBytes) {
          throw const RadioCatalogException(
              'Radio Browser response is too large.');
        }
        bytes.add(chunk);
      }
      operation.check();
      return jsonDecode(utf8.decode(bytes.takeBytes()));
    } finally {
      timer.cancel();
      request?.abort();
      client.close(force: true);
      operation.clients.remove(client);
    }
  }

  void cancel() {
    _pending?.cancel();
    _pending = null;
  }

  void dispose() {
    _disposed = true;
    cancel();
  }
}

class _RadioRequest {
  final clients = <HttpClient>{};
  final _cancelled = Completer<void>();
  void check() {
    if (_cancelled.isCompleted) throw const RadioSearchCancelled();
  }

  Future<T> wait<T>(Future<T> work) => Future.any([
        work,
        _cancelled.future.then<T>((_) => throw const RadioSearchCancelled()),
      ]);

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
    close();
  }

  void close() {
    for (final client in clients) {
      client.close(force: true);
    }
    clients.clear();
  }
}

/// Local station data is independent of catalogue availability and app playlists.
class RadioLibrary extends ChangeNotifier {
  RadioLibrary(this.storage, {this.historyLimit = 50}) {
    if (historyLimit < 1 || historyLimit > 200) {
      throw ArgumentError.value(historyLimit, 'historyLimit');
    }
  }
  final File storage;
  final int historyLimit;
  static const maxStorageBytes = 8 * 1024 * 1024;
  static const maxSavedStations = 500;
  final _favorites = <RadioStation>[];
  final _history = <RadioStation>[];
  final _manual = <RadioStation>[];
  Future<void>? _initializing;
  Future<void> _writeTail = Future.value();
  bool _canWrite = true, _disposed = false;
  String? storageError, recoveredCorruptPath;

  List<RadioStation> get favorites => List.unmodifiable(_favorites);
  List<RadioStation> get history => List.unmodifiable(_history);
  List<RadioStation> get manualStations => List.unmodifiable(_manual);
  bool isFavorite(String id) => _favorites.any((station) => station.id == id);

  Future<void> initialize() => _initializing ??= _load();

  Future<void> _load() async {
    try {
      if (!await storage.exists()) return;
      if (await storage.length() > maxStorageBytes) {
        throw const FormatException('The radio library is too large.');
      }
      final data = jsonDecode(await storage.readAsString());
      if (data is! Map<String, dynamic> || data['version'] != 1) {
        throw const FormatException('Unsupported radio library format.');
      }
      final favorites = _readStations(data['favorites'], maxSavedStations);
      final history = _readStations(data['history'], historyLimit);
      final manual = _readStations(data['manualStations'], maxSavedStations);
      _favorites.addAll(favorites);
      _history.addAll(history);
      _manual.addAll(manual);
    } on FormatException {
      try {
        final path =
            '${storage.path}.corrupt-${DateTime.now().toUtc().microsecondsSinceEpoch}';
        await storage.rename(path);
        recoveredCorruptPath = path;
        storageError =
            'Unreadable radio data was preserved. A new local library can be saved.';
      } on FileSystemException {
        _canWrite = false;
        storageError =
            'Unreadable radio data could not be preserved. Saving is disabled.';
      }
    } on FileSystemException {
      _canWrite = false;
      storageError =
          'The local radio library could not be read. Saving is disabled.';
    } finally {
      _notify();
    }
  }

  Future<void> toggleFavorite(RadioStation station) async {
    await initialize();
    if (isFavorite(station.id)) {
      _favorites.removeWhere((saved) => saved.id == station.id);
    } else {
      if (_favorites.length >= maxSavedStations) {
        throw StateError('The radio favorites list is full.');
      }
      _favorites.insert(0, station);
    }
    _updateMetadata(station);
    await _save();
  }

  Future<void> recordPlayed(RadioStation station) async {
    await initialize();
    _updateMetadata(station);
    _history.removeWhere((saved) => saved.id == station.id);
    _history.insert(0, station);
    if (_history.length > historyLimit) _history.removeLast();
    await _save();
  }

  Future<void> saveManual(RadioStation station) async {
    await initialize();
    if (!station.isManual) {
      throw const FormatException(
          'Manual stations need a local station identity.');
    }
    if (!_manual.any((saved) => saved.id == station.id) &&
        _manual.length >= maxSavedStations) {
      throw StateError('The saved radio list is full.');
    }
    _manual.removeWhere((saved) => saved.id == station.id);
    _manual.insert(0, station);
    _updateMetadata(station);
    await _save();
  }

  Future<void> removeManual(String id) async {
    await initialize();
    _manual.removeWhere((station) => station.id == id);
    await _save();
  }

  Future<void> clearHistory() async {
    await initialize();
    _history.clear();
    await _save();
  }

  void _updateMetadata(RadioStation station) {
    for (final list in [_favorites, _history, _manual]) {
      final index = list.indexWhere((saved) => saved.id == station.id);
      if (index >= 0) list[index] = station;
    }
  }

  Future<void> _save() {
    _notify();
    if (!_canWrite) return Future.value();
    final data = jsonEncode({
      'version': 1,
      'favorites': _favorites.map((station) => station.toJson()).toList(),
      'history': _history.map((station) => station.toJson()).toList(),
      'manualStations': _manual.map((station) => station.toJson()).toList(),
    });
    _writeTail = _writeTail.then((_) async {
      final temporary = File('${storage.path}.tmp');
      try {
        if (utf8.encode(data).length > maxStorageBytes) {
          throw const FileSystemException('Radio library is too large.');
        }
        await storage.parent.create(recursive: true);
        await temporary.writeAsString(data, flush: true);
        await temporary.rename(storage.path);
        storageError = null;
      } on FileSystemException {
        storageError = 'Radio changes could not be saved to this device.';
      } finally {
        if (await temporary.exists()) {
          try {
            await temporary.delete();
          } on FileSystemException {
            // A failed temporary cleanup does not replace the original library.
          }
        }
        _notify();
      }
    });
    return _writeTail;
  }

  Future<void> flush() => _writeTail;
  int _snapshotRevision = 0;
  Map<String, dynamic> featureSnapshot({int? since}) =>
      since == _snapshotRevision
          ? {'revision': _snapshotRevision, 'unchanged': true}
          : {
              'revision': _snapshotRevision,
              'favorites': favorites.map((s) => s.toJson()).toList(),
              'history': history.map((s) => s.toJson()).toList(),
              'manualStations': manualStations.map((s) => s.toJson()).toList(),
              'storageError': storageError,
              'recoveredCorruptPath': recoveredCorruptPath,
            };

  void _notify() {
    _snapshotRevision++;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The radio catalog search remains window-local and cancellable; favorites,
/// manual stations, listening history, and persistence belong to the owner.
class RemoteRadioLibrary extends RadioLibrary {
  RemoteRadioLibrary({required this.request, bool Function()? active})
      : super(File('')) {
    _poller = FeaturePoller(refresh: refresh, active: active);
  }
  final FeatureRequest request;
  late final FeaturePoller _poller;
  bool _closed = false;
  int _remoteRevision = -1;

  @override
  Future<void> initialize() => _poller.poll();
  Future<void> refresh() async {
    if (_closed) return;
    _applySnapshot(await request('snapshot', {'revision': _remoteRevision}));
  }

  void _applySnapshot(Map<String, dynamic> snapshot) {
    if (_closed || snapshot['unchanged'] == true) return;
    final revision = (snapshot['revision'] as num).toInt();
    if (revision < _remoteRevision) return;
    _remoteRevision = revision;
    void replace(List<RadioStation> target, String key) => target
      ..clear()
      ..addAll((snapshot[key] as List).map(
          (v) => RadioStation.fromJson(Map<String, dynamic>.from(v as Map))));
    replace(_favorites, 'favorites');
    replace(_history, 'history');
    replace(_manual, 'manualStations');
    storageError = snapshot['storageError'] as String?;
    recoveredCorruptPath = snapshot['recoveredCorruptPath'] as String?;
    _notify();
  }

  Future<void> _change(String operation,
      [Map<String, dynamic> arguments = const {}]) async {
    if (_closed) throw StateError('The radio component has closed.');
    _applySnapshot(await request(operation, arguments));
  }

  @override
  Future<void> toggleFavorite(RadioStation station) =>
      _change('toggleFavorite', {'station': station.toJson()});
  @override
  Future<void> recordPlayed(RadioStation station) =>
      _change('recordPlayed', {'station': station.toJson()});
  @override
  Future<void> saveManual(RadioStation station) =>
      _change('saveManual', {'station': station.toJson()});
  @override
  Future<void> removeManual(String id) => _change('removeManual', {'id': id});
  @override
  Future<void> clearHistory() => _change('clearHistory');
  @override
  Future<void> flush() async {}
  @override
  void dispose() {
    _closed = true;
    _poller.dispose();
    super.dispose();
  }
}

List<RadioStation> _readStations(Object? value, int limit) {
  if (value is! List) {
    throw const FormatException('Invalid saved station list.');
  }
  final stations = <String, RadioStation>{};
  for (final row in value) {
    if (row is! Map<String, dynamic>) {
      throw const FormatException('Invalid saved station.');
    }
    final station = RadioStation.fromJson(row);
    stations.putIfAbsent(station.id, () => station);
    if (stations.length >= limit) break;
  }
  return stations.values.toList();
}

String _string(Object? value) => value is String ? value : '';
String _requiredString(Object? value) {
  if (value is! String) throw const FormatException('Invalid station text.');
  return value;
}

String _text(String value, int limit) {
  final text = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
  return text.length <= limit ? text : text.substring(0, limit);
}

String _requiredText(String value, int limit) {
  final text = _text(value, limit);
  if (text.isEmpty) {
    throw const FormatException('Station name and identity are required.');
  }
  return text;
}

String _safeLogo(String value) {
  if (value.isEmpty ||
      !['http', 'https'].contains(Uri.tryParse(value)?.scheme.toLowerCase())) {
    return '';
  }
  try {
    return MediaSource.remote(value).locator;
  } on FormatException {
    return '';
  }
}

bool _isMirrorName(String name) =>
    RegExp(r'^[a-z0-9-]+\.api\.radio-browser\.info$', caseSensitive: false)
        .hasMatch(name);

Uri _serverOrigin(Uri uri) {
  final source = MediaSource.remote(uri.toString());
  final parsed = Uri.parse(source.locator);
  if ((parsed.path.isNotEmpty && parsed.path != '/') || parsed.hasQuery) {
    throw const FormatException('A radio server must be an HTTP(S) origin.');
  }
  return parsed.replace(path: '');
}
