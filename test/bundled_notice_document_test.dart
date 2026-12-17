import 'dart:convert';

import 'package:cross_amp/ui/about_page.dart';
import 'package:cross_amp/ui/bundled_notice_document.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chunking preserves complete licence text and Unicode boundaries', () {
    final text = '${List.filled(5999, 'a').join()}😀'
        '${List.filled(7000, 'b').join()}\r\nLicence © end\n';
    final document = BundledNoticeDocument(text);
    final chunks = List.generate(document.chunkCount, document.chunk);
    expect(chunks.join(), text);
    expect(chunks.any((chunk) => chunk.contains('😀')), isTrue);
    expect(chunks.every((chunk) => chunk.length <= 6001), isTrue);
  });

  testWidgets('large offline notices mount bounded text and reach final notice',
      (tester) async {
    const asset = 'test-large-licence.txt';
    final text = 'LARGE NOTICE START\n'
        '${List.filled(40000, 'Full copied licence sentence with copyright and permission.\n').join()}'
        'FINAL NOTICE MARKER\n';
    final bytes = ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    rootBundle.evict(asset);
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final requested = utf8.decode(message!.buffer
          .asUint8List(message.offsetInBytes, message.lengthInBytes));
      return requested == asset ? bytes : null;
    });
    addTearDown(() {
      rootBundle.evict(asset);
      messenger.setMockMessageHandler('flutter/assets', null);
    });
    await tester.runAsync(() => rootBundle.loadString(asset));
    await tester.pumpWidget(const MaterialApp(
        home: BundledNoticePage(title: 'Large notice', asset: asset)));
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('LARGE NOTICE START'), findsOneWidget);
    expect(find.textContaining('FINAL NOTICE MARKER'), findsNothing);
    expect(find.byType(SelectableText).evaluate().length, lessThan(10));

    for (var attempt = 0; attempt < 8; attempt++) {
      final position = tester
          .state<ScrollableState>(find
              .descendant(
                  of: find.byType(ListView), matching: find.byType(Scrollable))
              .first)
          .position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      if (find.textContaining('FINAL NOTICE MARKER').evaluate().isNotEmpty) {
        break;
      }
    }
    expect(find.textContaining('FINAL NOTICE MARKER'), findsOneWidget);
    expect(find.byType(SelectableText).evaluate().length, lessThan(10));
    expect(tester.takeException(), isNull);
  });
}
