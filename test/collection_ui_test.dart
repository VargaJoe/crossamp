import 'dart:io';

import 'package:cross_amp/services/collection_file_editor.dart';
import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/ui/collection_dialogs.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'media_library_test.dart' show FixtureLibraryAccess, song, second;

void main() {
  Future<void> pumpForIo(WidgetTester tester, Future<void> operation) async {
    // Disk I/O runs on the real event loop, but its continuations from a tap
    // need the widget clock. Awaiting flush inside runAsync can deadlock.
    var completed = false;
    Future<void> pumpUntilDone() async {
      final elapsed = Stopwatch()..start();
      while (!completed && elapsed.elapsed < const Duration(seconds: 10)) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 1)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(completed, isTrue, reason: 'Collection operation did not finish');
    }

    await Future.wait<void>([
      operation.whenComplete(() => completed = true),
      pumpUntilDone(),
    ], eagerError: true);
  }

  Future<void> finishIo(
      WidgetTester tester, Future<void> operation, String button) async {
    // Rating and relinking write after the picker pops. The file editor
    // starts its rescan later, so a flush at tap time can also be too early.
    await pumpForIo(tester, operation);
    await tester.pumpAndSettle();
    expect(find.text(button), findsNothing);
  }

  for (final (size, textScale) in [
    (const Size(320, 640), 1.0),
    (const Size(760, 360), 1.0),
    (const Size(320, 640), 1.6),
  ]) {
    testWidgets('smart list editor saves real rules at $size, text $textScale',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      final dir = (await tester
          .runAsync(() => Directory.systemTemp.createTemp('collection-ui-')))!;
      final access = FixtureLibraryAccess()..files = [song, second];
      final library = (await tester.runAsync(() async => MediaLibrary(
          storage: File('${dir.path}/library.json'),
          access: access,
          watch: false)))!;
      try {
        await tester.runAsync(() async {
          await library.initialize();
          await library.addSource(
              locator: 'fixture', name: 'Music', android: false);
        });
        late Future<void> editing;
        await tester.pumpWidget(MaterialApp(
            builder: (context, child) => CrossAmpFeatureScope(
                mobile: size.width < 400,
                child: MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(textScale)),
                    child: child!)),
            home: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () =>
                            editing = editSmartPlaylist(context, library),
                        child: const Text('Open editor'))))));
        await tester.tap(find.text('Open editor'));
        await tester.pumpAndSettle();
        expect(find.text('Match all rules'), findsOneWidget);
        await tester.tap(find.text('Save smart list'));
        await finishIo(tester, editing, 'Save smart list');
        expect(library.smartLists.single.rules.length, 2);
        expect(library.smartLists.single.name, 'Highly rated');
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        library.dispose();
        await pumpForIo(tester, library.flush());
        await tester.runAsync(() async {
          await access.changesController.close();
          await dir.delete(recursive: true);
        });
        await tester.binding.setSurfaceSize(null);
      }
    });
  }

  testWidgets('large-text collection dialogs rate, inspect and relink an entry',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('collection-relink-ui-')))!;
    final access = FixtureLibraryAccess()..files = [song, second];
    final library = (await tester.runAsync(() async => MediaLibrary(
        storage: File('${dir.path}/library.json'),
        access: access,
        watch: false)))!;
    try {
      await tester.runAsync(() async {
        await library.initialize();
        await library.addSource(
            locator: 'fixture', name: 'Music', android: false);
        await library.savePlaylist('Keep original', [song.id]);
        final start = DateTime.utc(2026, 11, 1, 12);
        await library.recordListening(
            trackId: song.id,
            occurrenceId: 'fixture-occurrence',
            outcome: 'completed',
            startedAt: start,
            endedAt: start.add(const Duration(seconds: 1)),
            listenedMs: 1000);
        access.files = [second];
        await library.rescan();
      });
      late Future<void> rating, relinking;
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => CrossAmpFeatureScope(
              mobile: true,
              child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(2)),
                  child: child!)),
          home: Builder(
              builder: (context) => Scaffold(
                      body: Column(children: [
                    TextButton(
                        onPressed: () =>
                            rating = rateLibraryTrack(context, library, song),
                        child: const Text('Rate')),
                    TextButton(
                        onPressed: () => showListeningHistory(context, library,
                            trackId: song.id),
                        child: const Text('History')),
                    TextButton(
                        onPressed: () => relinking =
                            relinkLibraryTrack(context, library, song),
                        child: const Text('Relink')),
                  ])))));
      await tester.tap(find.text('Rate'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('★★★★★ (5 / 5)'), 100,
          scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('★★★★★ (5 / 5)'));
      await finishIo(tester, rating, '★★★★★ (5 / 5)');
      expect(library.stats(song.id).rating, 5);
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.textContaining('completed · 1s listened'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Relink'));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, 'Use this replacement');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      final scrollable = find
          .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable))
          .first;
      await tester.scrollUntilVisible(
          find.widgetWithText(TextField, 'Search replacement'), 100,
          scrollable: scrollable);
      await tester.enterText(
          find.widgetWithText(TextField, 'Search replacement'), 'Amber');
      await tester.pumpAndSettle();
      final replacement = find.widgetWithText(ListTile, 'Amber');
      await tester.scrollUntilVisible(replacement, 100, scrollable: scrollable);
      await tester.tap(replacement);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      await tester.tap(confirm);
      await finishIo(tester, relinking, 'Use this replacement');
      expect(library.track(song.id)!.locator, second.locator);
      expect(library.playlists.single.trackIds, [song.id]);
      expect(library.stats(song.id).rating, 5);
      expect(library.history.single.trackId, song.id);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      library.dispose();
      await pumpForIo(tester, library.flush());
      await tester.runAsync(() async {
        await access.changesController.close();
        await dir.delete(recursive: true);
      });
      await tester.binding.setSurfaceSize(null);
    }
  });

  testWidgets('file editor requires Save and rescans after explicit write',
      (tester) async {
    final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('collection-editor-ui-')))!;
    final access = FixtureLibraryAccess()..files = [song];
    final library = (await tester.runAsync(() async => MediaLibrary(
        storage: File('${dir.path}/library.json'),
        access: access,
        watch: false)))!;
    var writes = 0;
    final editor = CollectionFileEditor(
        isWindows: true,
        isAndroid: false,
        writer: (
            {required path,
            required title,
            required artist,
            required album,
            required genre,
            year,
            artworkPath,
            required removeArtwork}) async {
          writes++;
          access.files = [
            LibraryTrack.fromJson({...song.toJson(), 'title': title})
          ];
        });
    try {
      await tester.runAsync(() async {
        await library.initialize();
        await library.addSource(
            locator: 'fixture', name: 'Music', android: false);
        await library.setRating(song.id, 4);
      });
      late Future<void> editing;
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => editing = editLibraryTags(
                          context, library, song,
                          editor: editor),
                      child: const Text('Edit'))))));
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(writes, 0);
      await tester.enterText(
          find.widgetWithText(TextField, 'Title'), 'Edited fixture');
      await tester.tap(find.text('Save tags to file'));
      await finishIo(tester, editing, 'Save tags to file');
      expect(writes, 1);
      expect(library.track(song.id)!.title, 'Edited fixture');
      expect(library.stats(song.id).rating, 4);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      library.dispose();
      await pumpForIo(tester, library.flush());
      await tester.runAsync(() async {
        await access.changesController.close();
        await dir.delete(recursive: true);
      });
    }
  });
}
