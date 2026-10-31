import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../tool/media_library_smoke.dart';

void main() {
  test(
      'library AOT smoke rejects missing isolation and any existing player/radio/library before app startup',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('crossamp-library-guard-');
    final profile = '${dir.path}/profile', fixtures = '${dir.path}/fixtures';
    try {
      await expectLater(
          requireLibrarySmokeProfile(profile, fixtures,
              testMode: false, child: false),
          throwsStateError);
      await expectLater(
          requireLibrarySmokeProfile('relative', 'fixtures',
              testMode: true, child: false),
          throwsStateError);
      await requireLibrarySmokeProfile(profile, fixtures,
          testMode: true, child: false);
      await Directory(profile).create();
      for (final name in ['player.json', 'radio.json', 'library.json']) {
        final sentinel = File('$profile/$name');
        await sentinel.writeAsString('preserve');
        await expectLater(
            requireLibrarySmokeProfile(profile, fixtures,
                testMode: true, child: false),
            throwsStateError);
        expect(await sentinel.readAsString(), 'preserve');
        await sentinel.delete();
      }
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
