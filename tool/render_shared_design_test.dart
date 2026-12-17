// Opt-in visual QA. Run explicitly; no personal files or audio are loaded:
// flutter test --no-pub tool/render_shared_design_test.dart
// Generated PNGs are kept under ignored build/karaoke-k1/shared-design.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/radio_catalog.dart';
import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/services/system_controls.dart';
import 'package:cross_amp/ui/about_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/media_library_page.dart';
import 'package:cross_amp/ui/queue_tools_page.dart';
import 'package:cross_amp/ui/radio_center.dart';
import 'package:cross_amp/ui/system_controls_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/media_library_test.dart' show FixtureLibraryAccess;
import '../test/player_controller_test.dart' show FakeAudioBackend;

class _Catalog extends RadioCatalog {
  @override
  Future<List<RadioStation>> search(RadioSearch query) async => [
        for (final (id, name, genre) in [
          ('jazz', 'Night Garden Jazz', 'jazz'),
          ('ambient', 'Northern Lights', 'ambient'),
          ('classical', 'Morning Strings', 'classical'),
        ])
          RadioStation(
              id: id,
              name: name,
              url: 'https://example.test/$id',
              country: 'Fixture country',
              language: 'English',
              tags: [genre]),
      ];
}

class _OutputBackend extends FakeAudioBackend implements OutputAudioBackend {
  @override
  Future<List<AudioOutput>> outputDevices() async => [
        const AudioOutput('fixture-speakers', 'Fixture speakers'),
        const AudioOutput('fixture-headphones', 'Fixture headphones'),
      ];
  @override
  Future<Playback> selectOutput(String? id) async => state;
}

class _Variant {
  const _Variant(this.name, this.size,
      {this.mobile = false, this.imported = false, this.textScale = 1});
  final String name;
  final Size size;
  final bool mobile, imported;
  final double textScale;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Flutter widget tests normally substitute Ahem. These host font bytes are
    // loaded for this opt-in render only; no fonts are copied into the repo.
    Future<ByteData> bytes(String path) async =>
        ByteData.sublistView(await File(path).readAsBytes());
    for (final (family, path) in [
      ('Segoe UI', 'C:/Windows/Fonts/segoeui.ttf'),
      ('monospace', 'C:/Windows/Fonts/consola.ttf'),
    ]) {
      await (FontLoader(family)..addFont(bytes(path))).load();
    }
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });
  const variants = [
    _Variant('desktop-default-560x360', Size(560, 360)),
    _Variant('desktop-synthetic-560x360', Size(560, 360), imported: true),
    _Variant('mobile-default-320x640-text2', Size(320, 640),
        mobile: true, textScale: 2),
    _Variant('mobile-synthetic-320x640-text2', Size(320, 640),
        mobile: true, imported: true, textScale: 2),
  ];
  for (final variant in variants) {
    testWidgets('render shared design ${variant.name}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = variant.size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final root = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('crossamp-design-fixtures-')))!;
      final image = _atlas();
      final skin = variant.imported ? _skin(image) : null;
      final access = FixtureLibraryAccess()
        ..files = [
          for (final (id, title, artist, album) in [
            ('blue', 'Blue Horizon', 'Garden Quartet', 'Evening Sessions'),
            ('amber', 'Amber Lights', 'Northern Ensemble', 'City Windows'),
            ('waves', 'Quiet Waves', 'Garden Quartet', 'Evening Sessions'),
            ('morning', 'Morning Strings', 'Silver Orchestra', 'First Light'),
          ])
            LibraryTrack(
                id: id,
                locator: 'fixture/$id.flac',
                title: title,
                artist: artist,
                album: album,
                genre: 'Instrumental',
                year: 2026,
                durationMs: 182000),
        ];
      final library = (await tester.runAsync(() async => MediaLibrary(
          storage: File('${root.path}/library.json'),
          access: access,
          watch: false)))!;
      final radio = (await tester.runAsync(
          () async => RadioLibrary(File('${root.path}/radio.json'))))!;
      final player = PlayerController(
          backend: _OutputBackend(),
          storage: File('${root.path}/queue.json'),
          poll: false);
      player.tracks = [
        for (final track in access.files)
          TrackItem(track.locator, track.title, track.durationMs, track.artist,
              track.album, true, track.id),
      ];
      final session =
          PlayerSession(kind: 'main', rootId: '', window: null, owner: player)
            ..data = {...player.toJson(), 'currentIndex': 1};
      final catalog = _Catalog();
      const channel = MethodChannel('crossamp/design-fixture-system');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'outputs'
              ? {
                  'description': 'Fixture Android media output',
                  'canChooseOutput': true,
                  'devices': [
                    {'name': 'Fixture phone speaker', 'selected': true}
                  ],
                }
              : {'hotkeys': true, 'hotkeyErrors': <String>[]});
      session.systemControls = SystemControls(
          storage: File('${root.path}/system.json'),
          channel: channel,
          platform:
              variant.mobile ? SystemPlatform.android : SystemPlatform.windows,
          command: (op, args) async {});
      final output = Directory('build/karaoke-k1/shared-design/screenshots');
      final manifest = <Map<String, dynamic>>[];
      final renderErrors = <String>[];
      final playlistName = TextEditingController(text: 'Evening mix');
      try {
        await tester.runAsync(() async {
          await library.initialize();
          await library.addSource(
              locator: 'fixture', name: 'Fixture music', android: false);
          await library.savePlaylist('Evening mix', ['blue', 'waves', 'amber']);
          await radio.initialize();
          await session.systemControls!.initialize();
          await rootBundle.load('assets/branding/crossamp-mark.png');
          await output.create(recursive: true);
        });
        Future<void> render(String name, Widget page,
            {Future<void> Function()? prepare}) async {
          final boundary = GlobalKey();
          final navigator = GlobalKey<NavigatorState>();
          debugPrint('Render fixture: ${variant.name}/$name');
          await tester.pumpWidget(MaterialApp(
            navigatorKey: navigator,
            builder: (context, child) => CrossAmpFeatureScope(
                mobile: variant.mobile,
                skin: skin,
                child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                        textScaler: TextScaler.linear(variant.textScale)),
                    child: RepaintBoundary(key: boundary, child: child!))),
            home: const SizedBox.expand(),
          ));
          // Actual feature pages open on the player's Navigator. Push a real
          // route so desktop X / mobile Back affordances match that usage.
          navigator.currentState!
              .push<void>(MaterialPageRoute(builder: (_) => page));
          await tester.pumpAndSettle();
          if (prepare != null) {
            await prepare();
            await tester.pumpAndSettle();
          }
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump(const Duration(milliseconds: 100));
          final exceptions = <String>[];
          Object? error;
          while ((error = tester.takeException()) != null) {
            exceptions.add(error.toString());
          }
          // The image is intentionally saved before the assertion, so a bad
          // layout still leaves concrete visual evidence for the reviewer.
          final rendered = (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImageSync(pixelRatio: 2);
          final bytes = await tester.runAsync(
              () => rendered.toByteData(format: ui.ImageByteFormat.png));
          rendered.dispose();
          final file = File('${output.path}/${variant.name}-$name.png');
          await tester.runAsync(() =>
              file.writeAsBytes(bytes!.buffer.asUint8List(), flush: true));
          manifest.add({
            'page': name,
            'path': file.path,
            'logicalSize':
                '${variant.size.width.toInt()}x${variant.size.height.toInt()}',
            'pngPixelRatio': 2,
            'textScale': variant.textScale,
            'syntheticSkin': variant.imported,
            'layoutErrors': exceptions
          });
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          renderErrors.addAll(exceptions.map((error) => '$name: $error'));
        }

        await render(
            'radio',
            RadioCenterPage(
                library: radio,
                player: player,
                catalog: catalog,
                onAdd: (_, __) async {}), prepare: () async {
          await tester.enterText(
              find.widgetWithText(TextField, 'Station name'), 'Garden');
          await tester.tap(find.byTooltip('Search stations'));
        });
        await render(
            'library',
            MediaLibraryPage(
                library: library,
                onAddSource: () async {},
                onQueue: (_, __) async {}));
        await render('queue', QueueToolsPage(session: session));
        await render('system', SystemControlsPage(session: session));
        await render('about', CrossAmpAboutPage(android: variant.mobile));
        await render(
            'dialog',
            CrossAmpDialog(
              title: const Text('Save playlist'),
              content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                        'Keep this selection as a local saved playlist.'),
                    const SizedBox(height: 12),
                    TextField(
                        controller: playlistName,
                        decoration:
                            const InputDecoration(labelText: 'Playlist name')),
                    const SizedBox(height: 12),
                    const Text('4 tracks · fixture media only'),
                  ]),
              actions: [
                TextButton(onPressed: () {}, child: const Text('Cancel')),
                FilledButton(onPressed: () {}, child: const Text('Save'))
              ],
            ));
        expect(renderErrors, isEmpty, reason: variant.name);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await File('${output.path}/${variant.name}-manifest.json')
              .writeAsString(
                  const JsonEncoder.withIndent('  ').convert(manifest));
          library.dispose();
          await library.flush();
          await radio.flush();
          radio.dispose();
          await access.changesController.close();
        });
        catalog.dispose();
        session.dispose();
        player.dispose();
        playlistName.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        image.dispose();
        await tester.runAsync(() => root.delete(recursive: true));
      }
    });
  }
}

