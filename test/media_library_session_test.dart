import 'dart:async';
import 'dart:io';
import 'package:cross_amp/services/media_library.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'media_library_test.dart' show FixtureLibraryAccess, song;
import 'player_controller_test.dart' show FakeAudioBackend;

class DelayedLibraryAccess extends FixtureLibraryAccess {
  final copying = Completer<void>(), ready = Completer<void>();
  @override
  Future<String> resolve(LibraryTrack track) async {
    copying.complete();
    await ready.future;
    return track.locator;
  }
}

class LibrarySession extends PlayerSession {
  LibrarySession(PlayerController player, this.library)
      : super(kind: 'main', window: null, rootId: 'main', owner: player);
  final MediaLibrary library;
  @override
  Future<MediaLibrary> ensureMediaLibrary() async => library;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final action in ['Stop', 'Close']) {
    test(
        '$action invalidates pending SAF materialization before it can import or autoplay',
        () async {
      final dir =
          await Directory.systemTemp.createTemp('crossamp-library-session-');
      final access = DelayedLibraryAccess()..files = [song];
      final library = MediaLibrary(
          storage: File('${dir.path}/library.json'),
          access: access,
          watch: false);
      final player = PlayerController(
          backend: FakeAudioBackend(),
          storage: File('${dir.path}/player.json'),
          poll: false);
      final session = LibrarySession(player, library);
      session.mediaLibrary = library;
      try {
        await player.initialize();
        await library.initialize();
        await library.addSource(
            locator: 'fixture', name: 'Fixture', android: true);
        final adding =
            session.queueLibraryTracks(['a'], SourceAddMode.replaceAndPlay);
        await access.copying.future;
        if (action == 'Stop') {
          await session.command('stop');
        } else {
          await session.closeAll();
        }
        access.ready.complete();
        await adding;
        expect(player.tracks, isEmpty);
        expect(player.playback.status, 'stopped');
      } finally {
        session.dispose();
        player.dispose();
        await library.flush();
        await access.changesController.close();
        await dir.delete(recursive: true);
      }
    });
  }
}
