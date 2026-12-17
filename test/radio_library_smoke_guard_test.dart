import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../tool/radio_center_smoke.dart' show requireRadioSmokeProfile;

void main() {
  test(
      'radio smoke also preserves the new media-library profile before app startup',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('crossamp-radio-library-guard-');
    try {
      final file = File('${dir.path}/library.json');
      await file.writeAsString('preserve');
      await expectLater(
          requireRadioSmokeProfile(dir.path, testMode: true, child: false),
          throwsStateError);
      expect(await file.readAsString(), 'preserve');
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
