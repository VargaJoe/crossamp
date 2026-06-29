import 'package:flutter_test/flutter_test.dart';
import 'package:cross_amp/main.dart';
import 'package:cross_amp/src/rust/frb_generated.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => await RustLib.init());
  testWidgets('Main window renders', (WidgetTester tester) async {
    await tester.pumpWidget(const CrossAmpApp());
    expect(find.text('CrossAmp'), findsOneWidget);
  });
}
