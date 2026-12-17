import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/system_controls.dart';
import 'package:flutter/widgets.dart';

import '../karaoke_content_test.dart' show fixture;
import '../player_controller_test.dart' show FakeAudioBackend;

/// A single fake audio owner with real app-owned settings routes. Starting the
/// fixture never initializes native playback, storage, visualizers or pairing.
class MobileNavigationSession extends PlayerSession {
  MobileNavigationSession({bool panelsVisible = false})
      : super(
            kind: 'main',
            window: null,
            rootId: 'main',
            owner: PlayerController(
                backend: FakeAudioBackend(),
                storage: File('build/unused-navigation-player.json'),
                poll: false)) {
    data = {
      'transitionMode': 'original',
      'transitionDurationMs': 5000,
      'eqVisible': panelsVisible,
      'playlistVisible': panelsVisible,
      'karaoke': fixture(),
      'karaokeStage': fixture(),
      'visualizations': {
        'opened': true,
        'state': {'ready': true, 'running': true, 'textureId': 19}
      },
    };
    systemControls = SystemControls(
        storage: File('build/unused-navigation-system.json'),
        command: command,
        platform: SystemPlatform.windows);
  }

  final commands = <List<Object>>[];
  final auxiliaryPanels = <String>[];
  final visualizationCommands = <List<Object>>[];
  final visualizationVisibility = <bool>[];
  bool _karaokeVisible = false, _finished = false;

  @override
  Future<void> start() async {}

  @override
  Future<List<AudioOutput>> outputDevices() async => [];

  @override
  bool get mobileKaraokeVisible => _karaokeVisible;

  @override
  Future<void> setMobileKaraokeVisible(bool value) async {
    _karaokeVisible = value;
    notifyListeners();
  }

  @override
  Future<void> setMobileVisualizationVisible(bool visible) async {
    visualizationVisibility.add(visible);
  }

  @override
  void setMobileVisualizationViewport(Size logicalSize, double pixelRatio) {}

  @override
  Future<void> visualizationAction(String op, Map<String, dynamic> args) async {
    visualizationCommands.add([op, Map<String, dynamic>.from(args)]);
  }

  @override
  Future<void> karaokeAction(String op, Map<String, dynamic> args) async {}

  @override
  Future<void> showAuxiliary(String panel) async {
    auxiliaryPanels.add(panel);
    await onShowMobileAuxiliary?.call(panel);
  }

  @override
  Future<void> command(String op,
      [Map<String, dynamic> args = const {}]) async {
    commands.add([op, Map<String, dynamic>.from(args)]);
    switch (op) {
      case 'equalizer':
        data['eqVisible'] = !flag('eqVisible');
        notifyListeners();
      case 'playlist':
        data['playlistVisible'] = !flag('playlistVisible');
        notifyListeners();
      case 'hide':
        if (args['panel'] == 'equalizer') data['eqVisible'] = false;
        if (args['panel'] == 'playlist') data['playlistVisible'] = false;
        notifyListeners();
      case 'transition':
        if (args.containsKey('mode')) data['transitionMode'] = args['mode'];
        if (args.containsKey('durationMs')) {
          data['transitionDurationMs'] = args['durationMs'];
        }
        notifyListeners();
      case 'skin':
      case 'defaultSkin':
        break;
      default:
        await super.command(op, args);
    }
  }

  @override
  void dispose() {
    if (_finished) return;
    _finished = true;
    final player = owner!;
    super.dispose();
    player.dispose();
  }
}
