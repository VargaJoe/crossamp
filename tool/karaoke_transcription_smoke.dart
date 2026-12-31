// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

import 'dart:io';
import 'package:cross_amp/services/karaoke/stem_worker.dart';
import 'package:cross_amp/services/karaoke/whisper_draft.dart';
import 'package:flutter_test/flutter_test.dart';

/// Explicit online tool install. Supply synthetic speech only.
void main() {
  test('verified CPU tools produce an editable timed draft', () async {
    final speech = File(Platform.environment['CROSSAMP_TEST_SPEECH']!);
    expect(await speech.exists(), true);
    final root = Directory('build/k4/whisper-smoke').absolute;
    final model = WhisperDraft(root);
    await model.install((_) {});
    final job = await root.createTemp('transcribe-');
    try {
      final bin = File(Platform.environment['CROSSAMP_FFMPEG_PATH'] ??
          'build/windows/x64/runner/Release/ffmpeg.exe');
      await StemWorker(ffmpeg: bin.absolute.path).prepare(
          source: speech, separate: false, directory: job, progress: (_) {});
      final result =
          await model.transcribe(File('${job.path}/backing.wav'), job, 12000);
      expect(result.text, contains('[00:'));
      expect(result.text.toLowerCase(), contains('test'));
    } finally {
      await job.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 6)));
}
