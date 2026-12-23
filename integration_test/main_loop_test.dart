// The main loop as the open app has it: the chords come from the recording. See main_loop.dart.
//
//   flutter test integration_test/main_loop_test.dart -d <device>
//   flutter drive --driver=test_driver/integration_test.dart \
//       --target=integration_test/main_loop_test.dart --profile -d <device>     (real speed)
import 'main_loop.dart';

void main() => mainLoopTest(expectSheet: false);
