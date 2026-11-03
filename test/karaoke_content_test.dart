import 'package:cross_amp/ui/crossamp_theme.dart';
import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> fixture({
  int sequence = 1,
  int generation = 1,
  int position = 2000,
  bool active = true,
  bool valid = true,
  bool advancing = false,
  String status = 'paused',
}) =>
    {
      'active': active,
      'busy': false,
      'selectedId': 'local-1',
      'track': {
        'id': 'local-1',
        'title': 'Reference song',
        'locator': '/music/reference.wav',
        'durationMs': 10000,
      },
      'tracks': [
        {
          'id': 'local-1',
          'title': 'Reference song',
          'durationMs': 10000,
        }
      ],
      'song': {
        'trackId': 'local-1',
        'recordingId': 'recording-1',
        'assetId': 'lyrics-1',
        'lyricName': 'reference.lrc',
        'delayMs': 0,
        'sheet': {
          'originalText': '[00:01]Opening\n[00:02]Lead',
          'metadata': <String, dynamic>{},
          'cues': [
            {'timeMs': 1000, 'text': 'Opening'},
            {'timeMs': 2000, 'text': 'Lead'},
            {'timeMs': 2000, 'text': 'Harmony'},
            {'timeMs': 3000, 'text': 'Following line'},
            {'timeMs': 4000, 'text': ''},
            {'timeMs': 5000, 'text': 'Final line'},
          ],
          'warnings': <String>[],
        },
      },
      'timeline': {
        'sequence': sequence,
        'generation': generation,
        'positionMs': position,
        'status': status,
        'advancing': advancing,
        'valid': valid,
        'uncertaintyMs': 10,
      },
      'nextTitle': 'The next recording',
    };

Widget host(Map<String, dynamic> snapshot,
        {bool stageOnly = true,
        double scale = 1,
        bool fullscreen = false,
        bool compactStage = false,
        bool stageDetachable = false,
        Future<void> Function()? onFullscreen,
        ValueChanged<Map<String, dynamic>>? onPresentation,
        Future<void> Function(String, Map<String, dynamic>)? onCommand}) =>
    MaterialApp(
      theme: CrossAmpTheme.material,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: KaraokeContent(
            snapshot: snapshot,
            onCommand: onCommand ?? (_, __) async {},
            stageOnly: stageOnly,
            fullscreen: fullscreen,
            compactStage: compactStage,
            stageDetachable: stageDetachable,
            onFullscreen: onFullscreen,
            onPresentation: onPresentation,
          ),
        ),
      ),
    );

String current(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('karaoke-current'))).data!;

class SlowSubmissionPaint extends SingleChildRenderObjectWidget {
  const SlowSubmissionPaint({super.key, required super.child});
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _SlowSubmissionPaint();
}

class _SlowSubmissionPaint extends RenderProxyBox {
  @override
  void paint(PaintingContext context, Offset offset) {
    final watch = Stopwatch()..start();
    while (watch.elapsedMilliseconds < 130) {
      // Deliberate bounded renderer stall validates measurement of this frame.
    }
    super.paint(context, offset);
  }
}

