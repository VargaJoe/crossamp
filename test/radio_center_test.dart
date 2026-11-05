import 'dart:io';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/radio_catalog.dart';
import 'package:cross_amp/ui/radio_center.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

class FixtureCatalog extends RadioCatalog {
  RadioSearch? query;
  bool cancelled = false;
  @override
  Future<List<RadioStation>> search(RadioSearch query) async {
    this.query = query;
    return [
      RadioStation(
          id: 'fixture',
          name: 'Fixture Jazz',
          url: 'https://example.test/radio',
          country: 'Hungary',
          language: 'Hungarian',
          tags: ['jazz'])
    ];
  }

  @override
  void cancel() {
    cancelled = true;
    super.cancel();
  }
}

void main() {
  late Directory dir;
  late RadioLibrary library;
  late PlayerController player;
  late FixtureCatalog catalog;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('crossamp-radio-ui-');
    library = RadioLibrary(File('${dir.path}/radio.json'));
    await library.initialize();
    player = PlayerController(
        backend: FakeAudioBackend(),
        storage: File('${dir.path}/player.json'),
        poll: false);
    catalog = FixtureCatalog();
  });
  tearDown(() async {
    player.dispose();
    library.dispose();
    catalog.dispose();
    await library.flush();
    await dir.delete(recursive: true);
  });

  for (final (size, textScale) in [
    (const Size(360, 640), 1.0),
    (const Size(560, 360), 1.0),
    (const Size(640, 360), 1.0),
    (const Size(320, 640), 1.6),
  ]) {
    testWidgets(
        'catalog filters and queue modes work at $size, text $textScale',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final added = <(String, SourceAddMode)>[];
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => CrossAmpFeatureScope(
              mobile: size.width < 400,
              child: MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(textScale)),
                  child: child!)),
          home: RadioCenterPage(
              library: library,
              player: player,
              catalog: catalog,
              onAdd: (station, mode) async {
                added.add((station.name, mode));
              })));
      await tester.enterText(
          find.widgetWithText(TextField, 'Station name'), 'Jazz');
      await tester.tap(find.byTooltip('Country, language and genre filters'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Country'), 'HU');
      await tester.enterText(
          find.widgetWithText(TextField, 'Language'), 'Hungarian');
      await tester.enterText(
          find.widgetWithText(TextField, 'Genre / tag'), 'jazz');
      await tester.tap(find.byTooltip('Search stations'));
      await tester.pumpAndSettle();
      expect(catalog.query?.name, 'Jazz');
      expect(catalog.query?.country, 'HU');
      expect(catalog.query?.language, 'Hungarian');
      expect(catalog.query?.tag, 'jazz');
      expect(find.text('Fixture Jazz'), findsOneWidget);
      for (final mode in SourceAddMode.values) {
        await tester.tap(find.byTooltip('Add station to queue'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(radioAddModeLabel(mode)));
        await tester.pumpAndSettle();
        expect(added.last, ('Fixture Jazz', mode));
      }
      await tester.tap(find.text('Favorites'));
      await tester.pumpAndSettle();
      if (textScale > 1) {
        expect(
            tester.getSize(find.widgetWithText(TextButton, 'Favorites')).height,
            greaterThanOrEqualTo(48));
      }
      expect(find.text('Star a station to keep it here.'), findsOneWidget);
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(
          find.text('Stations appear after playback starts.'), findsOneWidget);
      await tester.tap(find.text('Manual'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Stream URL (HTTP / HTTPS / ICY)'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      expect(catalog.cancelled, isTrue);
    });
  }

  testWidgets('landscape keyboard keeps search and manual controls scrollable',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 360);
    tester.view.viewInsets = const FakeViewPadding(bottom: 190);
    addTearDown(tester.view.reset);
    player.radioConnectionState = 'Reconnecting in 5s (2/3)';
    library.storageError = 'Fixture storage error';
    await tester.pumpWidget(MaterialApp(
        home: RadioCenterPage(
            library: library,
            player: player,
            catalog: catalog,
            onAdd: (_, __) async {})));
    await tester.scrollUntilVisible(
        find.byTooltip('Country, language and genre filters'), 80,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Country, language and genre filters'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(TextField, 'Genre / tag'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Manual'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save and add station'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manual validation preserves queue and data on invalid URL',
      (tester) async {
    var added = false;
    await tester.pumpWidget(MaterialApp(
        home: RadioCenterPage(
            library: library,
            player: player,
            catalog: catalog,
            onAdd: (_, __) async {
              added = true;
            })));
    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Station name'), 'Local station');
    await tester.enterText(
        find.widgetWithText(TextField, 'Stream URL (HTTP / HTTPS / ICY)'),
        'file:///private');
    await tester.tap(find.text('Save and add station'));
    await tester.pumpAndSettle();
    expect(added, isFalse);
    expect(library.manualStations, isEmpty);
    expect(find.textContaining('HTTP(S) URL'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
