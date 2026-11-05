import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/karaoke/lrclib_client.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _entry({int id = 17}) => {
      'id': id,
      'trackName': 'Lanterns Above the Orchard',
      'artistName': 'The Paper Satellites',
      'albumName': 'Imaginary Skylines',
      'duration': 182.5,
      'instrumental': false,
      'syncedLyrics': '\ufeff[00:01.00]Paper moons float gently 🎵\r\n',
      'plainLyrics': 'Paper moons float gently 🎵\n',
    };

TypeMatcher<LrclibException> _failure(LrclibFailure failure) =>
    isA<LrclibException>().having((error) => error.failure, 'failure', failure);

Future<void> _json(HttpRequest request, Object? value) async {
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(value));
  await request.response.close();
}

void main() {
  group('validated LRCLIB records', () {
    test('round trips exact UTF-8 lyrics and nullable instrumental records',
        () {
      final entry = LrclibEntry.fromJson(_entry());
      expect(entry.toJson(), _entry());
      expect(entry.hasSyncedLyrics, isTrue);
      expect(entry.hasPlainLyrics, isTrue);
      expect(
          LrclibEntry.fromJson(jsonDecode(jsonEncode(entry.toJson()))).toJson(),
          entry.toJson());
      final instrumental = LrclibEntry.fromJson(_entry()
        ..['instrumental'] = true
        ..['syncedLyrics'] = null
        ..['plainLyrics'] = null);
      expect(instrumental.instrumental, isTrue);
      expect(instrumental.hasSyncedLyrics, isFalse);
      expect(instrumental.hasPlainLyrics, isFalse);
      final empty = LrclibEntry.fromJson(_entry()
        ..['syncedLyrics'] = ' \n'
        ..['plainLyrics'] = '');
      expect(empty.hasSyncedLyrics, isFalse);
      expect(empty.hasPlainLyrics, isFalse);
    });

    test('requires bounded typed metadata, ids, durations and lyric fields',
        () {
      final invalid = <Object?>[
        null,
        [],
        _entry()..remove('trackName'),
        _entry()..remove('plainLyrics'),
        _entry()..['id'] = 1.5,
        _entry()..['id'] = 0,
        _entry()..['id'] = LrclibEntry.maxId + 1,
        _entry()..['duration'] = '182',
        _entry()..['duration'] = double.infinity,
        _entry()..['duration'] = -1,
        _entry()..['duration'] = 86401,
        _entry()..['instrumental'] = 0,
        _entry()..['albumName'] = null,
        _entry()..['artistName'] = 'é' * 2049,
        _entry()..['syncedLyrics'] = 17,
        _entry()..['plainLyrics'] = '🎵' * 262145,
        _entry()..['syncedLyrics'] = String.fromCharCode(0xd800),
        _entry()..['trackName'] = String.fromCharCode(0xdc00),
      ];
      for (final value in invalid) {
        expect(() => LrclibEntry.fromJson(value),
            throwsA(_failure(LrclibFailure.invalidResponse)));
      }
      expect(
          LrclibEntry.fromJson(_entry()
                ..['plainLyrics'] = 'é' * (LrclibEntry.maxLyricBytes ~/ 2))
              .plainLyrics,
          hasLength(LrclibEntry.maxLyricBytes ~/ 2));
    });

    test('test origin is restricted to numeric loopback HTTP', () {
      for (final value in [
        'https://example.com',
        'https://127.0.0.1:1234',
        'http://localhost:1234',
        'http://127.0.0.1.example.com',
        'http://192.168.1.2',
        'http://0.0.0.0',
        'http://127.0.0.1:0',
        'http://user:password@127.0.0.1',
        'http://127.0.0.1/api',
        'http://127.0.0.1?q=private',
        'http://127.0.0.1#fragment',
      ]) {
        expect(() => LrclibClient(testBaseUri: Uri.parse(value)),
            throwsArgumentError);
      }
      for (final value in [
        'http://127.0.0.1:1234/',
        'http://127.0.0.2:1234',
        'http://[::1]:1234',
      ]) {
        LrclibClient(testBaseUri: Uri.parse(value)).dispose();
      }
      expect(() => LrclibClient(timeout: Duration.zero), throwsArgumentError);
      expect(() => LrclibClient(timeout: const Duration(seconds: 16)),
          throwsArgumentError);
      LrclibClient().dispose();
    });
  });

  group('loopback LRCLIB transport', () {
    late HttpServer server;
    late LrclibClient client;
    late Future<void> Function(HttpRequest request) handle;
    late List<HttpRequest> received;
    late List<DateTime> started;

    setUp(() async {
      received = [];
      started = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      handle = (request) => _json(request, [_entry()]);
      server.listen((request) async {
        received.add(request);
        started.add(DateTime.now());
        try {
          await handle(request);
        } on IOException {
          // A cancelled/oversized response may close the fixture's socket.
        }
      });
      client = LrclibClient(
          testBaseUri: Uri.parse('http://127.0.0.1:${server.port}'));
    });

    tearDown(() async {
      client.dispose();
      await server.close(force: true);
    });

    test('search encodes only explicit query and sends app identification',
        () async {
      const query = 'Fictional ő & moon?/🎵';
      final result = await client.search(' $query ');
      expect(result.single.trackName, _entry()['trackName']);
      expect(result.single.toJson(), _entry());
      expect(() => result.clear(), throwsUnsupportedError);
      expect(received.single.method, 'GET');
      expect(received.single.uri.path, '/api/search');
      expect(received.single.uri.queryParameters, {'q': query});
      expect(received.single.headers.value(HttpHeaders.userAgentHeader),
          LrclibClient.userAgent);
      expect(received.single.headers.value(HttpHeaders.acceptHeader),
          'application/json');
      expect(received.single.headers.value(HttpHeaders.authorizationHeader),
          isNull);
    });

    test('fetches selected id and preserves the exact preview source',
        () async {
      handle = (request) => _json(request, _entry());
      final entry = await client.get(17);
      expect(entry.toJson(), _entry());
      expect(utf8.encode(entry.syncedLyrics!),
          utf8.encode(_entry()['syncedLyrics'] as String));
      expect(received.single.uri.toString(), '/api/get/17');
    });

    test('rejects invalid requests locally without leaking search text',
        () async {
      for (final query in ['', '  ', 'x' * 513, 'a\nb', '\u0000secret']) {
        await expectLater(client.search(query),
            throwsA(_failure(LrclibFailure.invalidRequest)));
      }
      await expectLater(
          client.get(0), throwsA(_failure(LrclibFailure.invalidRequest)));
      await expectLater(client.get(LrclibEntry.maxId + 1),
          throwsA(_failure(LrclibFailure.invalidRequest)));
      expect(received, isEmpty);
      for (final failure in LrclibFailure.values) {
        final text = LrclibException(failure).toString();
        expect(text, isNot(contains('secret')));
        expect(text, isNot(contains('http')));
      }
    });

    test('empty search is valid; results are capped at 20', () async {
      handle = (request) => _json(request, []);
      expect(await client.search('fictional'), isEmpty);
      handle = (request) =>
          _json(request, List.generate(21, (index) => _entry(id: index + 1)));
      await expectLater(client.search('fictional'),
          throwsA(_failure(LrclibFailure.invalidResponse)));
    });

    test('requires array search, record get, and matching selected id',
        () async {
      handle = (request) => _json(request, _entry());
      await expectLater(client.search('fictional'),
          throwsA(_failure(LrclibFailure.invalidResponse)));
      handle = (request) => _json(request, [_entry()]);
      await expectLater(
          client.get(17), throwsA(_failure(LrclibFailure.invalidResponse)));
      handle = (request) => _json(request, _entry(id: 18));
      await expectLater(
          client.get(17), throwsA(_failure(LrclibFailure.invalidResponse)));
    });

    for (final status in [403, 404, 500, 503]) {
      test('maps HTTP $status without parsing or exposing server details',
          () async {
        handle = (request) async {
          request.response.statusCode = status;
          request.response.write('private search and untrusted server text');
          await request.response.close();
        };
        await expectLater(
            client.get(17),
            throwsA(_failure(status == 404
                    ? LrclibFailure.notFound
                    : LrclibFailure.unavailable)
                .having((error) => error.statusCode, 'statusCode', status)));
        expect(received, hasLength(1));
      });
    }

    test('503 without Retry-After retains status and the friendly message',
        () async {
      handle = (request) async {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        request.response.write('untrusted private details');
        await request.response.close();
      };
      const friendly =
          'LRCLIB is temporarily unavailable. Please try again later.';
      await expectLater(
          client.get(17),
          throwsA(_failure(LrclibFailure.unavailable)
              .having((error) => error.statusCode, 'statusCode', 503)
              .having((error) => error.message, 'message', friendly)
              .having((error) => error.toString(), 'diagnostic',
                  '$friendly (HTTP 503)')
              .having((error) => error.retryAt, 'retryAt', isNull)));
      expect(received, hasLength(1));
    });

    test('does not follow redirects to any origin', () async {
      final elsewhere = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var redirected = false;
      elsewhere.listen((request) async {
        redirected = true;
        await _json(request, [_entry()]);
      });
      try {
        handle = (request) async {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(HttpHeaders.locationHeader,
              'http://127.0.0.1:${elsewhere.port}/private');
          await request.response.close();
        };
        await expectLater(client.search('fictional'),
            throwsA(_failure(LrclibFailure.invalidResponse)));
        expect(redirected, isFalse);
      } finally {
        await elsewhere.close(force: true);
      }
    });

    for (final kind in ['content type', 'charset', 'JSON', 'UTF-8']) {
      test('rejects malformed $kind', () async {
        handle = (request) async {
          request.response.headers.contentType = kind == 'content type'
              ? ContentType.html
              : ContentType('application', 'json',
                  charset: kind == 'charset' ? 'iso-8859-1' : 'utf-8');
          request.response.add(switch (kind) {
            'UTF-8' => [0xc3, 0x28],
            'JSON' => utf8.encode('[broken'),
            _ => utf8.encode(jsonEncode([_entry()])),
          });
          await request.response.close();
        };
        await expectLater(client.search('fictional'),
            throwsA(_failure(LrclibFailure.invalidResponse)));
      });
    }

    for (final knownLength in [true, false]) {
      test('bounds ${knownLength ? 'declared' : 'chunked'} response bytes',
          () async {
        handle = (request) async {
          request.response.headers.contentType = ContentType.json;
          if (knownLength) {
            request.response.contentLength = LrclibClient.maxResponseBytes + 1;
          }
          final chunk = List.filled(64 * 1024, 32);
          for (var i = 0; i < 64; i++) {
            request.response.add(chunk);
            if (!knownLength) await request.response.flush();
          }
          request.response.add([32]);
          await request.response.close();
        };
        await expectLater(client.search('fictional'),
            throwsA(_failure(LrclibFailure.invalidResponse)));
      });
    }

    test('rejects oversized lyrics even in a small enough JSON response',
        () async {
      handle = (request) => _json(
          request, [_entry()..['syncedLyrics'] = 'é' * (1024 * 1024 ~/ 2 + 1)]);
      await expectLater(client.search('fictional'),
          throwsA(_failure(LrclibFailure.invalidResponse)));
    });

    test('sequential requests pause 250 ms after the previous response',
        () async {
      final firstArrived = Completer<void>();
      final releaseFirst = Completer<void>();
      DateTime? firstFinished;
      handle = (request) async {
        if (received.length == 1) {
          firstArrived.complete();
          await releaseFirst.future;
          firstFinished = DateTime.now();
        }
        await _json(request, [_entry()]);
      };
      final first = client.search('first fictional query');
      await firstArrived.future;
      final second = client.search('second fictional query');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(received, hasLength(1));
      releaseFirst.complete();
      await Future.wait([first, second]);
      expect(started[1].difference(firstFinished!).inMilliseconds,
          greaterThanOrEqualTo(245));
    });

    test('429 Retry-After seconds blocks queued and new work without retries',
        () async {
      handle = (request) async {
        request.response.statusCode = 429;
        request.response.headers.set(HttpHeaders.retryAfterHeader, '1');
        await request.response.close();
      };
      final before = DateTime.now().toUtc();
      final first = expectLater(
          client.search('fictional'),
          throwsA(_failure(LrclibFailure.rateLimited)
              .having((error) => error.retryAt, 'retryAt', isNotNull)));
      final queued = expectLater(
          client.get(17), throwsA(_failure(LrclibFailure.rateLimited)));
      await Future.wait([first, queued]);
      await expectLater(client.search('fictional again'),
          throwsA(_failure(LrclibFailure.rateLimited)));
      expect(received, hasLength(1));
      handle = (request) => _json(request, _entry());
      await Future<void>.delayed(const Duration(milliseconds: 1050));
      expect((await client.get(17)).id, 17);
      expect(started.last.toUtc().difference(before).inMilliseconds,
          greaterThanOrEqualTo(1000));
      expect(received, hasLength(2));
    });

    test('HTTP-date Retry-After is retained, including after cancellation',
        () async {
      final until = DateTime.now().toUtc().add(const Duration(seconds: 30));
      final header = HttpDate.format(until);
      handle = (request) async {
        request.response.statusCode = 429;
        request.response.headers.set(HttpHeaders.retryAfterHeader, header);
        await request.response.close();
      };
      final failure = _failure(LrclibFailure.rateLimited)
          .having((error) => error.retryAt, 'retryAt', HttpDate.parse(header));
      await expectLater(client.get(17), throwsA(failure));
      client.cancel();
      await expectLater(client.get(17), throwsA(failure));
      expect(received, hasLength(1));
    });

    test('invalid Retry-After has a conservative bounded local fallback',
        () async {
      handle = (request) async {
        request.response.statusCode = 429;
        request.response.headers.set(HttpHeaders.retryAfterHeader, 'invalid');
        await request.response.close();
      };
      final before = DateTime.now().toUtc();
      await expectLater(
          client.get(17),
          throwsA(_failure(LrclibFailure.rateLimited).having(
              (error) => error.retryAt!.difference(before).inSeconds,
              'cooldown seconds',
              inInclusiveRange(59, 61))));
      await expectLater(
          client.get(17), throwsA(_failure(LrclibFailure.rateLimited)));
      expect(received, hasLength(1));
    });

    test('deadline covers stalled response headers with no retry', () async {
      client.dispose();
      client = LrclibClient(
          testBaseUri: Uri.parse('http://127.0.0.1:${server.port}'),
          timeout: const Duration(milliseconds: 100));
      handle = (request) async {};
      final watch = Stopwatch()..start();
      await expectLater(
          client.get(17), throwsA(_failure(LrclibFailure.timeout)));
      expect(watch.elapsedMilliseconds, lessThan(1500));
      expect(received, hasLength(1));
    });

    test('deadline covers a stalled body rather than each individual chunk',
        () async {
      client.dispose();
      client = LrclibClient(
          testBaseUri: Uri.parse('http://127.0.0.1:${server.port}'),
          timeout: const Duration(milliseconds: 100));
      handle = (request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write('[');
        await request.response.flush();
      };
      await expectLater(
          client.search('fictional'), throwsA(_failure(LrclibFailure.timeout)));
      expect(received, hasLength(1));
    });

    for (final dispose in [false, true]) {
      test('${dispose ? 'dispose' : 'cancel'} aborts I/O and all queued calls',
          () async {
        final arrived = Completer<void>();
        handle = (request) async {
          request.response.headers.contentType = ContentType.json;
          request.response.write('[');
          await request.response.flush();
          arrived.complete();
        };
        final reason =
            dispose ? LrclibFailure.disposed : LrclibFailure.cancelled;
        final active =
            expectLater(client.search('fictional'), throwsA(_failure(reason)));
        await arrived.future;
        final queued = expectLater(client.get(17), throwsA(_failure(reason)));
        final watch = Stopwatch()..start();
        if (dispose) {
          client.dispose();
          client.dispose();
        } else {
          client.cancel();
        }
        await Future.wait([active, queued]);
        expect(watch.elapsedMilliseconds, lessThan(500));
        expect(received, hasLength(1));
        if (dispose) {
          await expectLater(
              client.get(17), throwsA(_failure(LrclibFailure.disposed)));
        } else {
          handle = (request) => _json(request, _entry());
          expect((await client.get(17)).id, 17);
          expect(received, hasLength(2));
        }
      });
    }

    test('cancellation interrupts the spacing pause before opening a socket',
        () async {
      await client.search('fictional');
      final queued = expectLater(client.search('next fictional'),
          throwsA(_failure(LrclibFailure.cancelled)));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      client.cancel();
      await queued;
      expect(received, hasLength(1));
    });

    test('connection failures are friendly typed errors', () async {
      await server.close(force: true);
      await expectLater(
          client.get(17), throwsA(_failure(LrclibFailure.network)));
    });
  });
}
