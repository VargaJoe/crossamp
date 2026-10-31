import 'package:cross_amp/services/android_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('crossamp/library-test');
  const access = AndroidLibraryAccess(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('folder cancellation differs from an authoritative empty scan',
      () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, anyOf('pickRoot', 'scan'));
      if (call.method == 'pickRoot') return null;
      expect(call.arguments, {'root': 'content://provider/tree/music'});
      return <Object>[];
    });
    expect(await access.pickRoot(), isNull);
    expect(await access.scan('content://provider/tree/music'), isEmpty);
  });

  test('unavailable and partial scans preserve their platform error', () async {
    for (final code in ['library_permission', 'library_incomplete']) {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: code, message: 'Refresh or reselect');
      });
      await expectLater(
          access.scan('root'),
          throwsA(
              isA<PlatformException>().having((e) => e.code, 'code', code)));
    }
  });

  test('omitted scan payload is never converted to an empty snapshot',
      () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    await expectLater(access.scan('root'), throwsFormatException);
    await expectLater(access.materialize('document'), throwsFormatException);
  });

  test('queue materialization and removal keep the opaque locator intact',
      () async {
    const locator = 'content://provider/tree/music/document/opaque%3A123';
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'materialize'
          ? '/app/library-audio/hash.mp3'
          : null;
    });
    expect(await access.materialize(locator), '/app/library-audio/hash.mp3');
    await access.releaseRoot('content://provider/tree/music');
    expect(calls[0].arguments, {'locator': locator});
    expect(calls[1].method, 'releaseRoot');
    expect(calls[1].arguments, {'root': 'content://provider/tree/music'});
  });
}
