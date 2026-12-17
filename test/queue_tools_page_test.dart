import 'dart:io';
import 'dart:ui' as ui;

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/skin_service.dart';
import 'package:cross_amp/ui/feature_chrome.dart';
import 'package:cross_amp/ui/queue_tools_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

class _QueuePlayer extends PlayerController {
  _QueuePlayer(File storage)
      : super(backend: FakeAudioBackend(), storage: storage, poll: false);

  @override
  void scheduleSave() {}
}

class _QueueSession extends PlayerSession {
  _QueueSession(PlayerController owner)
      : super(kind: 'main', rootId: '', window: null, owner: owner) {
    data = owner.toJson();
  }

  final commands = <(String, Map<String, dynamic>)>[];

  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    commands.add((op, Map.of(args)));
    // The operating system picker is outside this widget test. Playback and
    // queue operations continue through the real player/session command lane.
    if (op == 'files') return;
    await super.command(op, args);
    data = owner!.toJson();
    notifyListeners();
  }
}

void main() {
  for (final imported in [false, true]) {
    testWidgets(
        'queue search, append and scroll/jump work at 320px, text 2, '
        'imported=$imported', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('crossamp-queue-ui-')))!;
      final player = _QueuePlayer(File('${dir.path}/queue.json'));
      player.tracks = [
        for (var i = 0; i < 50; i++)
          TrackItem.occurrence(
              TrackItem('track$i.wav', 'Title $i', 10000, 'Artist $i',
                  'Album $i', true, 'library$i'),
              'occurrence$i')
      ];
      await player.playIndex(0);
      final session = _QueueSession(player);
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
      }
      try {
        await tester.pumpWidget(MaterialApp(
            builder: (context, child) => CrossAmpFeatureScope(
                mobile: true,
                skin: skin,
                child: MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: const TextScaler.linear(2)),
                    child: child!)),
            home: QueueToolsPage(session: session)));
        await tester.pumpAndSettle();
        if (skin != null) {
          expect(
              Theme.of(tester.element(find.byType(QueueToolsPage)))
                  .colorScheme
                  .onSurface,
              skin.playlistNormal);
        }
        final scrollable = find
            .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable))
            .first;
        Future<void> reveal(Finder finder, double delta) async {
          await tester.scrollUntilVisible(finder.hitTestable(), delta,
              scrollable: scrollable, maxScrolls: 100);
          await tester.pumpAndSettle();
          expect(finder.hitTestable(), findsOneWidget);
        }

        final append = find.text('Append files');
        await reveal(append, 120);
        await tester.tap(append);
        await tester.pump();
        expect(session.commands.last.$1, 'files');
        expect(session.commands.last.$2,
            {'addMode': SourceAddMode.appendKeepState.name});

        final lastTrack = find.widgetWithText(ListTile, 'Artist 49 – Title 49');
        await reveal(lastTrack, 240);
        await tester.tap(lastTrack);
        await tester.pumpAndSettle();
        expect(player.currentIndex, 49);
        expect(player.tracks[player.currentIndex].queueId, 'occurrence49');

        final search = find.byType(TextField);
        await reveal(search, -240);
        await tester.enterText(search, '4');
        await tester.pumpAndSettle();
        expect(find.text('1 of 50 tracks'), findsOneWidget);
        final fourthTrack = find.widgetWithText(ListTile, 'Artist 3 – Title 3');
        await reveal(fourthTrack, 120);
        await tester.tap(fourthTrack);
        await tester.pumpAndSettle();
        expect(player.currentIndex, 3);
        expect(player.tracks[player.currentIndex].queueId, 'occurrence3');

        await reveal(search, -120);
        await tester.enterText(search, 'Artist 49');
        await tester.pumpAndSettle();
        await reveal(lastTrack, 120);
        expect(lastTrack.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        session.dispose();
        player.dispose();
        sprite?.dispose();
        await tester.runAsync(() => dir.delete(recursive: true));
        await tester.binding.setSurfaceSize(null);
      }
    });
  }
}
