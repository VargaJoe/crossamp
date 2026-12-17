import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cross_amp/services/radio_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

const stationId = '01234567-89ab-cdef-0123-456789abcdef';

Map<String, dynamic> catalogueStation({
  String id = stationId,
  String name = 'Budapest Jazz',
  String url = 'https://stream.example.test/original',
  String resolved = 'https://stream.example.test/live',
}) =>
    {
      'id': 99,
      'stationuuid': id,
      'name': name,
      'url': url,
      'url_resolved': resolved,
      'favicon': 'https://img.example.test/logo.png',
      'country': 'Hungary',
      'countrycode': 'HU',
      'language': 'hungarian',
      'tags': 'jazz, classical, jazz',
    };

class _KeepOrderRandom implements Random {
  @override
  int nextInt(int max) => max - 1;
  @override
  bool nextBool() => true;
  @override
  double nextDouble() => 0.5;
}

class _Fixture {
  final servers = <HttpServer>[];
  final catalogues = <RadioCatalog>[];

  Future<Uri> serve(FutureOr<void> Function(HttpRequest) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    servers.add(server);
    server.listen((request) async {
      try {
        await handler(request);
      } on HttpException {
        // Cancellation and response limits intentionally close connections.
      } on SocketException {
        // A timed-out or cancelled client may leave before a fixture responds.
      }
    });
    return Uri.parse('http://127.0.0.1:${server.port}');
  }

  RadioCatalog catalog(List<Uri> mirrors,
      {Duration timeout = const Duration(seconds: 8),
      int maxResponseBytes = 2 * 1024 * 1024,
      int maxAttempts = 3}) {
    final catalog = RadioCatalog(
        servers: mirrors,
        random: _KeepOrderRandom(),
        timeout: timeout,
        maxAttempts: maxAttempts,
        maxResponseBytes: maxResponseBytes);
    catalogues.add(catalog);
    return catalog;
  }

  Future<void> close() async {
    for (final catalog in catalogues) {
      catalog.dispose();
    }
    for (final server in servers) {
      await server.close(force: true);
    }
  }
}

Future<void> _reply(HttpRequest request, Object data) async {
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(data));
  await request.response.close();
}

RadioStation savedStation(String id, [String? name]) => RadioStation(
    id: id,
    name: name ?? 'Station $id',
    url: 'https://stream.example.test/$id');

