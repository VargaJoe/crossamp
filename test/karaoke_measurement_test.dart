import 'package:flutter_test/flutter_test.dart';
import '../tool/karaoke_smoke.dart' show presentationErrorUpper;

void main() {
  Map<String, dynamic> sample(double source, double receipt) => {
        'cueTimeMs': 1000,
        'sourcePositionMs': source,
        'nativePositionMs': receipt,
        'anchorUncertaintyMs': 10,
        'frameClockUncertaintyMs': 17,
      };
  test('late frame paint cannot be hidden by a small mapped build error', () {
    expect(presentationErrorUpper(sample(1010, 1250)), 250);
  });
  test('late receipt cannot hide a cue submitted early', () {
    expect(presentationErrorUpper(sample(900, 1010)), 127);
  });
  test('current frame submission duration participates in the bound', () {
    final row = sample(1010, 1190)..['submissionSourcePositionMs'] = 1140;
    expect(presentationErrorUpper(row), 190);
  });
  test('a consumption stall during paint cannot cancel the early build bound', () {
    final row = sample(900, 1000)..['submissionSourcePositionMs'] = 1000;
    expect(presentationErrorUpper(row), 127);
  });
}
