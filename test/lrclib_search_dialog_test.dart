import 'dart:async';

import 'package:cross_amp/services/karaoke/lrclib_client.dart';
import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/karaoke/lrclib_search_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _rawLrc = '[ar:Reference artist]\n[00:01.20]First line\n'
    '[00:03.40]Second line';

Map<String, dynamic> _result({int id = 71, bool instrumental = false}) => {
      'id': id,
      'trackName': 'Reference song $id',
      'artistName': 'Reference artist',
      'albumName': 'Reference album',
      'duration': 186.0,
      'instrumental': instrumental,
      'hasSyncedLyrics': !instrumental,
      'hasPlainLyrics': !instrumental,
    };

Map<String, dynamic> _preview({
  int id = 71,
  int ticket = 18,
  String synced = _rawLrc,
  String plain = 'First line\nSecond line',
  bool instrumental = false,
}) =>
    {
      ..._result(id: id, instrumental: instrumental),
      'syncedLyrics': synced,
      'plainLyrics': plain,
      'ticket': ticket,
    };

Future<void> _open(
  WidgetTester tester, {
  bool existing = false,
  double scale = 1,
  String initialQuery = 'Reference artist Reference song',
  Future<List<Map<String, dynamic>>> Function(String)? search,
  Future<Map<String, dynamic>> Function(int)? preview,
  Future<void> Function(int, int, bool)? save,
  Future<void> Function()? cancel,
  ValueChanged<bool?>? closed,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: CrossAmpTheme.material,
    builder: (context, child) => MediaQuery(
      data:
          MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          child: const Text('Open lyrics'),
          onPressed: () async {
            final result = await showDialog<bool>(
              context: context,
              builder: (_) => LrclibSearchDialog(
                trackTitle: 'The selected local recording',
                initialQuery: initialQuery,
                trackDurationMs: 180000,
                existingLyrics: existing,
                onSearch: search ?? (_) async => [_result()],
                onPreview: preview ?? (_) async => _preview(),
                onSave: save ?? (_, __, ___) async {},
                onCancel: cancel ?? () async {},
              ),
            );
            closed?.call(result);
          },
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Open lyrics'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _searchAndPreview(WidgetTester tester) async {
  await _tap(tester, find.byKey(const ValueKey('lrclib-search')));
  // At large text sizes a metadata card can exceed its bounded result pane.
  // Its title remains a real tap target while the rest scrolls within the pane.
  await _tap(tester, find.text('Reference song 71').first);
}

void main() {
  for (final existing in [false, true]) {
    testWidgets(
        'explicit search, raw preview and ${existing ? 'replacement' : 'save'} '
        'require separate user actions', (tester) async {
      final queries = <String>[];
      final previews = <int>[];
      final saves = <(int, int, bool)>[];
      bool? closed;
      await _open(tester,
          existing: existing,
          search: (query) async {
            queries.add(query);
            return [_result()];
          },
          preview: (id) async {
            previews.add(id);
            return _preview();
          },
          save: (id, ticket, plain) async => saves.add((id, ticket, plain)),
          closed: (result) => closed = result);

      expect(queries, isEmpty);
      expect(previews, isEmpty);
      expect(saves, isEmpty);
      expect(
          find.text('Your search text is sent to LRCLIB. '
              'Audio files stay on this device.'),
          findsOneWidget);
      final field = find.byKey(const ValueKey('lrclib-query'));
      expect(tester.widget<TextField>(field).controller!.text,
          'Reference artist Reference song');
      await tester.enterText(field, '  Custom artist and title  ');
      await tester.pump(const Duration(seconds: 1));
      expect(queries, isEmpty);

      await _tap(tester, find.byKey(const ValueKey('lrclib-search')));
      expect(queries, ['Custom artist and title']);
      expect(previews, isEmpty);
      expect(saves, isEmpty);
      expect(find.text('Album: Reference album'), findsOneWidget);
      expect(find.textContaining('6.0 s longer'), findsOneWidget);
      expect(find.textContaining('Large duration difference'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('lrclib-result-71')));
      expect(previews, [71]);
      expect(saves, isEmpty);
      final timed = tester.widget<SelectableText>(
          find.byKey(const ValueKey('lrclib-timed-preview')));
      expect(timed.data, _rawLrc);
      expect(timed.textSpan, isNull);
      expect(timed.style!.color, CrossAmpTheme.text);
      expect(
          find.text(existing ? 'Replace saved LRC' : 'Save LRC for this track'),
          findsOneWidget);
      if (existing) {
        expect(find.textContaining('Saving replaces the lyrics already saved'),
            findsOneWidget);
      }
      await _tap(tester, find.byKey(const ValueKey('lrclib-save-timed')));
      await tester.pumpAndSettle();
      expect(saves, [(71, 18, false)]);
      expect(closed, isTrue);
      expect(find.byType(LrclibSearchDialog), findsNothing);
    });
  }

  testWidgets('plain-only fallback is explicitly untimed and saved as plain',
      (tester) async {
    final saves = <(int, int, bool)>[];
    await _open(tester,
        preview: (_) async => _preview(synced: ''),
        save: (id, ticket, plain) async => saves.add((id, ticket, plain)));
    await _searchAndPreview(tester);
    expect(find.byKey(const ValueKey('lrclib-save-timed')), findsNothing);
    expect(find.text('Plain lyrics (untimed fallback)'), findsOneWidget);
    expect(find.text('Plain lyrics have no karaoke synchronization.'),
        findsOneWidget);
    expect(
        tester
            .widget<SelectableText>(
                find.byKey(const ValueKey('lrclib-plain-preview')))
            .data,
        'First line\nSecond line');
    await _tap(tester, find.byKey(const ValueKey('lrclib-save-plain')));
    await tester.pumpAndSettle();
    expect(saves, [(71, 18, true)]);
  });

  testWidgets('instrumental and empty results cannot be saved', (tester) async {
    var saves = 0;
    var empty = false;
    await _open(tester,
        preview: (_) async => empty
            ? _preview(synced: '', plain: '')
            : _preview(instrumental: true),
        save: (_, __, ___) async => saves++);
    await _searchAndPreview(tester);
    expect(find.textContaining('This result is marked instrumental'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('lrclib-save-timed')), findsNothing);
    expect(find.byKey(const ValueKey('lrclib-save-plain')), findsNothing);
    empty = true;
    await _tap(tester, find.byKey(const ValueKey('lrclib-result-71')));
    expect(
        find.text('No lyrics are available for this result.'), findsOneWidget);
    expect(find.byKey(const ValueKey('lrclib-save-timed')), findsNothing);
    expect(find.byKey(const ValueKey('lrclib-save-plain')), findsNothing);
    expect(saves, 0);
  });

  testWidgets('blank, offline, rate limit and no results allow explicit retry',
      (tester) async {
    var searches = 0;
    await _open(tester, initialQuery: ' ', search: (_) async {
      searches++;
      if (searches == 1) throw Exception('offline private source path');
      if (searches == 2) throw Exception('HTTP 429 private provider key');
      if (searches == 3) return [];
      return [_result()];
    });
    final button = find.byKey(const ValueKey('lrclib-search'));
    await _tap(tester, button);
    expect(searches, 0);
    expect(find.text('Enter an artist or song title.'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('lrclib-query')), 'Artist Song');
    await _tap(tester, button);
    expect(
        find.text('Could not reach LRCLIB. '
            'Check your connection and try again.'),
        findsOneWidget);
    expect(find.textContaining('private source path'), findsNothing);
    await _tap(tester, button);
    expect(find.text('LRCLIB is busy. Please wait a little and try again.'),
        findsOneWidget);
    await _tap(tester, button);
    expect(find.text('No results. Try a different artist or title.'),
        findsOneWidget);
    await _tap(tester, button);
    expect(find.byKey(const ValueKey('lrclib-result-71')), findsOneWidget);
    expect(searches, 4);
  });

  testWidgets('preview and save failures keep retry actions available',
      (tester) async {
    var previews = 0;
    var saves = 0;
    await _open(tester, preview: (_) async {
      if (++previews == 1) throw Exception('preview failed');
      return _preview();
    }, save: (_, __, ___) async {
      if (++saves == 1) throw Exception('save failed');
    });
    await _searchAndPreview(tester);
    expect(find.text('Could not load this preview. Please try again.'),
        findsOneWidget);
    await _tap(tester, find.text('Retry preview'));
    final save = find.byKey(const ValueKey('lrclib-save-timed'));
    await _tap(tester, save);
    expect(find.byType(LrclibSearchDialog), findsOneWidget);
    expect(find.text('Could not save these lyrics. Please try again.'),
        findsOneWidget);
    await _tap(tester, save);
    await tester.pumpAndSettle();
    expect(saves, 2);
    expect(find.byType(LrclibSearchDialog), findsNothing);
  });

  for (final failure in [
    (
      LrclibFailure.rateLimited,
      'LRCLIB is limiting requests. Please wait before searching again.',
      'LRCLIB is busy. Please wait a little and try again.',
    ),
    (
      LrclibFailure.timeout,
      'LRCLIB took too long to respond. Try again.',
      'LRCLIB took too long to respond. Please try again.',
    ),
    (
      LrclibFailure.network,
      'Could not connect to LRCLIB. Check your connection and try again.',
      'Could not reach LRCLIB. Check your connection and try again.',
    ),
  ]) {
    testWidgets('actual ${failure.$1.name} message gives actionable retry',
        (tester) async {
      var searches = 0;
      final error = LrclibException(failure.$1);
      expect(error.message, failure.$2);
      await _open(tester, search: (_) async {
        if (++searches == 1) throw error;
        return [_result()];
      });
      final search = find.byKey(const ValueKey('lrclib-search'));
      await _tap(tester, search);
      expect(find.text(failure.$3), findsOneWidget);
      await _tap(tester, search);
      expect(find.byKey(const ValueKey('lrclib-result-71')), findsOneWidget);
    });
  }

  testWidgets('recording and preview changes show safe recovery instructions',
      (tester) async {
    var searches = 0;
    await _open(tester, search: (_) async {
      if (++searches == 1) {
        throw StateError(
            'The selected recording changed. Open lyrics search again.');
      }
      return [_result()];
    }, save: (_, __, ___) async {
      throw StateError('Lyrics preview changed. Select the result again.');
    });
    await _tap(tester, find.byKey(const ValueKey('lrclib-search')));
    expect(
        find.text('The selected recording changed. Open lyrics search again.'),
        findsOneWidget);
    await _searchAndPreview(tester);
    await _tap(tester, find.byKey(const ValueKey('lrclib-save-timed')));
    expect(find.text('Lyrics preview changed. Select the result again.'),
        findsOneWidget);
    expect(find.textContaining('Bad state:'), findsNothing);
  });

  testWidgets('canceling Save removes stale save actions until a fresh preview',
      (tester) async {
    final pending = Completer<void>();
    final saves = <(int, int, bool)>[];
    var previews = 0;
    var cancellations = 0;
    await _open(tester,
        preview: (_) async => _preview(ticket: 18 + previews++),
        save: (id, ticket, plain) async {
          saves.add((id, ticket, plain));
          if (saves.length == 1) await pending.future;
        },
        cancel: () async => cancellations++);
    await _searchAndPreview(tester);
    await _tap(tester, find.byKey(const ValueKey('lrclib-save-timed')));
    await _tap(tester, find.text('Cancel request'));
    expect(cancellations, 1);
    expect(find.byKey(const ValueKey('lrclib-timed-preview')), findsNothing);
    expect(find.byKey(const ValueKey('lrclib-save-timed')), findsNothing);
    expect(find.byKey(const ValueKey('lrclib-save-plain')), findsNothing);
    expect(find.text('Retry preview'), findsOneWidget);
    pending.complete();
    await tester.pump();
    expect(find.byType(LrclibSearchDialog), findsOneWidget);
    expect(saves, [(71, 18, false)]);
    await _tap(tester, find.text('Retry preview'));
    await _tap(tester, find.byKey(const ValueKey('lrclib-save-timed')));
    await tester.pumpAndSettle();
    expect(saves, [(71, 18, false), (71, 19, false)]);
    expect(find.byType(LrclibSearchDialog), findsNothing);
  });

  testWidgets('new search and request cancellation ignore stale completions',
      (tester) async {
    final first = Completer<List<Map<String, dynamic>>>();
    final second = Completer<List<Map<String, dynamic>>>();
    final latePreview = Completer<Map<String, dynamic>>();
    var searches = 0;
    var cancellations = 0;
    await _open(tester,
        search: (_) => ++searches == 1 ? first.future : second.future,
        preview: (_) => latePreview.future,
        cancel: () async => cancellations++);
    final search = find.byKey(const ValueKey('lrclib-search'));
    await _tap(tester, search);
    await _tap(tester, search);
    expect(cancellations, 1);
    second.complete([_result(id: 72)]);
    await tester.pump();
    first.complete([_result()]);
    await tester.pump();
    expect(find.byKey(const ValueKey('lrclib-result-72')), findsOneWidget);
    expect(find.byKey(const ValueKey('lrclib-result-71')), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('lrclib-result-72')));
    await _tap(tester, find.text('Cancel request'));
    expect(cancellations, 2);
    latePreview.complete(_preview(id: 72));
    await tester.pump();
    expect(find.byKey(const ValueKey('lrclib-timed-preview')), findsNothing);
    expect(find.byKey(const ValueKey('lrclib-save-timed')), findsNothing);
    expect(find.text('Retry preview'), findsOneWidget);
    await _tap(tester, find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(cancellations, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'disposal cancels pending requests and safely ignores late errors',
      (tester) async {
    final pending = Completer<List<Map<String, dynamic>>>();
    var cancellations = 0;
    await _open(tester,
        search: (_) => pending.future,
        cancel: () async {
          cancellations++;
          throw Exception('cancellation transport unavailable');
        });
    await _tap(tester, find.byKey(const ValueKey('lrclib-search')));
    await _tap(tester, find.text('Cancel').last);
    await tester.pumpAndSettle();
    pending.completeError(Exception('late offline error'));
    await tester.pump();
    expect(cancellations, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360px phone with double text size scrolls without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _open(tester,
        existing: true,
        scale: 2,
        preview: (_) async => _preview(synced: _rawLrc * 2000));
    expect(tester.takeException(), isNull);
    await _searchAndPreview(tester);
    expect(tester.takeException(), isNull);
    final timed = tester.widget<SelectableText>(
        find.byKey(const ValueKey('lrclib-timed-preview')));
    expect(timed.data!.length, 16000);
    expect(find.text('Preview shortened. Saving keeps the complete lyrics.'),
        findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('lrclib-save-plain')));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Cancel').last);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
