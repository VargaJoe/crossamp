import 'dart:io';

import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/ui/media_library_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'media_library_test.dart' show FixtureLibraryAccess, song, second;

void main() {
  for (final (size, textScale) in [
    (const Size(275, 348), 1.0),
    (const Size(390, 760), 1.0),
    (const Size(760, 360), 1.0),
    (const Size(320, 640), 1.6),
  ]) {
    testWidgets(
        'library scrolls and queues selected music at $size, text $textScale',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('crossamp-library-ui-')))!;
      final access = FixtureLibraryAccess()..files = [song, second];
      final library = (await tester.runAsync(() async => MediaLibrary(
          storage: File('${dir.path}/library.json'),
          access: access,
          watch: false)))!;
      final queue = <List<String>>[];
      final modes = <SourceAddMode>[];
      try {
        await tester.runAsync(() async {
          await library.initialize();
          await library.addSource(
              locator: 'fixture', name: 'Fixture music', android: false);
          await library.savePlaylist('Repeat', ['a', 'b', 'a']);
        });
        await tester.pumpWidget(MaterialApp(
            builder: (context, child) => CrossAmpFeatureScope(
                mobile: size.width < 400,
                child: MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(textScale)),
                    child: child!)),
            home: MediaLibraryPage(
                library: library,
                onAddSource: () async {},
                onQueue: (ids, mode) async {
                  queue.add(ids);
                  modes.add(mode);
                })));
        await tester.pumpAndSettle();
        expect(find.byType(CrossAmpPage), findsOneWidget);
        expect(
            size.width < 400
                ? find.text('Media library')
                : find.bySemanticsLabel('Move Media library'),
            findsOneWidget);
        await tester.scrollUntilVisible(
            find.text('Select shown').hitTestable(), 100,
            scrollable: find.byType(Scrollable).first);
        await tester.tap(find.text('Select shown'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
            find.text('Append, keep playback').hitTestable(), 100,
            scrollable: find.byType(Scrollable).first);
        await tester.tap(find.text('Append, keep playback'));
        await tester.pumpAndSettle();
        expect(queue.single.toSet(), {'a', 'b'});
        expect(modes.single, SourceAddMode.appendKeepState);
        queue.clear();
        modes.clear();
        await tester.scrollUntilVisible(find.text('Repeat').hitTestable(), -100,
            scrollable: find.byType(Scrollable).first);
        await tester.tap(find.text('Repeat'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
            find.text('Select shown').hitTestable(), 100,
            scrollable: find.byType(Scrollable).first);
        await tester.tap(find.text('Select shown'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
            find.text('Replace queue and play').hitTestable(), 100,
            scrollable: find.byType(Scrollable).first);
        await tester.tap(find.text('Replace queue and play'));
        await tester.pumpAndSettle();
        expect(queue.single, ['a', 'b', 'a']);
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
}
