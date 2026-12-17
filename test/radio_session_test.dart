import 'dart:async';
import 'dart:io';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/services/radio_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'player_controller_test.dart' show FakeAudioBackend;

class DelayedRadioSession extends PlayerSession {
  DelayedRadioSession(PlayerController owner, this.library)
      : super(kind: 'main', window: null, rootId: 'main', owner: owner);
  final RadioLibrary library;
  final ready = Completer<void>();
  @override
  Future<RadioLibrary> ensureRadioLibrary() async {
    await ready.future;
    return radioLibrary = library;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('background store completion records an already-playing named station',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('crossamp-radio-session-');
    final player = PlayerController(
        backend: FakeAudioBackend(),
        storage: File('${dir.path}/player.json'),
        poll: false);
    final library = RadioLibrary(File('${dir.path}/radio.json'));
    await library.initialize();
    final session = DelayedRadioSession(player, library);
    try {
      await session.start();
      final station = RadioStation(
          id: 'catalog-id',
          name: 'Saved radio',
          url: 'https://example.test/radio',
          favicon: 'https://example.test/logo.png');
      await session.command('addRadio', {
        'station': station.toJson(),
        'addMode': SourceAddMode.appendAndPlay.name
      });
      expect(library.history, isEmpty);
      session.ready.complete();
      await Future<void>.delayed(Duration.zero);
      await library.flush();
      expect(library.history.single.id, 'catalog-id');
      expect(library.history.single.favicon, station.favicon);
      expect(player.tracks.single.title, station.name);
    } finally {
      session.dispose();
      player.dispose();
      await library.flush();
      await dir.delete(recursive: true);
    }
  });
}
