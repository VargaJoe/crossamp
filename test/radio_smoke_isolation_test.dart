import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../tool/radio_center_smoke.dart' show requireRadioSmokeProfile;

void main() {
  test('radio smoke refuses missing isolation before application startup',
      () async {
    await expectLater(
        requireRadioSmokeProfile('', testMode: false, child: false),
        throwsStateError);
    await expectLater(
        requireRadioSmokeProfile('', testMode: true, child: false),
        throwsStateError);
    await expectLater(
        requireRadioSmokeProfile('relative/profile',
            testMode: true, child: false),
        throwsStateError);
  });
  test('radio smoke refuses an existing player profile without touching it',
      () async {
    final dir = await Directory.systemTemp.createTemp('crossamp-radio-guard-');
    final state = await File('${dir.path}/player.json')
        .writeAsString('personal sentinel');
    try {
      await expectLater(
          requireRadioSmokeProfile(dir.path, testMode: true, child: false),
          throwsStateError);
      expect(await state.readAsString(), 'personal sentinel');
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('radio smoke refuses an existing radio library without touching it',
      () async {
    final dir = await Directory.systemTemp.createTemp('crossamp-radio-guard-');
    final state =
        await File('${dir.path}/radio.json').writeAsString('radio sentinel');
    try {
      await expectLater(
          requireRadioSmokeProfile(dir.path, testMode: true, child: false),
          throwsStateError);
      expect(await state.readAsString(), 'radio sentinel');
    } finally {
      await dir.delete(recursive: true);
    }
  });
  test('fresh profile and already-started isolated child are accepted',
      () async {
    final dir = await Directory.systemTemp.createTemp('crossamp-radio-guard-');
    try {
      await requireRadioSmokeProfile(dir.path, testMode: true, child: false);
      await File('${dir.path}/player.json').writeAsString('test profile');
      await requireRadioSmokeProfile(dir.path, testMode: true, child: true);
      await expectLater(
          requireRadioSmokeProfile(dir.path, testMode: false, child: true),
          throwsStateError);
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