ui.Image _atlas() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xff253142), BlendMode.src);
  void area(Rect rect, Color color) =>
      canvas.drawRect(rect, Paint()..color = color);
  const edge = Color(0xff45556f);
  const highlight = Color(0xff8ea7c5);
  area(const Rect.fromLTWH(0, 0, 25, 20), edge);
  area(const Rect.fromLTWH(127, 0, 25, 20), edge);
  area(const Rect.fromLTWH(153, 0, 25, 20), edge);
  area(const Rect.fromLTWH(0, 42, 12, 29), edge);
  area(const Rect.fromLTWH(31, 42, 20, 29), edge);
  area(const Rect.fromLTWH(179, 20, 25, 18), edge);
  area(const Rect.fromLTWH(0, 92, 12, 18), edge);
  area(const Rect.fromLTWH(256, 92, 20, 18), edge);
  for (final rect in [
    const Rect.fromLTWH(0, 0, 25, 1),
    const Rect.fromLTWH(127, 0, 25, 1),
    const Rect.fromLTWH(153, 0, 25, 1),
    const Rect.fromLTWH(0, 42, 1, 29),
    const Rect.fromLTWH(31, 42, 1, 29),
    const Rect.fromLTWH(179, 20, 25, 1)
  ]) {
    area(rect, highlight);
  }
  final picture = recorder.endRecording();
  final image = picture.toImageSync(276, 116);
  picture.dispose();
  return image;
}

SkinImageCache _skin(ui.Image image) => SkinImageCache(
    mainBmp: image,
    cbuttons: image,
    titleBar: image,
    posBar: image,
    numbers: image,
    playPaus: image,
    shufRep: image,
    volume: image,
    balance: image,
    eqMain: image,
    pledit: image,
    monoster: image,
    text: image,
    playlistNormal: const Color(0xffead6b6),
    playlistCurrent: const Color(0xffe8a852),
    playlistBackground: const Color(0xff151d2b),
    playlistSelectedBackground: const Color(0xff58442e));
