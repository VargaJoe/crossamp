// The multi-engine integration scenario must run via flutter drive.
// Keep the legacy target as an alias for existing invocations.
import 'skin_validation_test.dart' as validation;

Future<void> main([List<String> args = const []]) => validation.main(args);
