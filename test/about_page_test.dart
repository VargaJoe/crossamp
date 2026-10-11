import 'package:cross_amp/services/release_metadata.dart';
import 'package:cross_amp/ui/about_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (size, android) in [
    (const Size(320, 640), true),
    (const Size(560, 360), false),
  ]) {
    testWidgets('About and offline legal pages work at $size with Back',
        (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        // The actual bundled files use real async IO, outside the fake clock.
        await tester.runAsync(() async {
          for (final asset in [
            'assets/visualizations/licenses/CrossAmp-MIT.txt',
            'assets/visualizations/NOTICE.md',
            'assets/visualizations/licenses/LGPL-3.0.txt',
            'assets/visualizations/licenses/GLEW-LICENSE.txt',
            'assets/release-notices/THIRD_PARTY_NOTICES.txt',
            'assets/release-notices/LICENSE_TEXTS.txt',
          ]) {
            await rootBundle.loadString(asset);
          }
        });
        await tester.pumpWidget(MaterialApp(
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

        Future<void> open(String label) async {
          final entry = find.text(label);
          await tester.scrollUntilVisible(entry.hitTestable(), 160,
              scrollable: find
                  .descendant(
                      of: find.byType(ListView).first,
                      matching: find.byType(Scrollable))
                  .first);
          await tester.pumpAndSettle();
          await tester.tap(entry.hitTestable());
          await tester.pump();
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          await tester.pump();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        Future<void> back() async {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await open('CrossAmp MIT License');
        expect(find.textContaining('Permission is hereby granted'),
            findsOneWidget);
        await back();
        await open('Privacy & local data');
        expect(
            find.textContaining('Exported playlists include'), findsOneWidget);
        expect(
            find.textContaining(android
                ? 'unavailable in this Android release'
                : 'servers receive the connection'),
            findsOneWidget);
        await back();
        await open('Native libraries & bundled assets');
        await open('Distribution & asset notices');
        expect(find.textContaining('# projectM visualization notices'),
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
        expect(find.textContaining('only partially collected'), findsOneWidget);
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
        expect(find.byType(LicensePage), findsOneWidget);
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
