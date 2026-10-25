import 'package:cross_amp/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('mixin.one/desktop_multi_window');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('child startup waits for native plugin registration', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getWindowDefinition');
      if (++calls < 3) throw MissingPluginException();
      return {
        'windowId': 'ready-child',
        'windowArgument': '{"kind":"playlist"}'
      };
    });
    final window = await currentWindowWhenReady();
    expect(window.windowId, 'ready-child');
    expect(calls, 3);
  });

  test('startup does not retry unrelated native errors', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      throw PlatformException(code: 'invalid-window');
    });
    await expectLater(
        currentWindowWhenReady(), throwsA(isA<PlatformException>()));
    expect(calls, 1);
  });
}
