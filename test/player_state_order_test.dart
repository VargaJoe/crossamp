import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'player_controller_test.dart' show FakeAudioBackend;

class DelayedResizeSession extends PlayerSession {
  DelayedResizeSession(PlayerController owner)
      : super(kind: 'main', window: null, rootId: 'main', owner: owner);
  bool simulateDesktop = false;
  final resizeGate = Completer<void>();
  String? displayedSkin;

  @override
  bool get desktop => simulateDesktop;

  @override
  Future<void> resize() => resizeGate.future;

  @override
  Future<void> loadSkin(String? path, {bool commit = true}) async {
    displayedSkin = path;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('older state cannot restore its skin after a delayed resize', () async {
    final directory =
        await Directory.systemTemp.createTemp('crossamp-state-order-');
    final storage = File('${directory.path}/player.json');
    await storage.writeAsString(jsonEncode({
      'skinPath': 'older.wsz',
      'playlistVisible': false,
    }));
    final owner = PlayerController(
        backend: FakeAudioBackend(), storage: storage, poll: false);
    final session = DelayedResizeSession(owner);
    try {
      await session.start();
      expect(session.displayedSkin, 'older.wsz');
      session.simulateDesktop = true;
      owner.setScale(2);
      owner.setSkin('newer.wsz');
      await Future<void>.delayed(Duration.zero);
      expect(session.displayedSkin, 'newer.wsz');
      session.resizeGate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(session.data['skinPath'], 'newer.wsz');
      expect(session.displayedSkin, 'newer.wsz');
    } finally {
      if (!session.resizeGate.isCompleted) session.resizeGate.complete();
      session.dispose();
      owner.dispose();
      await directory.delete(recursive: true);
    }
  });
}
