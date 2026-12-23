// Lets "flutter drive" run the integration tests in profile mode, for real timings; what the
// test reports lands in build/integration_response_data.json.
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver();