void main() {
  group('Radio Browser catalogue', () {
    late _Fixture fixture;
    setUp(() => fixture = _Fixture());
    tearDown(() => fixture.close());

    test('uses GET filters and User-Agent, UUID identity and resolved streams',
        () async {
      final requests = <HttpRequest>[];
      final server = await fixture.serve((request) async {
        requests.add(request);
        await _reply(request, [catalogueStation()]);
      });
      final catalog = fixture.catalog([server]);
      final stations = await catalog.search(const RadioSearch(
          name: 'Jazz & cafe',
          country: 'hu',
          language: 'hungarian',
          tag: 'jazz'));
      expect(requests.single.method, 'GET');
      expect(requests.single.uri.path, '/json/stations/search');
      expect(requests.single.uri.queryParameters, {
        'name': 'Jazz & cafe',
        'countrycode': 'HU',
        'language': 'hungarian',
        'tag': 'jazz',
        'limit': '50',
        'hidebroken': 'true',
        'order': 'name',
      });
      expect(requests.single.headers.value(HttpHeaders.userAgentHeader),
          RadioCatalog.userAgent);
      expect(stations.single.id, stationId);
      expect(stations.single.url, 'https://stream.example.test/live');
      expect(stations.single.source.isLive, isTrue);
      expect(stations.single.countryCode, 'HU');
      expect(stations.single.tags, ['jazz', 'classical']);
      final roundTrip = RadioStation.fromJson(stations.single.toJson());
      expect(roundTrip.toJson(), stations.single.toJson());
      expect(requests.every((request) => !request.uri.path.contains('/url/')),
          isTrue);
    });

    test('country names use official substring filter and limits are bounded',
        () async {
      final queries = <Map<String, String>>[];
      final server = await fixture.serve((request) async {
        queries.add(request.uri.queryParameters);
        await _reply(request, [
          catalogueStation(),
          catalogueStation(id: '11234567-89ab-cdef-0123-456789abcdef'),
        ]);
      });
      final catalog = fixture.catalog([server]);
      final result = await catalog
          .search(const RadioSearch(country: 'Hungary', limit: -10));
      expect(queries.single['country'], 'Hungary');
      expect(queries.single['limit'], '1');
      expect(result, hasLength(1));
      await catalog.search(const RadioSearch(limit: 1000000));
      expect(queries.last['limit'], '100');
    });

    test('skips invalid station URLs, numeric IDs and duplicates', () async {
      final valid = catalogueStation();
      final badLogo =
          catalogueStation(id: '11234567-89ab-cdef-0123-456789abcdef')
            ..['favicon'] = 'https://user:password@example.test/logo';
      final fallback = catalogueStation(
          id: '21234567-89ab-cdef-0123-456789abcdef',
          url: 'https://stream.example.test/fallback',
          resolved: 'file:///etc/passwd');
      final noId = catalogueStation()..remove('stationuuid');
      final server = await fixture.serve((request) => _reply(request, [
            valid,
            valid,
            catalogueStation(resolved: 'file:///local', url: 'ftp://bad.test'),
            noId,
            badLogo,
            fallback,
            {'stationuuid': stationId, 'name': 42, 'url': 'https://bad.test'},
            'not a record',
          ]));
      final stations =
          await fixture.catalog([server]).search(const RadioSearch());
      expect(stations, hasLength(3));
      expect(stations[1].favicon, isEmpty);
      expect(stations[2].url, 'https://stream.example.test/fallback');
    });

    test('fails over after HTTP error and malformed JSON', () async {
      final visited = <int>[];
      final unavailable = await fixture.serve((request) async {
        visited.add(1);
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
      });
      final malformed = await fixture.serve((request) async {
        visited.add(2);
        request.response.write('{broken');
        await request.response.close();
      });
      final working = await fixture.serve((request) {
        visited.add(3);
        return _reply(request, [catalogueStation()]);
      });
      final result = await fixture.catalog(
          [unavailable, malformed, working]).search(const RadioSearch());
      expect(result.single.id, stationId);
      expect(visited, [1, 2, 3]);
    });

    test('timeout still allows the next mirror to succeed', () async {
      final hanging = await fixture.serve((request) {});
      final working = await fixture
          .serve((request) => _reply(request, [catalogueStation()]));
      final result = await fixture.catalog([hanging, working],
          timeout:
              const Duration(seconds: 1)).search(const RadioSearch());
      expect(result.single.id, stationId);
    });

    test('response byte bounds cover chunked bodies and bounded failover',
        () async {
      var secondCalled = false;
      final oversized = await fixture.serve((request) async {
        request.response.headers.chunkedTransferEncoding = true;
        request.response.write(' ' * 2048);
        await request.response.close();
      });
      final unvisited = await fixture.serve((request) async {
        secondCalled = true;
        await _reply(request, []);
      });
      final catalog = fixture.catalog([oversized, unvisited],
          maxResponseBytes: 1024, maxAttempts: 1);
      await expectLater(catalog.search(const RadioSearch()),
          throwsA(isA<RadioCatalogException>()));
      expect(secondCalled, isFalse);
    });

    test('does not follow HTTP redirects to unrelated endpoints', () async {
      var redirected = false;
      final target = await fixture.serve((request) async {
        redirected = true;
        await _reply(request, []);
      });
      final server = await fixture.serve((request) async {
        request.response.statusCode = HttpStatus.found;
        request.response.headers
            .set(HttpHeaders.locationHeader, '$target/write');
        await request.response.close();
      });
      await expectLater(fixture.catalog([server]).search(const RadioSearch()),
          throwsA(isA<RadioCatalogException>()));
      expect(redirected, isFalse);
    });

    test('cancel aborts an in-flight search without starting another mirror',
        () async {
      final arrived = Completer<void>();
      var calls = 0;
      final server = await fixture.serve((request) {
        calls++;
        arrived.complete();
      });
      final catalog = fixture.catalog([server, server]);
      final pending = catalog.search(const RadioSearch());
      final rejected =
          expectLater(pending, throwsA(isA<RadioSearchCancelled>()));
      await arrived.future;
      catalog.cancel();
      await rejected;
      expect(calls, 1);
    });

    test('a newer search cancels older results and discovery is reused',
        () async {
      var discoveries = 0;
      final firstArrived = Completer<void>();
      final server = await fixture.serve((request) async {
        if (request.uri.queryParameters['name'] == 'old') {
          firstArrived.complete();
          return;
        }
        await _reply(request, [catalogueStation(name: 'New')]);
      });
      final catalog = RadioCatalog(serverDiscovery: () async {
        discoveries++;
        return [server];
      });
      fixture.catalogues.add(catalog);
      final old = catalog.search(const RadioSearch(name: 'old'));
      final rejected = expectLater(old, throwsA(isA<RadioSearchCancelled>()));
      await firstArrived.future;
      final stations = await catalog.search(const RadioSearch(name: 'new'));
      await rejected;
      expect(stations.single.name, 'New');
      expect(discoveries, 1);
    });

    test('cancellation also completes while server discovery is pending',
        () async {
      final discovery = Completer<List<Uri>>();
      final catalog = RadioCatalog(serverDiscovery: () => discovery.future);
      fixture.catalogues.add(catalog);
      final pending = catalog.search(const RadioSearch());
      final rejected =
          expectLater(pending, throwsA(isA<RadioSearchCancelled>()));
      catalog.cancel();
      await rejected;
      discovery.complete([]);
      catalog.dispose();
      await expectLater(catalog.search(const RadioSearch()), throwsStateError);
    });

    test('rejects oversized filters before making a network request', () async {
      var called = false;
      final server = await fixture.serve((request) async {
        called = true;
        await _reply(request, []);
      });
      await expectLater(
          fixture.catalog([server]).search(RadioSearch(name: 'a' * 201)),
          throwsFormatException);
      expect(called, isFalse);
    });
  });

  group('local radio library', () {
    late Directory directory;
    late File storage;
    final libraries = <RadioLibrary>[];
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('crossamp-radio-');
      storage = File('${directory.path}/radio.json');
    });
    tearDown(() async {
      for (final library in libraries) {
        await library.flush();
        library.dispose();
      }
      libraries.clear();
      await directory.delete(recursive: true);
    });
    RadioLibrary library({int historyLimit = 50}) {
      final result = RadioLibrary(storage, historyLimit: historyLimit);
      libraries.add(result);
      return result;
    }

    test('favorites and manual stations survive restart without network',
        () async {
      final first = library();
      var notifications = 0;
      first.addListener(() => notifications++);
      await first.initialize();
      final station = savedStation(stationId);
      final manual = RadioStation.manual(
          name: 'Personal radio', url: 'https://stream.example.test/manual');
      await first.toggleFavorite(station);
      await first.saveManual(manual);
      await first.recordPlayed(manual);
      final restored = library();
      await restored.initialize();
      expect(restored.favorites.single.id, stationId);
      expect(restored.manualStations.single.toJson(), manual.toJson());
      expect(restored.history.single.id, manual.id);
      expect(restored.storageError, isNull);
      expect(notifications, greaterThan(0));
      expect(() => restored.favorites.clear(), throwsUnsupportedError);
      expect(await File('${storage.path}.tmp').exists(), isFalse);
      await restored.toggleFavorite(station);
      expect(restored.isFavorite(stationId), isFalse);
    });

    test('history is bounded, unique, newest first and refreshes metadata',
        () async {
      final saved = library(historyLimit: 2);
      final old = savedStation('a', 'Old name');
      await saved.toggleFavorite(old);
      await saved.recordPlayed(old);
      await saved.recordPlayed(savedStation('b'));
      final updated =
          old.copyWith(name: 'Updated', url: 'https://new.example.test/live');
      await saved.recordPlayed(updated);
      expect(saved.history.map((station) => station.id), ['a', 'b']);
      expect(saved.favorites.single.name, 'Updated');
      expect(saved.favorites.single.url, updated.url);
      await saved.recordPlayed(savedStation('c'));
      expect(saved.history.map((station) => station.id), ['c', 'a']);
      await saved.clearHistory();
      expect(saved.history, isEmpty);
      expect(saved.favorites.single.id, 'a');
    });

    test('serialized writes preserve concurrent local changes', () async {
      final saved = library();
      await Future.wait([
        saved.toggleFavorite(savedStation('a')),
        saved.toggleFavorite(savedStation('b')),
        saved.recordPlayed(savedStation('a')),
        saved.recordPlayed(savedStation('b')),
      ]);
      final restored = library();
      await restored.initialize();
      expect(
          restored.favorites.map((station) => station.id).toSet(), {'a', 'b'});
      expect(restored.history.map((station) => station.id).toSet(), {'a', 'b'});
    });

    test('corrupt bytes are preserved before a replacement library is written',
        () async {
      const corrupt = '{unfinished radio data';
      await storage.writeAsString(corrupt);
      final saved = library();
      await saved.initialize();
      expect(saved.favorites, isEmpty);
      expect(saved.storageError, isNotNull);
      final preserved = File(saved.recoveredCorruptPath!);
      expect(await preserved.readAsString(), corrupt);
      expect(await storage.exists(), isFalse);
      await saved.toggleFavorite(savedStation('a'));
      expect(saved.storageError, isNull);
      expect(await preserved.readAsString(), corrupt);
      final restored = library();
      await restored.initialize();
      expect(restored.favorites.single.id, 'a');
    });

    test(
        'unsupported versions and invalid records are not silently overwritten',
        () async {
      final invalid = jsonEncode({
        'version': 1,
        'favorites': [savedStation('a').toJson()],
        'history': [
          {'id': 'unsafe', 'name': 'Unsafe', 'url': 'file:///private'}
        ],
        'manualStations': [],
      });
      await storage.writeAsString(invalid);
      final saved = library();
      await saved.initialize();
      expect(saved.favorites, isEmpty);
      expect(await File(saved.recoveredCorruptPath!).readAsString(), invalid);
    });

    test('I/O failures preserve existing data and expose an actionable error',
        () async {
      final obstacle =
          await File('${directory.path}/blocked').writeAsString('keep');
      final blocked = RadioLibrary(File('${obstacle.path}/radio.json'));
      libraries.add(blocked);
      await blocked.toggleFavorite(savedStation('a'));
      expect(blocked.favorites.single.id, 'a');
      expect(blocked.storageError, isNotNull);
      expect(await obstacle.readAsString(), 'keep');
    });

    test('manual URL identities are stable and validated', () async {
      final saved = library();
      final first =
          RadioStation.manual(name: 'First', url: 'https://example.test/live');
      final renamed = RadioStation.manual(name: 'Renamed', url: first.url);
      expect(first.id, renamed.id);
      await saved.saveManual(first);
      await saved.toggleFavorite(first);
      await saved.saveManual(renamed);
      expect(saved.manualStations.single.name, 'Renamed');
      expect(saved.favorites.single.name, 'Renamed');
      await saved.removeManual(first.id);
      expect(saved.manualStations, isEmpty);
      expect(saved.favorites.single.id, first.id);
      expect(() => RadioStation.manual(name: 'Bad', url: 'file:///local'),
          throwsFormatException);
      expect(() => RadioStation.manual(name: ' ', url: first.url),
          throwsFormatException);
    });
  });
}
