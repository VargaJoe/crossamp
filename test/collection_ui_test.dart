import 'dart:io';

import 'package:cross_amp/services/collection_file_editor.dart';
import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/ui/collection_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'media_library_test.dart' show FixtureLibraryAccess, song, second;

void main() {
  Future<void> finishIo(WidgetTester tester, String button) async {
    for (var i = 0; i < 200 && find.text(button).evaluate().isNotEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text(button), findsNothing);
    await tester.pumpAndSettle();
  }

  for (final size in [const Size(320, 640), const Size(760, 360)]) {
    testWidgets('smart list editor saves real rules at $size', (tester) async {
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
        await tester.pumpWidget(MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => editSmartPlaylist(context, library),
                        child: const Text('Open editor'))))));
        await tester.tap(find.text('Open editor'));
        await tester.pumpAndSettle();
        expect(find.text('Match all rules'), findsOneWidget);
        await tester.tap(find.text('Save smart list'));
        await finishIo(tester, 'Save smart list');
        expect(library.smartLists.single.rules.length, 2);
        expect(library.smartLists.single.name, 'Highly rated');
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        library.dispose();
        await tester.runAsync(() async {
          await library.flush();
          await access.changesController.close();
          await dir.delete(recursive: true);
        });
        await tester.binding.setSurfaceSize(null);
      }
    });
  }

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
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => editLibraryTags(context, library, song,
                          editor: editor),
                      child: const Text('Edit'))))));
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(writes, 0);
      await tester.enterText(
          find.widgetWithText(TextField, 'Title'), 'Edited fixture');
      await tester.tap(find.text('Save tags to file'));
      await finishIo(tester, 'Save tags to file');
      expect(writes, 1);
      expect(library.track(song.id)!.title, 'Edited fixture');
      expect(library.stats(song.id).rating, 4);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      library.dispose();
      await tester.runAsync(() async {
        await library.flush();
        await access.changesController.close();
        await dir.delete(recursive: true);
      });
    }
  });
}
