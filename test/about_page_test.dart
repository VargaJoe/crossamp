import 'dart:io';
import 'dart:ui' as ui;

import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/services/release_metadata.dart';
import 'package:cross_amp/ui/about_page.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/skin/classic_auxiliary_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (size, android, imported, textScale) in [
    (const Size(320, 640), true, false, 1.0),
    (const Size(560, 360), false, false, 1.0),
    (const Size(320, 640), true, true, 1.6),
    (const Size(560, 360), false, true, 1.0),
  ]) {
    testWidgets(
        'About legal navigation at $size, imported=$imported, text=$textScale uses '
        '${android ? 'Android system Back' : 'desktop frame close'}',
        (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        ui.Image? sprite;
        SkinImageCache? skin;
        if (imported) {
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawColor(const Color(0xff28364a), BlendMode.src);
          final picture = recorder.endRecording();
          sprite = await tester.runAsync(() => picture.toImage(300, 320));
          picture.dispose();
          skin = SkinImageCache(
              mainBmp: sprite!,
              cbuttons: sprite,
              titleBar: sprite,
              posBar: sprite,
              numbers: sprite,
              playPaus: sprite,
              shufRep: sprite,
              volume: sprite,
              balance: sprite,
              eqMain: sprite,
              pledit: sprite,
              monoster: sprite,
              text: sprite,
              playlistNormal: const Color(0xffeeddbb),
              playlistCurrent: const Color(0xffffbb66),
              playlistBackground: const Color(0xff171e2d),
              playlistSelectedBackground: const Color(0xff543524));
          addTearDown(sprite.dispose);
        }
        // The actual bundled files use real async IO, outside the fake clock.
        await tester.runAsync(() async {
          for (final asset in [
            'LICENSE',
            'licenses/CrossAmp-artwork.txt',
            'assets/visualizations/NOTICE.md',
            'assets/visualizations/licenses/LGPL-3.0.txt',
            'assets/visualizations/licenses/GLEW-LICENSE.txt',
            'assets/visualizations/licenses/Android-streaming-NOTICES.txt',
            'assets/release-notices/THIRD_PARTY_NOTICES.txt',
            'assets/release-notices/LICENSE_TEXTS.txt',
          ]) {
            await rootBundle.loadString(asset);
          }
          final fullLicenses = await rootBundle
              .loadString('assets/release-notices/LICENSE_TEXTS.txt');
          expect(fullLicenses, isNot(contains('notices/flutter-generated/')));
          expect(fullLicenses, contains('CrossAmp Code License 2.0'));
          expect(
              fullLicenses,
              contains(
                  'CrossAmp Artwork, Skins and Visualizations License 1.1'));
          expect(fullLicenses, contains('Mozilla Public License Version 2.0'));
          expect(fullLicenses,
              isNot(matches(RegExp(r'\bcross_amp\s+MIT License'))));
        });
        await tester.pumpWidget(MaterialApp(
            builder: (context, child) => CrossAmpFeatureScope(
                mobile: android,
                skin: skin,
                child: MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(textScale)),
                    child: child!)),
            home: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                                builder: (_) =>
                                    CrossAmpAboutPage(android: android))),
                        child: const Text('Open About'))))));
        await tester.tap(find.text('Open About'));
        await tester.pumpAndSettle();
        expect(find.text('CrossAmp $crossAmpVersion'), findsOneWidget);
        expect(find.text(crossAmpTagline), findsOneWidget);
        expect(find.bySemanticsLabel('CrossAmp mark'), findsOneWidget);
        expect(find.textContaining('2026 VargaJoe'), findsOneWidget);
        expect(find.textContaining('not affiliated'), findsOneWidget);

        void expectNavigation() {
          expect(find.byType(CrossAmpPage), findsOneWidget);
          expect(find.byType(AppBar), findsNothing);
          expect(find.byType(BackButton), findsNothing);
          expect(find.byTooltip('Back'), findsNothing);
          expect(find.byType(ClassicAuxiliaryPanel),
              android ? findsNothing : findsOneWidget);
          expect(find.byKey(const ValueKey('auxiliary-close')),
              android ? findsNothing : findsOneWidget);
          final page = tester.element(find.byType(CrossAmpPage));
          expect(CrossAmpFeatureScope.of(page).skin, same(skin));
          if (skin != null) {
            expect(Theme.of(page).colorScheme.onSurface, skin.playlistNormal);
            if (!android) {
              expect(
                  tester
                      .widget<ClassicAuxiliaryPanel>(
                          find.byType(ClassicAuxiliaryPanel))
                      .skin,
                  same(skin));
            }
          }
        }

        expectNavigation();

        Future<void> open(String label) async {
          final entry = find.text(label);
          await tester.scrollUntilVisible(entry.hitTestable(), 160,
              scrollable: find
                  .descendant(
                      of: find.byType(ListView).first,
                      matching: find.byType(Scrollable))
                  .first);
          await tester.pumpAndSettle();
          if (label == 'CrossAmp Code License 2.0' &&
              !android &&
              Platform.isLinux) {
            expect(
                find.textContaining('Linux source checkout'), findsOneWidget);
            expect(find.textContaining('CrossAmp-source.zip'), findsNothing);
          } else if (label == 'CrossAmp Code License 2.0') {
            expect(find.textContaining('CrossAmp-source.zip'), findsOneWidget);
          }
          await tester.tap(entry.hitTestable());
          await tester.pump();
          // Large offline notices load outside the fake clock. Wait for the
          // document instead of assuming it can be decoded in one frame.
          final loading =
              find.byType(CircularProgressIndicator, skipOffstage: false);
          for (var i = 0;
              i < 100 && (i == 0 || loading.evaluate().isNotEmpty);
              i++) {
            await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 25));
            });
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(loading, findsNothing, reason: label);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expectNavigation();
        }

        Future<void> back() async {
          expectNavigation();
          if (android) {
            await tester.binding.handlePopRoute();
          } else {
            await tester.tap(find.byKey(const ValueKey('auxiliary-close')));
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (find.byType(CrossAmpPage).evaluate().isNotEmpty) {
            expectNavigation();
          }
        }

        await open('CrossAmp Code License 2.0');
        expect(find.textContaining('Commercial exploitation of CrossAmp'),
            findsOneWidget);
        await back();
        await open('Privacy & local data');
        expect(
            find.textContaining('Exported playlists include'), findsOneWidget);
        await tester.scrollUntilVisible(
            find.textContaining('servers receive the connection'), 160,
            scrollable: find.byType(Scrollable).first);
        expect(find.textContaining('servers receive the connection'),
            findsOneWidget);
        await tester.scrollUntilVisible(find.textContaining('to LRCLIB'), 160,
            scrollable: find.byType(Scrollable).first);
        expect(
            find.textContaining(
                'Audio files and local file paths are not sent'),
            findsOneWidget);
        expect(find.textContaining('unavailable in this Android release'),
            findsNothing);
        await back();
        await open('Native libraries & bundled assets');
        await open('Distribution & asset notices');
        expect(find.textContaining('# projectM visualization notices'),
            findsOneWidget);
        await back();
        await open('CrossAmp artwork, skins & visualizations 1.1');
        expect(find.textContaining('You may redistribute complete'),
            findsOneWidget);
        await back();
        await open('GNU LGPL 3');
        expect(find.textContaining('GNU LESSER GENERAL PUBLIC LICENSE'),
            findsOneWidget);
        await back();
        await open('GLEW');
        expect(find.textContaining('Milan Ikits'), findsOneWidget);
        await back();
        await back();
        await open('Release dependency notices');
        expect(find.textContaining('Symphonia components use MPL-2.0'),
            findsOneWidget);
        expect(
            find.textContaining(!android && Platform.isLinux
                ? 'build/linux/notices'
                : 'only partially collected'),
            findsOneWidget);
        await open('Dependency inventory & source locations');
        expect(find.textContaining('CrossAmp runtime dependency notices'),
            findsOneWidget);
        await back();
        await open('Full dependency license texts');
        expect(find.textContaining('CrossAmp release dependency licence texts'),
            findsOneWidget);
        await back();
        await back();
        await open('Flutter & package licenses');
        expect(find.byType(LicensePage), findsNothing);
        final page =
            tester.widget<BundledNoticePage>(find.byType(BundledNoticePage));
        expect(page.asset, 'NOTICES.Z');
        expect(find.byType(SelectableText), findsWidgets);
        await back();
        expect(find.byType(CrossAmpAboutPage), findsOneWidget);
        await back();
        expect(find.byType(CrossAmpAboutPage), findsNothing);
        expect(find.text('Open About'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    });
  }
}
