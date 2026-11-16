import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/karaoke/karaoke_repository.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:cross_amp/ui/karaoke/karaoke_content.dart';
import 'package:cross_amp/ui/karaoke/karaoke_page.dart';
import 'package:cross_amp/ui/main_window.dart';
import 'package:cross_amp/ui/mobile/mobile_skin_focus.dart';
import 'package:cross_amp/ui/skin/skin_panels.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'media_library_smoke.dart' show requireLibrarySmokeProfile;

/// Real Android runtime probe, compiled into a separate task-owned test APK.
/// The host sends Android Back only at the two explicitly reported checkpoints.
/// A fresh run ID and the entire exact private directory contract are mandatory.
Future<void> main(List<String> arguments) async {
  const runId = String.fromEnvironment('CROSSAMP_KARAOKE_ROLES_RUN_ID');
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  const fixtures = String.fromEnvironment('CROSSAMP_LIBRARY_FIXTURE');
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  final root =
      '/data/user/0/app.crossamp.player/files/karaoke-roles-v11-$runId';
  if (!Platform.isAndroid ||
      !const bool.fromEnvironment('CROSSAMP_TEST') ||
      !RegExp(r'^[0-9a-f]{12,48}$').hasMatch(runId) ||
      support != '$root/profile' ||
      fixtures != '$root/fixtures' ||
      output != '$root/report.json' ||
      arguments.contains('multi_window')) {
    throw StateError('Android roles probe requires its exact fresh private '
        'paths, hexadecimal run ID and CROSSAMP_TEST.');
  }
  await requireLibrarySmokeProfile(support, fixtures,
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'), child: false);
  if (await FileSystemEntity.type(root, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw StateError('Android roles probe refuses an existing run directory.');
  }
  await Directory(fixtures).create(recursive: true);
  await Directory(support).create();
  // All media is generated here, before app.main can load any player profile.
  final recording = '$fixtures/roles-reference.wav';
  final otherRecording = '$fixtures/operator-selection.wav';
  await File(recording).writeAsBytes(_tone(440), flush: true);
  await File(otherRecording).writeAsBytes(_tone(660), flush: true);
  final lyrics = _lyrics('Roles reference cue');
  final otherLyrics = _lyrics('Operator selection cue');
  await File('$fixtures/roles-reference.lrc')
      .writeAsString(lyrics, flush: true);
  await File('$fixtures/operator-selection.lrc')
      .writeAsString(otherLyrics, flush: true);
  await File('$root/owned-fixtures.json').writeAsString(
      jsonEncode({
        'runId': runId,
        'createdUtc': DateTime.now().toUtc().toIso8601String(),
        'sampleRate': 16000,
        'channels': 1,
        'durationMs': 240000,
        'files': [recording, otherRecording],
      }),
      flush: true);

  await app.main(arguments);
  final session = app.activeSession!, player = session.owner!;
  final externalBase = await getExternalStorageDirectory();
  if (externalBase == null ||
      !externalBase.path.endsWith('/Android/data/app.crossamp.player/files') ||
      externalBase.path.contains('..')) {
    throw StateError(
        'Android app-specific external report directory unavailable.');
  }
  final externalRoot =
      Directory('${externalBase.path}/karaoke-roles-v11-$runId');
  if (await externalRoot.exists()) {
    throw StateError(
        'Android roles probe refuses an existing report directory.');
  }
  await externalRoot.create();
  final hostOutput = '${externalRoot.path}/report.json';
  final checkpoints = <Map<String, dynamic>>[];
  final report = <String, dynamic>{
    'runId': runId,
    'support': support,
    'fixtures': fixtures,
    'hostReportPath': hostOutput,
    'platform': Platform.operatingSystemVersion,
    'muted': true,
    'freshProfile': true,
    'generatedFixturesOnly': true,
    'physicalDeviceQualified': false,
    'physicalListeningQualified': false,
    'speakerLatencyQualified': false,
    'displayLatencyQualified': false,
    'measurement': 'Real Android native consumed-source timeline and PCM '
        'spectrum, with Flutter rendered widget/cue submission. This does not '
        'qualify physical listening, raster/display latency or speaker sync.',
    'checkpoints': checkpoints,
  };
  void require(bool value, String message) {
    if (!value) throw StateError(message);
  }

  Future<void>? navigationActionLifetime;
  String? navigationActionName;
  Object? navigationActionError;
  StackTrace? navigationActionStack;
  void requireMoreActionHealthy() {
    final error = navigationActionError;
    if (error != null) {
      Error.throwWithStackTrace(error, navigationActionStack!);
    }
  }

  Future<void> completeNavigationAction() async {
    final lifetime = navigationActionLifetime;
    if (lifetime == null) return;
    await lifetime.timeout(const Duration(seconds: 20), onTimeout: () {
      throw StateError(
          'More $navigationActionName lifecycle completion timed out');
    });
    requireMoreActionHealthy();
    navigationActionLifetime = null;
    navigationActionName = null;
  }

  Future<void> until(bool Function() done,
      {required String label, int seconds = 20}) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed.inSeconds < seconds) {
      requireMoreActionHealthy();
      await player.pollNow();
      await WidgetsBinding.instance.endOfFrame;
      requireMoreActionHealthy();
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('$label timed out: ${player.playback.toJson()}');
  }

  List<Element> descendants(Element root) {
    final result = <Element>[];
    void visit(Element element) {
      result.add(element);
      element.visitChildren(visit);
    }

    visit(root);
    return result;
  }

  List<Element> elements() {
    final root = WidgetsBinding.instance.rootElement;
    return root == null ? [] : descendants(root);
  }

  bool current(Element element) => ModalRoute.of(element)?.isCurrent ?? true;
  Element? keyed(String key) => elements()
      .where((e) => e.widget.key == ValueKey(key) && current(e))
      .firstOrNull;
  Element? rootPage() =>
      elements().where((e) => e.widget is MainWindowPage).firstOrNull;
  bool atRoot() {
    final root = rootPage();
    return root != null && current(root) && !Navigator.of(root).canPop();
  }

  List<Element> stages() => elements()
      .where((e) =>
          e.widget is KaraokeContent &&
          (e.widget as KaraokeContent).stageOnly &&
          current(e))
      .toList();
  Element? karaokePage() => elements()
      .where((e) => e.widget is KaraokePage && current(e))
      .firstOrNull;
  String? currentLyric() => elements()
      .where((e) =>
          current(e) &&
          e.widget is Text &&
          e.widget.key == const ValueKey('karaoke-current'))
      .map((e) => (e.widget as Text).data)
      .firstOrNull;
  Map<String, dynamic> map(dynamic value) =>
      Map<String, dynamic>.from(value as Map? ?? {});
  Map<String, dynamic> stageProof() {
    final state = session.karaokeStageSnapshot;
    final track = map(state['track']), song = map(state['song']);
    return {
      for (final name in ['active', 'busy', 'error', 'fallback', 'selectedId'])
        name: state[name],
      'track': {
        for (final name in ['id', 'locator', 'title']) name: track[name]
      },
      'song': {
        for (final name in ['recordingId', 'assetId', 'trackId', 'lyricName'])
          name: song[name]
      },
      'timeline': state['timeline'],
      'renderedStageCount': stages().length,
      'renderedLyric': currentLyric(),
    };
  }

  Future<void> checkpoint(String phase,
      [Map<String, dynamic> proof = const {}]) async {
    Map<String, dynamic> nativeSnapshot;
    try {
      await player.pollNow();
      nativeSnapshot = (await player.backend.snapshot()).toJson();
    } catch (error) {
      nativeSnapshot = {'snapshotError': '$error'};
    }
    checkpoints.add({
      'phase': phase,
      'utc': DateTime.now().toUtc().toIso8601String(),
      'root': atRoot(),
      'mobileKaraokeVisible': session.mobileKaraokeVisible,
      'normalTransitionPreference': player.transitionMode.name,
      'native': nativeSnapshot,
      'stage': stageProof(),
      ...proof,
    });
    report['phase'] = phase;
    await File('$output.tmp').writeAsString(jsonEncode(report), flush: true);
    await File('$output.tmp').rename(output);
    await File('$hostOutput.tmp')
        .writeAsString(jsonEncode(report), flush: true);
    await File('$hostOutput.tmp').rename(hostOutput);
    debugPrint('CROSSAMP_ROLES $runId $phase $hostOutput');
  }

  void press(String key) {
    final button = keyed(key)?.widget;
    require(button is IconButton && button.onPressed != null,
        'Rendered enabled IconButton unavailable: $key');
    (button as IconButton).onPressed!();
  }

  Future<void> popRoute(Element element) async {
    final route = ModalRoute.of(element);
    require(route != null && !route.isFirst, 'No actual route to pop');
    Navigator.of(element).pop();
    await route!.completed;
    await completeNavigationAction();
    await until(atRoot, label: 'root after Navigator Back');
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<List<Element>> openMore() async {
    final button = keyed('mobile-more');
    require(
        button is StatefulElement &&
            button.state is PopupMenuButtonState<String>,
        'Rendered More popup unavailable');
    // Only Flutter's public popup state is used, never app-private State.
    ((button as StatefulElement).state as PopupMenuButtonState<String>)
        .showButtonMenu();
    await until(() => keyed('mobile-visualization-settings') != null,
        label: 'rendered More menu');
    return elements()
        .where((e) => e.widget is PopupMenuItem<String> && current(e))
        .toList();
  }

  Future<void> selectNavigation(String key) async {
    await completeNavigationAction();
    dynamic result;
    if (keyed(key)?.widget is! IconButton) {
      final more = keyed('mobile-more')?.widget;
      require(more is PopupMenuButton<String> && more.onSelected != null,
          'Rendered More selection callback unavailable');
      await openMore();
      final entry = keyed(key);
      require(entry != null && (entry.widget as PopupMenuItem<String>).enabled,
          'Rendered More action unavailable: $key');
      final value = (entry!.widget as PopupMenuItem<String>).value;
      require(value != null, 'Rendered More action has no value: $key');
      // Inspect and close the real popup, then retain its async action lifetime.
      await popRoute(entry);
      final dynamic callback = (more as PopupMenuButton<String>).onSelected;
      result = callback(value);
    } else {
      final button = keyed(key)?.widget;
      require(button is IconButton && button.onPressed != null,
          'Rendered toolbar action unavailable: $key');
      final dynamic callback = (button as IconButton).onPressed;
      result = callback();
    }
    require(result is Future, '$key callback has no action lifetime');
    navigationActionName = key;
    navigationActionLifetime = (result as Future).then<void>((_) {},
        onError: (Object error, StackTrace stack) {
      navigationActionError = error;
      navigationActionStack = stack;
    });
  }

  void assertPlayingIdentity(String occurrence, int generation) {
    require(
        player.playback.status == 'playing' &&
            player.playback.path == occurrence &&
            player.playback.sourceGeneration == generation,
        'Role navigation paused, replaced or reopened the native source');
    final stage = session.karaokeStageSnapshot;
    require(
        stage['selectedId'] == occurrence &&
            map(stage['track'])['id'] == occurrence &&
            map(stage['song'])['trackId'] == occurrence,
        'Stage followed settings selection instead of actual playback');
  }

  try {
    await until(
        () =>
            session.data.isNotEmpty &&
            session.onShowMobileAuxiliary != null &&
            atRoot(),
        label: 'normal mobile root startup');
    // Fresh application defaults can show PL/EQ. Establish the probe's own
    // hidden baseline explicitly before testing each visible -> hidden toggle.
    await session.command('hide', {'panel': 'equalizer'});
    await session.command('hide', {'panel': 'playlist'});
    await until(
        () =>
            !session.flag('eqVisible') &&
            !session.flag('playlistVisible') &&
            keyed('mobile-equalizer-surface') == null &&
            keyed('mobile-playlist-surface') == null,
        label: 'isolated profile hidden EQ and Playlist baseline');
    await player.setVolume(0);
    await player.addFiles([recording, otherRecording], autoplay: false);
    require(player.tracks.length == 2, 'Generated fixture queue unavailable');
    final occurrence =
        player.tracks.singleWhere((track) => track.locator == recording).path;
    final other = player.tracks
        .singleWhere((track) => track.locator == otherRecording)
        .path;
    final repository = KaraokeRepository(Directory('$support/karaoke'));
    await repository.importLyrics(
        recording, utf8.encode(lyrics), 'roles-reference.lrc');
    await repository.importLyrics(
        otherRecording, utf8.encode(otherLyrics), 'operator-selection.lrc');
    require(player.playback.status == 'stopped', 'Fixture import autoplayed');

    final primaryKeys = [
      'mobile-player-view',
      'mobile-focus-player',
      'mobile-focus-playlist',
      'mobile-focus-equalizer',
      'mobile-visualization-view',
      'mobile-visualization-fullscreen',
      'mobile-karaoke-view',
      'mobile-karaoke-fullscreen',
      'mobile-more'
    ];
    final primaryLabels = [
      'Main player',
      'Fullscreen player',
      'Playlist',
      'Equalizer',
      'Visualization',
      'Fullscreen visualizer',
      'Karaoke',
      'Fullscreen karaoke',
      'More'
    ];
    for (var i = 0; i < primaryKeys.length; i++) {
      final widget = keyed(primaryKeys[i])?.widget;
      final tooltip = widget is IconButton
          ? widget.tooltip
          : widget is PopupMenuButton<String>
              ? widget.tooltip
              : null;
      require(tooltip == primaryLabels[i],
          'Primary role/tooltip mismatch: ${primaryKeys[i]}');
    }
    Row? toolbar;
    keyed(primaryKeys.first)!.visitAncestorElements((element) {
      if (element.widget is Row) {
        toolbar = element.widget as Row;
        return false;
      }
      return true;
    });
    require(toolbar?.children.length == 9, 'Primary toolbar is not exact nine');
    final entries = await openMore();
    final moreLabels = [
      'Visualization settings',
      'Karaoke settings',
      'System controls',
      'Device link',
      'Transition between tracks',
      'Skins',
      'System logs',
      'About CrossAmp'
    ];
    final actualLabels = entries
        .map((e) => descendants(e)
            .map((element) => element.widget)
            .whereType<Text>()
            .single
            .data)
        .toList();
    require(jsonEncode(actualLabels) == jsonEncode(moreLabels),
        'More menu is not the eight ordered settings and utility pages: $actualLabels');
    await popRoute(entries.first);
    await checkpoint('exact-role-menus',
        {'primaryLabels': primaryLabels, 'moreLabels': actualLabels});

    press('mobile-focus-playlist');
    await until(
        () =>
            session.flag('playlistVisible') &&
            keyed('mobile-playlist-surface') != null,
        label: 'root Playlist role');
    require(atRoot(), 'Playlist pushed a route');
    press('mobile-focus-playlist');
    await until(
        () =>
            !session.flag('playlistVisible') &&
            keyed('mobile-playlist-surface') == null,
        label: 'root Playlist role hidden');
    await selectNavigation('mobile-focus-equalizer');
    await until(
        () =>
            session.flag('eqVisible') &&
            keyed('mobile-equalizer-surface') != null,
        label: 'Toolbar Equalizer role');
    require(atRoot(), 'Equalizer pushed a route');
    await selectNavigation('mobile-focus-equalizer');
    await until(
        () =>
            !session.flag('eqVisible') &&
            keyed('mobile-equalizer-surface') == null,
        label: 'Toolbar Equalizer role hidden');
    await selectNavigation('mobile-focus-player');
    await until(
        () => elements()
            .any((e) => e.widget is MobileFullscreenPlayerPage && current(e)),
        label: 'Toolbar Fullscreen player');
    await popRoute(elements().firstWhere(
        (e) => e.widget is MobileFullscreenPlayerPage && current(e)));
    await selectNavigation('mobile-visualization-settings');
    await until(
        () => elements().any((e) =>
            current(e) &&
            e.widget is Text &&
            (e.widget as Text).data == 'Visualization settings'),
        label: 'More Visualization settings');
    await popRoute(elements().firstWhere((e) =>
        current(e) &&
        e.widget is Text &&
        (e.widget as Text).data == 'Visualization settings'));
    press('mobile-visualization-view');
    await until(() {
      final viz = session.visualizationSnapshot;
      final state = map(viz['state']);
      return viz['opened'] == true &&
          state['ready'] == true &&
          state['running'] == true &&
          (state['textureId'] as int? ?? -1) >= 0;
    }, label: 'real native Visualization role', seconds: 40);
    require(atRoot() && !session.mobileKaraokeVisible,
        'Visualization did not remain a root role');
    await selectNavigation('mobile-visualization-fullscreen');
    await until(() => keyed('mobile-fullscreen-visualization-surface') != null,
        label: 'Toolbar Fullscreen visualizer');
    await popRoute(keyed('mobile-fullscreen-visualization-surface')!);
    press('mobile-player-view');
    await until(
        () =>
            (keyed('mobile-player-view')!.widget as IconButton).isSelected ==
            true,
        label: 'Main player selected after fullscreen visualizer lifecycle');
    require(player.playback.status == 'stopped',
        'Nontransport roles unexpectedly started playback');
    await checkpoint('non-karaoke-roles', {
      'playlistRoot': true,
      'equalizerRoot': true,
      'fullscreenPlayerReturnedRoot': true,
      'fullscreenVisualizerReturnedRoot': true,
      'visualizationSettingsReturnedRoot': true,
      'visualization': session.visualizationSnapshot,
      'noRoleAutoplay': true
    });

    press('mobile-karaoke-view');
    await until(() => session.mobileKaraokeVisible && stages().length == 1,
        label: 'embedded stopped stage');
    require(
        atRoot() &&
            karaokePage() == null &&
            elements().any((e) => e.widget is ClassicMainPanel && current(e)) &&
            player.playback.status == 'stopped' &&
            !player.karaokeActive,
        'Karaoke primary role is not an inert embedded stage with main player');
    await checkpoint(
        'embedded-stage-stopped', {'openingStageNoAutoplay': true});
    await player.setTransition(mode: TransitionMode.beatSync);
    // Invoke the rendered original main player's normal Play control.
    final mainPanel =
        elements().map((e) => e.widget).whereType<ClassicMainPanel>().single;
    mainPanel.onPlay();
    await until(
        () =>
            player.playback.status == 'playing' &&
            player.playback.positionMs > 300 &&
            player.karaokeActive &&
            map(session.karaokeStageSnapshot['timeline'])['valid'] == true &&
            currentLyric()?.startsWith('Roles reference cue ') == true,
        label: 'main-player Play automatically drives embedded stage');
    final generation = player.playback.sourceGeneration;
    assertPlayingIdentity(occurrence, generation);
    require(
        player.playback.transitionMode == 'original' &&
            player.transitionMode == TransitionMode.beatSync,
        'Stage failed transition override or erased normal preference');
    var peak = 0.0;
    for (var i = 0; i < 30 && peak <= .0001; i++) {
      for (final band in await native.visualizerGetBands()) {
        peak = math.max(peak, band);
      }
      if (peak <= .0001) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    require(peak > .0001, 'No real consumed native PCM spectrum');
    final firstNative = await player.backend.snapshot();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await player.pollNow();
    final advancingNative = await player.backend.snapshot();
    require(
        firstNative.volume == 0 &&
            advancingNative.volume == 0 &&
            advancingNative.sourceAdvancing &&
            advancingNative.positionMs > firstNative.positionMs &&
            advancingNative.sourceGeneration == generation,
        'Muted native consumed-source clock did not advance');
    await until(
        () =>
            session.karaokePresentations
                .where((presentation) =>
                    presentation['trackId'] == occurrence &&
                    presentation['nativeGeneration'] == generation &&
                    presentation['nativeStatus'] == 'playing')
                .length >=
            2,
        label: 'root stage post-frame cues correlated with native owner');
    await checkpoint('main-play-native-pcm', {
      'pcmPeak': peak,
      'nativeBefore': firstNative.toJson(),
      'nativeAfter': advancingNative.toJson(),
      'mainPlayerPlay': true,
      'rootPresentations':
          List<Map<String, dynamic>>.from(session.karaokePresentations)
    });

    final beforeToggle = await player.backend.snapshot();
    press('mobile-karaoke-view');
    await until(
        () =>
            !session.mobileKaraokeVisible &&
            !player.karaokeActive &&
            player.playback.transitionMode == 'beatSync',
        label: 'hide stage restores preference without pause');
    require(
        atRoot() &&
            player.playback.status == 'playing' &&
            player.playback.sourceGeneration == generation &&
            player.playback.positionMs >= beforeToggle.positionMs,
        'Hiding stage paused, reset or reopened source');
    await checkpoint(
        'stage-hidden-playing', {'nativeBefore': beforeToggle.toJson()});
    press('mobile-karaoke-view');
    await until(
        () =>
            session.mobileKaraokeVisible &&
            player.karaokeActive &&
            player.playback.transitionMode == 'original' &&
            stages().length == 1,
        label: 'show stage in place');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await player.pollNow();
    assertPlayingIdentity(occurrence, generation);
    require(player.playback.positionMs > beforeToggle.positionMs,
        'Stage toggle froze the consumed-source clock');
    await checkpoint('stage-toggle-preserves-source', {
      'nativeBefore': beforeToggle.toJson(),
      'sameSourceGeneration': true,
      'sourceClockAdvances': true,
      'normalTransitionRestoredOnHide': true
    });

    await selectNavigation('mobile-karaoke-fullscreen');
    await until(
        () =>
            karaokePage() != null &&
            (karaokePage()!.widget as KaraokePage).initialFullscreen &&
            stages().length == 1 &&
            (stages().single.widget as KaraokeContent).fullscreen,
        label: 'Toolbar Fullscreen karaoke');
    assertPlayingIdentity(occurrence, generation);
    final beforeFullscreenBack = player.playback.positionMs;
    await checkpoint(
        'await-fullscreen-back', {'hostAction': 'Android KEYCODE_BACK'});
    await until(() => atRoot() && karaokePage() == null && stages().length == 1,
        label: 'host Android fullscreen Back to root', seconds: 90);
    await completeNavigationAction();
    assertPlayingIdentity(occurrence, generation);
    require(
        session.mobileKaraokeVisible &&
            player.playback.positionMs > beforeFullscreenBack,
        'Fullscreen Back hid stage or stopped source clock');
    await checkpoint(
        'fullscreen-system-back-root', {'systemBackReturnedRoot': true});

    await selectNavigation('mobile-karaoke-settings');
    await until(
        () =>
            karaokePage() != null &&
            !(karaokePage()!.widget as KaraokePage).initialFullscreen &&
            stages().length == 1,
        label: 'More Karaoke settings');
    await until(
        () =>
            session.karaokeSnapshot['song'] != null &&
            session.karaokeSnapshot['busy'] != true,
        label: 'settings automatically refreshes saved lyric association');
    final selector = elements()
        .where(current)
        .map((e) => e.widget)
        .whereType<DropdownButton<String>>()
        .firstOrNull;
    require(selector?.onChanged != null,
        'Rendered settings local-track selector unavailable');
    selector!.onChanged!(other);
    await until(
        () =>
            session.karaokeSnapshot['selectedId'] == other &&
            session.karaokeSnapshot['song'] != null,
        label: 'independent operator selection');
    assertPlayingIdentity(occurrence, generation);
    require(
        currentLyric()?.startsWith('Roles reference cue ') == true &&
            !stages().any((e) => (e.widget as KaraokeContent).settingsOnly),
        'Settings stage rendered operator lyrics or duplicate settings content');
    await checkpoint('settings-selection-is-independent', {
      'operatorSelectedId': session.karaokeSnapshot['selectedId'],
      'actualPlayingId': occurrence,
      'singleActualPlaybackStage': true
    });
    final enter = elements()
        .where(current)
        .map((e) => e.widget)
        .whereType<IconButton>()
        .where((w) => w.tooltip == 'Enter fullscreen')
        .firstOrNull;
    require(enter?.onPressed != null,
        'Rendered settings stage fullscreen callback unavailable');
    enter!.onPressed!();
    await until(
        () =>
            karaokePage() != null &&
            (karaokePage()!.widget as KaraokePage).initialFullscreen &&
            stages().length == 1,
        label: 'settings fullscreen replaces settings route');
    assertPlayingIdentity(occurrence, generation);
    await popRoute(karaokePage()!);
    await until(() => stages().length == 1,
        label: 'settings fullscreen Navigator Back returns embedded stage');
    assertPlayingIdentity(occurrence, generation);
    await checkpoint('settings-fullscreen-back-root',
        {'navigatorBackReturnedRoot': true, 'noHiddenSettingsRoute': true});

    await selectNavigation('mobile-karaoke-settings');
    await until(() => karaokePage() != null && stages().length == 1,
        label: 'reopen Karaoke settings for Android Back');
    final beforeSettingsBack = player.playback.positionMs;
    await checkpoint(
        'await-settings-back', {'hostAction': 'Android KEYCODE_BACK'});
    await until(() => atRoot() && karaokePage() == null && stages().length == 1,
        label: 'host Android settings Back to root', seconds: 90);
    await completeNavigationAction();
    assertPlayingIdentity(occurrence, generation);
    require(
        session.mobileKaraokeVisible &&
            player.playback.positionMs > beforeSettingsBack,
        'Settings Back hid stage or stopped source clock');
    await checkpoint(
        'settings-system-back-root', {'systemBackReturnedRoot': true});
    require(session.karaokeSnapshot['busy'] != true,
        'Closing settings retained pending operator work');

    final playingPanel = elements()
        .where(current)
        .map((e) => e.widget)
        .whereType<ClassicMainPanel>()
        .single;
    playingPanel.onPause();
    await until(() => player.playback.status == 'paused',
        label: 'normal main-player Pause');
    final paused = player.playback.positionMs, pausedCue = currentLyric();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await player.pollNow();
    require(player.playback.positionMs == paused && currentLyric() == pausedCue,
        'Main-player Pause failed to freeze source and stage');
    playingPanel.onStop();
    await until(
        () =>
            player.playback.status == 'stopped' &&
            !player.karaokeActive &&
            player.playback.transitionMode == 'beatSync',
        label: 'normal main-player Stop restores preference');
    report['passed'] = true;
    await checkpoint('complete', {
      'mainPauseFreezesStage': true,
      'mainStopRestoresTransition': true,
      'presentations': session.karaokePresentations
    });
  } catch (error, stack) {
    report.addAll({
      'passed': false,
      'error': '$error',
      'stack': '$stack',
      'systemLogs': session.systemLog.entries
    });
    try {
      await player.pause();
    } catch (_) {}
    await checkpoint('failed');
  }
}

Uint8List _tone(int frequency) {
  // Four minutes leave host-driven Back ample time; each file stays <8 MiB.
  const sampleRate = 16000,
      samples = sampleRate * 240,
      dataLength = samples * 2;
  final bytes = Uint8List(44 + dataLength);
  final view = ByteData.sublistView(bytes);
  void ascii(int offset, String value) =>
      bytes.setRange(offset, offset + value.length, asciiEncode(value));
  ascii(0, 'RIFF');
  view.setUint32(4, 36 + dataLength, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little);
  view.setUint16(22, 1, Endian.little);
  view.setUint32(24, sampleRate, Endian.little);
  view.setUint32(28, sampleRate * 2, Endian.little);
  view.setUint16(32, 2, Endian.little);
  view.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  view.setUint32(40, dataLength, Endian.little);
  for (var i = 0; i < samples; i++) {
    view.setInt16(
        44 + i * 2,
        (math.sin(2 * math.pi * frequency * i / sampleRate) * 8000).round(),
        Endian.little);
  }
  return bytes;
}

List<int> asciiEncode(String value) => ascii.encode(value);

String _lyrics(String prefix) => List.generate(480, (i) {
      final time = i * 500;
      final minutes = (time ~/ 60000).toString().padLeft(2, '0');
      final seconds = ((time ~/ 1000) % 60).toString().padLeft(2, '0');
      final fraction = ((time % 1000) ~/ 10).toString().padLeft(2, '0');
      return '[$minutes:$seconds.$fraction]$prefix $i';
    }).join('\n');
