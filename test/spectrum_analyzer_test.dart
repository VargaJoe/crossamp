import 'dart:async';
import 'package:cross_amp/ui/skin/spectrum_analyzer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'real levels attack immediately, peaks hold then decay, clear is immediate',
      () {
    final levels = SpectrumLevels();
    levels.accept([1]);
    levels.advance(1 / 60);
    expect(levels.heights[0], 1);
    expect(levels.peaks[0], 1);
    levels.accept([0]);
    levels.advance(0.1);
    expect(levels.heights[0], lessThan(1));
    expect(levels.peaks[0], 1);
    for (var i = 0; i < 20; i++) {
      levels.advance(0.1);
    }
    expect(levels.peaks[0], 0);
    levels.accept(List.filled(20, 1));
    levels.advance(0.01);
    levels.clear();
    expect(levels.heights.every((v) => v == 0), true);
    expect(levels.peaks.every((v) => v == 0), true);
    levels.dispose();
  });

  test('invalid and incomplete native frames cannot create invalid geometry',
      () {
    final levels = SpectrumLevels();
    levels.accept([double.nan, double.infinity, -1, 2]);
    levels.advance(0.016);
    expect(levels.heights.take(4), [0, 0, 0, 1]);
    expect(levels.heights.skip(4).every((v) => v == 0), true);
    levels.dispose();
  });

  testWidgets(
      'one request in flight; stopping rejects stale result and clears peaks',
      (tester) async {
    final pending = Completer<List<double>>();
    var calls = 0;
    Widget app(bool active) => MaterialApp(
        home: Center(
            child: SizedBox(
                width: 75,
                height: 16,
                child: SpectrumAnalyzer(
                    active: active,
                    readBands: () {
                      calls++;
                      return pending.future;
                    }))));
    await tester.pumpWidget(app(true));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 40));
    expect(calls, 1);
    await tester.pumpWidget(app(false));
    pending.complete(List.filled(20, 1));
    await tester.pump(const Duration(milliseconds: 100));
    final painter = tester
        .widget<CustomPaint>(find.descendant(
            of: find.byType(SpectrumAnalyzer),
            matching: find.byType(CustomPaint)))
        .painter! as SpectrumPainter;
    expect(painter.levels.heights.every((v) => v == 0), true);
    expect(painter.levels.peaks.every((v) => v == 0), true);
    expect(calls, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('click disables native polling and re-enables it',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: SizedBox(
            width: 75,
            height: 16,
            child: SpectrumAnalyzer(
                active: true,
                readBands: () async {
                  calls++;
                  return List.filled(20, 0.5);
                }))));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 40));
    expect(calls, greaterThan(0));
    await tester.tap(find.byType(SpectrumAnalyzer));
    await tester.pump();
    final stoppedCalls = calls;
    await tester.pump(const Duration(milliseconds: 100));
    expect(calls, stoppedCalls);
    await tester.tap(find.byType(SpectrumAnalyzer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(calls, greaterThan(stoppedCalls));
    await tester.pumpWidget(const SizedBox());
  });
}
