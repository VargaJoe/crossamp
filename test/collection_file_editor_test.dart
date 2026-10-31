import 'package:cross_amp/services/android_library.dart';
import 'package:cross_amp/services/collection_file_editor.dart';
import 'package:cross_amp/services/media_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('crossamp/collection-file-test');
  const access = AndroidLibraryAccess(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  const document = LibraryTrack(
      id: 'canonical-id',
      locator: 'content://provider/tree/root/document/opaque%3A123',
      title: 'Old');
  late CollectionFileEditor editor;
  String? editedPath;
  Object? editFailure;

  setUp(() {
    calls.clear();
    editedPath = null;
    editFailure = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'authorizeWrite') {
        expect(call.arguments, {'locator': document.locator});
        return true;
      }
      if (call.method == 'prepareWrite') {
        expect(call.arguments, {'locator': document.locator});
        return {'token': 'transaction-id', 'path': '/private/edit/edited.mp3'};
      }
      expect(call.arguments, {'token': 'transaction-id'});
      return null;
    });
    editor = CollectionFileEditor(
        androidAccess: access,
        isAndroid: true,
        isWindows: false,
        writer: (
            {required path,
            required title,
            required artist,
            required album,
            required genre,
            year,
            artworkPath,
            required removeArtwork}) async {
          editedPath = path;
          calls.add('nativeEdit');
          expect(title, 'Edited');
          expect(year, 2026);
          if (editFailure != null) throw editFailure!;
        });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  Future<void> save() => editor.writeTags(document,
      title: 'Edited',
      artist: 'Artist',
      album: 'Album',
      genre: 'Rock',
      year: 2026);

  test('authorization is separate from saving and keeps document identity',
      () async {
    await editor.authorizeWrite(document);
    expect(calls, ['authorizeWrite']);
  });
  test('Android edits staged work and commits before cleanup', () async {
    await save();
    expect(editedPath, '/private/edit/edited.mp3');
    expect(
        calls, ['prepareWrite', 'nativeEdit', 'commitWrite', 'discardWrite']);
  });
  test('failed native edit never commits the provider document', () async {
    editFailure = StateError('Unsupported tags');
    await expectLater(save(), throwsStateError);
    expect(calls, ['prepareWrite', 'nativeEdit', 'discardWrite']);
  });
  test('provider recovery error survives cleanup failure', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'prepareWrite') {
        return {'token': 'transaction-id', 'path': '/private/edit/edited.mp3'};
      }
      throw PlatformException(
          code: call.method == 'commitWrite'
              ? 'library_write_recovery'
              : 'cleanup');
    });
    await expectLater(
        save(),
        throwsA(isA<PlatformException>()
            .having((e) => e.code, 'code', 'library_write_recovery')));
  });
  test('Android refuses managed queue paths and invalid edits before staging',
      () async {
    await expectLater(
        editor.writeTags(
            const LibraryTrack(
                id: 'copy',
                locator: '/private/library-audio/copy.mp3',
                title: ''),
            title: '',
            artist: '',
            album: '',
            genre: ''),
        throwsArgumentError);
    await expectLater(
        editor.writeTags(document,
            title: '', artist: '', album: '', genre: '', year: 10000),
        throwsArgumentError);
    await expectLater(
        editor.writeTags(document,
            title: '',
            artist: '',
            album: '',
            genre: '',
            artworkPath: '/cover.png',
            removeArtwork: true),
        throwsArgumentError);
    expect(calls, isEmpty);
  });
  test('Windows writes the real source and performs no SAF operations',
      () async {
    String? actual;
    final windows = CollectionFileEditor(
        isAndroid: false,
        isWindows: true,
        writer: (
            {required path,
            required title,
            required artist,
            required album,
            required genre,
            year,
            artworkPath,
            required removeArtwork}) async {
          actual = path;
        });
    const track = LibraryTrack(
        id: 'file-id', locator: r'C:\music\song.flac', title: 'Old');
    await windows.authorizeWrite(track);
    await windows.writeTags(track,
        title: 'New', artist: '', album: '', genre: '');
    expect(actual, track.locator);
    expect(calls, isEmpty);
  });
}