void main() {
  for (final size in [
    const Size(1920, 1080),
    const Size(2560, 1440),
    const Size(1080, 1920),
    const Size(640, 320),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
          'fullscreen $size text$scale pins chrome and fills the canvas',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(host(fixture(status: 'playing'),
            scale: scale, fullscreen: true, onFullscreen: () async {}));
        final brand = tester
            .getRect(find.byKey(const ValueKey('karaoke-fullscreen-brand')));
        final exit = tester.getRect(find.byTooltip('Exit fullscreen'));
        final canvas = tester
            .getRect(find.byKey(const ValueKey('karaoke-fullscreen-stage')));
        final viewport = tester.getRect(
            find.byKey(const ValueKey('karaoke-fullscreen-lyrics-viewport')));
        expect(canvas, Offset.zero & size);
        expect(brand.left, 8);
        expect(brand.top, lessThan(32));
        expect(exit.top, lessThan(32));
        expect(exit.right, size.width - 8);
        expect(viewport.left, 8);
        expect(viewport.right, size.width - 8);
        expect(viewport.bottom, size.height - 8);
        expect(viewport.top, lessThan(120));
        expect(find.byKey(const ValueKey('karaoke-stage-scroll')), findsNothing,
            reason: 'Fullscreen chrome cannot scroll with the lyric block.');
        final cue =
            tester.getRect(find.byKey(const ValueKey('karaoke-current')));
        expect(viewport.inflate(.001).contains(cue.topLeft), true);
        expect(viewport.inflate(.001).contains(cue.bottomRight), true);
        if (size.height >= 1080) {
          expect(
              find.byKey(const ValueKey('karaoke-previous')), findsOneWidget);
          expect(find.byKey(const ValueKey('karaoke-next')), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final compact in [false, true]) {
    testWidgets(
        'audience stage hides diagnostics with missing lyrics compact=$compact',
        (tester) async {
      final snapshot = fixture(active: false)
        ..['song'] = null
        ..['error'] = 'Exception: private provider timing and file details';
      (snapshot['timeline'] as Map)['uncertaintyMs'] = 900;
      await tester.pumpWidget(host(snapshot, compactStage: compact));
      expect(find.text('Enjoy the music'), findsOneWidget);
      expect(find.textContaining('Exception:'), findsNothing);
      expect(find.textContaining('timing'), findsNothing);
      expect(find.text('Import lyrics…'), findsNothing);
      expect(find.text('Ready'), findsNothing,
          reason: 'Missing lyrics does not mean the main player is stopped.');
      (snapshot['timeline'] as Map)['status'] = 'paused';
      (snapshot['timeline'] as Map)['sequence'] = 2;
      await tester.pumpWidget(host(snapshot, compactStage: compact));
      expect(find.text('Paused'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'settings retain diagnostics and play selected without saved lyrics',
      (tester) async {
    final commands = <String>[];
    final snapshot = fixture(active: false)
      ..['song'] = null
      ..['error'] = 'Lyrics provider unavailable';
    await tester.pumpWidget(host(snapshot,
        stageOnly: false, onCommand: (op, args) async => commands.add(op)));
    await tester.tap(find.text('Play selected'));
    await tester.pumpAndSettle();
    expect(commands, ['start']);
    await tester.ensureVisible(find.text('Lyrics provider unavailable'));
    expect(find.text('Lyrics provider unavailable'), findsOneWidget);
    expect(find.text('Exit karaoke'), findsNothing);
  });

  testWidgets(
      'finite stage fits an oversized cue and restores its font preference',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final snapshot = fixture();
    final cues = ((snapshot['song'] as Map)['sheet'] as Map)['cues'] as List;
    (cues[1] as Map)['text'] = 'A longer lead section with multiple words';
    (cues[2] as Map)['text'] = 'A simultaneous harmony that must stay visible';
    await tester.pumpWidget(
        host(snapshot, scale: 2, fullscreen: true, onFullscreen: () async {}));
    for (var i = 0; i < 13; i++) {
      await tester.tap(find.byTooltip('Larger lyrics'));
      await tester.pump();
    }
    expect(
        tester
            .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.text_increase))
            .onPressed,
        isNull);
    final viewport = tester
        .getRect(
            find.byKey(const ValueKey('karaoke-fullscreen-lyrics-viewport')))
        .inflate(.001);
    final cue = tester.getRect(find.byKey(const ValueKey('karaoke-current')));
    expect(viewport.contains(cue.topLeft) && viewport.contains(cue.bottomRight),
        isTrue);
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
            .style!
            .fontSize,
        lessThan(96));
    // At 2x text the deliberately huge simultaneous group still needs fitting
    // at 1200px. A genuinely roomy viewport restores the unmodified preference.
    tester.view.physicalSize = const Size(3200, 3200);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
            .style!
            .fontSize,
        96,
        reason: 'The stored user choice was never lowered.');
    expect(tester.takeException(), isNull);
  });
  for (final size in [const Size(640, 320), const Size(801, 360)]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
          'actual landscape $size text$scale keeps fullscreen cue visible',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        var toggles = 0;
        await tester.pumpWidget(host(fixture(status: 'playing'),
            scale: scale,
            fullscreen: true,
            onFullscreen: () async => toggles++));
        await tester.pumpAndSettle();
        final cue =
            tester.getRect(find.byKey(const ValueKey('karaoke-current')));
        final viewport = tester.getRect(
            find.byKey(const ValueKey('karaoke-fullscreen-lyrics-viewport')));
        expect(viewport.inflate(.001).contains(cue.topLeft), isTrue,
            reason: 'viewport=$viewport current=$cue');
        expect(viewport.inflate(.001).contains(cue.bottomRight), isTrue,
            reason: 'viewport=$viewport current=$cue');
        expect(current(tester), 'Lead\nHarmony');
        final scroll = tester.state<ScrollableState>(find.descendant(
            of: find
                .byKey(const ValueKey('karaoke-fullscreen-lyrics-viewport')),
            matching: find.byType(Scrollable)));
        expect(scroll.position.pixels, 0,
            reason:
                'The current cue fits without first scrolling past chrome.');
        for (final label in [
          'Smaller lyrics',
          'Larger lyrics',
          'Exit fullscreen'
        ]) {
          final control = find.byTooltip(label);
          expect(control.hitTestable(), findsOneWidget);
          expect(
              tester.getSize(control).shortestSide, greaterThanOrEqualTo(48));
        }
        final original = tester
            .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
            .style!
            .fontSize!;
        await tester.tap(find.byTooltip('Larger lyrics'));
        await tester.pump();
        await tester.pumpWidget(host(fixture(), scale: scale));
        expect(
            tester
                .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
                .style!
                .fontSize,
            original + 4,
            reason:
                'Changing fullscreen arrangement preserves the chosen font.');
        await tester.pumpWidget(host(fixture(),
            scale: scale,
            fullscreen: true,
            onFullscreen: () async => toggles++));
        expect(find.text('Paused'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(toggles, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('detaching hides the inline stage and retains operator actions',
      (tester) async {
    final snapshot = fixture();
    final commands = <String>[];
    Future<void> command(String op, Map<String, dynamic> _) async {
      commands.add(op);
    }

    await tester.pumpWidget(host(snapshot,
        stageOnly: false, stageDetachable: true, onCommand: command));
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('karaoke-stage-preview')), 300);
    expect(find.byKey(const ValueKey('karaoke-stage-preview')), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Larger lyrics'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Larger lyrics'));
    await tester.pump();
    final lyricSize = tester
        .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
        .style!
        .fontSize;
    await tester.scrollUntilVisible(find.text('Detach stage'), -300);
    await tester.ensureVisible(find.text('Detach stage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Detach stage'));
    await tester.pumpAndSettle();
    expect(commands, ['stage']);
    snapshot['stageDetached'] = true;
    await tester.pumpWidget(host(snapshot,
        stageOnly: false, stageDetachable: true, onCommand: command));
    expect(find.byKey(const ValueKey('karaoke-stage-preview')), findsNothing);
    expect(find.byKey(const ValueKey('karaoke-current')), findsNothing);
    expect(find.text('Import lyrics…'), findsOneWidget);
    await tester.tap(find.text('Show stage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reattach stage'));
    await tester.pumpAndSettle();
    expect(commands, ['stage', 'stage', 'attachStage']);
    snapshot['stageDetached'] = false;
    await tester.pumpWidget(host(snapshot,
        stageOnly: false, stageDetachable: true, onCommand: command));
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('karaoke-stage-preview')), 300);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('karaoke-stage-preview')), findsOneWidget);
    expect(current(tester), 'Lead\nHarmony');
    expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('karaoke-current')))
            .style!
            .fontSize,
        lyricSize);
    // A Windows snapshot flag never detaches the Android presentation.
    snapshot['stageDetached'] = true;
    await tester.pumpWidget(host(snapshot, stageOnly: false));
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('karaoke-stage-preview')), 300);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('karaoke-stage-preview')), findsOneWidget);
  });
  testWidgets('post-frame probe includes slow current build/paint submission',
      (tester) async {
    final events = <Map<String, dynamic>>[];
    await tester.pumpWidget(SlowSubmissionPaint(
        child: host(fixture(advancing: true, status: 'playing'),
            onPresentation: events.add)));
    expect(events, hasLength(1));
    expect(
        events.single['frameSubmissionElapsedMs'], greaterThanOrEqualTo(120));
    expect(
        (events.single['submissionSourcePositionMs'] as num) -
            (events.single['sourcePositionMs'] as num),
        greaterThanOrEqualTo(120));
  });
  testWidgets(
      'block clock jitter cannot flash a previous cue or accumulate drift',
      (tester) async {
    await tester.pumpWidget(
        host(fixture(position: 1950, advancing: true, status: 'playing')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(current(tester), 'Lead\nHarmony');
    await tester.pumpWidget(host(fixture(
        sequence: 2, position: 1995, advancing: true, status: 'playing')));
    expect(current(tester), 'Lead\nHarmony');
    await tester.pumpWidget(host(fixture(
        sequence: 3, position: 3050, advancing: true, status: 'playing')));
    expect(current(tester), 'Following line');
    await tester.pumpWidget(host(fixture(
        sequence: 4, position: 1500, advancing: true, status: 'playing')));
    expect(find.byKey(const ValueKey('karaoke-current')), findsNothing);
    expect(find.text('Lyrics will appear with the music'), findsWidgets);
    // A real source discontinuity always resets the forward-only line gate.
    await tester.pumpWidget(host(fixture(
        sequence: 4,
        generation: 2,
        position: 1500,
        advancing: true,
        status: 'playing')));
    expect(current(tester), 'Opening');
    final corrected = fixture(
        sequence: 5,
        generation: 2,
        position: 2100,
        advancing: true,
        status: 'playing');
    (corrected['song'] as Map)['delayMs'] = 500;
    await tester.pumpWidget(host(corrected));
    expect(current(tester), 'Opening');
  });
  testWidgets('stage groups simultaneous lines and shows adjacent lyrics',
      (tester) async {
    await tester.pumpWidget(host(fixture()));
    expect(current(tester), 'Lead\nHarmony');
    expect(find.text('Opening'), findsOneWidget);
    expect(find.text('Following line'), findsOneWidget);
    expect(find.text('Next song: The next recording'), findsOneWidget);
    expect(find.text('Import lyrics…'), findsNothing);
    expect(find.text('Paused'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(current(tester), 'Lead\nHarmony');
  });

  testWidgets(
      'fresh anchors interpolate locally then stale timing shows a calm status',
      (tester) async {
    await tester.pumpWidget(
        host(fixture(position: 1950, advancing: true, status: 'playing')));
    expect(current(tester), 'Opening');
    await tester.pump(const Duration(milliseconds: 100));
    expect(current(tester), 'Lead\nHarmony');
    await tester.pump(const Duration(milliseconds: 151));
    expect(find.byKey(const ValueKey('karaoke-current')), findsNothing);
    expect(find.text('Lyrics will appear with the music'), findsWidgets);

    // Sequence receipt, rather than a timestamp from another process, restores
    // a trustworthy source position and an independent local interpolation.
    await tester.pumpWidget(host(fixture(
        sequence: 2, position: 2100, advancing: true, status: 'playing')));
    expect(current(tester), 'Lead\nHarmony');
    await tester.pump(const Duration(milliseconds: 100));
    expect(current(tester), 'Lead\nHarmony');
  });

  testWidgets('seek and pause reanchor; invalid generations clear stale text',
      (tester) async {
    await tester.pumpWidget(host(fixture()));
    await tester
        .pumpWidget(host(fixture(sequence: 2, generation: 2, position: 5000)));
    expect(current(tester), 'Final line');
    await tester.pump(const Duration(seconds: 3));
    expect(current(tester), 'Final line');

    await tester.pumpWidget(
        host(fixture(sequence: 3, generation: 3, position: 0, valid: false)));
    expect(find.text('Final line'), findsNothing);
    expect(find.byKey(const ValueKey('karaoke-current')), findsNothing);
    await tester
        .pumpWidget(host(fixture(sequence: 4, generation: 3, position: 0)));
    expect(current(tester), 'Instrumental break');
    expect(find.text('Opening'), findsOneWidget);
    await tester.pumpWidget(host(fixture(sequence: 5, position: 4000)));
    expect(current(tester), 'Instrumental break');
    expect(find.text('Final line'), findsOneWidget);
  });

  testWidgets('lyric assets from a different selection never reach the stage',
      (tester) async {
    final snapshot = fixture();
    snapshot['selectedId'] = 'another-track';
    await tester.pumpWidget(host(snapshot));
    expect(find.text('Lead\nHarmony'), findsNothing);
    expect(find.text('Enjoy the music'), findsOneWidget);

    snapshot['selectedId'] = 'local-1';
    (snapshot['song'] as Map)['trackId'] = 'another-track';
    await tester.pumpWidget(host(snapshot));
    expect(find.text('Lead\nHarmony'), findsNothing);
  });

  testWidgets('untimed and empty sheets remain readable without fake timing',
      (tester) async {
    final snapshot = fixture();
    final sheet = (snapshot['song'] as Map)['sheet'] as Map;
    sheet['cues'] = [];
    sheet['originalText'] = 'A plain lyric line\nAnother plain line';
    await tester.pumpWidget(host(snapshot));
    expect(find.text('Lyrics'), findsOneWidget);
    expect(find.text('A plain lyric line\nAnother plain line'), findsOneWidget);
    expect(find.byKey(const ValueKey('karaoke-current')), findsNothing);

    sheet['originalText'] = '  ';
    await tester.pumpWidget(host(snapshot));
    expect(find.text('Enjoy the music'), findsOneWidget);
    expect(find.byKey(const ValueKey('karaoke-current')), findsNothing);
  });

  testWidgets('import is separate from explicit start and warnings are visible',
      (tester) async {
    final commands = <(String, Map<String, dynamic>)>[];
    final snapshot = fixture(active: false);
    ((snapshot['song'] as Map)['sheet'] as Map)['warnings'] = [
      'Line 7 has a malformed timestamp.'
    ];
    await tester.pumpWidget(host(snapshot,
        stageOnly: false,
        onCommand: (name, payload) async => commands.add((name, payload))));
    await tester.tap(find.text('Import lyrics…'));
    await tester.pumpAndSettle();
    expect(commands.map((command) => command.$1), ['import']);
    expect(find.text('Lyrics warning: Line 7 has a malformed timestamp.'),
        findsOneWidget);
    await tester.tap(find.text('Play selected'));
    await tester.pumpAndSettle();
    expect(commands.map((command) => command.$1), ['import', 'start']);
  });

  testWidgets('song delay and display calibration send distinct 50 ms commands',
      (tester) async {
    final commands = <(String, Map<String, dynamic>)>[];
    final snapshot = fixture(active: false);
    (snapshot['song'] as Map)['delayMs'] = 150;
    snapshot['displayDelayMs'] = -100;
    await tester.pumpWidget(host(snapshot,
        stageOnly: false,
        onCommand: (name, payload) async => commands.add((name, payload))));
    expect(find.text('Lyrics delay: +150 ms'), findsOneWidget);
    await tester.ensureVisible(find.text('Lyrics later · 50 ms'));
    await tester.tap(find.text('Lyrics later · 50 ms'));
    await tester.pumpAndSettle();
    expect(commands.last.$1, 'delay');
    expect(commands.last.$2, {'value': 200});
    await tester.scrollUntilVisible(find.text('Display earlier · 50 ms'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Display earlier · 50 ms'));
    await tester.pumpAndSettle();
    expect(commands.last.$1, 'displayDelay');
    expect(commands.last.$2, {'value': -150});
    await tester.scrollUntilVisible(find.text('Reset lyrics delay'), -200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset lyrics delay'));
    await tester.pumpAndSettle();
    expect(commands.last.$1, 'delay');
    expect(commands.last.$2, {'value': 0});
  });

  testWidgets('positive song and display delays show text later',
      (tester) async {
    final snapshot = fixture(position: 2300);
    (snapshot['song'] as Map)['delayMs'] = 500;
    snapshot['displayDelayMs'] = 200;
    await tester.pumpWidget(host(snapshot));
    expect(current(tester), 'Opening');
    final next = fixture(sequence: 2, position: 2800);
    (next['song'] as Map)['delayMs'] = 500;
    next['displayDelayMs'] = 200;
    await tester.pumpWidget(host(next));
    expect(current(tester), 'Lead\nHarmony');
  });

  testWidgets('seeking uses the shared command and displays the new source cue',
      (tester) async {
    final commands = <(String, Map<String, dynamic>)>[];
    await tester.pumpWidget(host(fixture(),
        stageOnly: false,
        onCommand: (name, payload) async => commands.add((name, payload))));
    final seek = find.byKey(const ValueKey('karaoke-seek'));
    await tester.ensureVisible(seek);
    await tester.drag(seek, const Offset(240, 0));
    await tester.pumpAndSettle();
    expect(commands.last.$1, 'seek');
    expect(commands.last.$2['positionMs'], greaterThan(4000));
    await tester.pumpWidget(host(
        fixture(sequence: 2, generation: 2, position: 5000),
        stageOnly: false));
    await tester.ensureVisible(find.byKey(const ValueKey('karaoke-current')));
    expect(current(tester), 'Final line');
  });

  testWidgets('fullscreen button and Escape return through the host callback',
      (tester) async {
    var toggles = 0;
    await tester.pumpWidget(
        host(fixture(), fullscreen: true, onFullscreen: () async => toggles++));
    await tester.tap(find.byTooltip('Exit fullscreen'));
    await tester.pump();
    expect(toggles, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(toggles, 2);
  });

  testWidgets('presentation probe follows built cue groups and generations',
      (tester) async {
    final presented = <Map<String, dynamic>>[];
    await tester.pumpWidget(host(fixture(), onPresentation: presented.add));
    expect(current(tester), 'Lead\nHarmony');
    final expected = {
      'cueTimeMs': 2000,
      'sourcePositionMs': 2000.0,
      'generation': 1,
      'sequence': 1,
      'waiting': false,
      'trackId': 'local-1',
      'assetId': 'lyrics-1',
    };
    for (final entry in expected.entries) {
      expect(presented.single[entry.key], entry.value);
    }
    expect(presented.single['anchorUncertaintyMs'], 10);
    expect(
        presented.single['frameSubmissionElapsedMs'], greaterThanOrEqualTo(0));
    await tester.pumpWidget(host(fixture(sequence: 2, position: 2100),
        onPresentation: presented.add));
    expect(presented, hasLength(1));
    await tester.pumpWidget(host(fixture(sequence: 3, generation: 2),
        onPresentation: presented.add));
    expect(presented, hasLength(2));
    await tester.pumpWidget(host(
        fixture(sequence: 4, generation: 3, valid: false),
        onPresentation: presented.add));
    expect(find.byKey(const ValueKey('karaoke-current')), findsNothing);
    expect(presented, hasLength(2));
    await tester.pumpWidget(host(
        fixture(sequence: 5, generation: 3, position: 5000),
        onPresentation: presented.add));
    expect(current(tester), 'Final line');
    expect(presented.last['cueTimeMs'], 5000);
    expect(presented.last['generation'], 3);
    expect(presented, hasLength(3));
  });

  for (final stage in [true, false]) {
    testWidgets(
        'large accessible text stays scrollable on narrow ${stage ? 'stage' : 'operator'}',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(280, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final snapshot = fixture();
      final song = snapshot['song'] as Map;
      ((song['sheet'] as Map)['cues'] as List).add({
        'timeMs': 2000,
        'text':
            'An intentionally long simultaneous lyric that must wrap safely',
      });
      await tester.pumpWidget(host(snapshot,
          stageOnly: stage, scale: 2.5, onFullscreen: () async {}));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.byTooltip('Larger lyrics'), 400,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Larger lyrics'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Larger lyrics'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Next song: The next recording'));
      expect(tester.takeException(), isNull);
    });
  }
}
