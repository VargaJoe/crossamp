// CrossAmp widget tests.
// NOTE: The FRB native bridge is not available in unit tests.
// Bridge-dependent widgets must be tested via integration_test on a real device/emulator.
// This file contains only pure-Dart widget tests.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('App renders without crash (stub)', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: Text('CrossAmp')),
        ),
      ),
    );
    expect(find.text('CrossAmp'), findsOneWidget);
  });
}

