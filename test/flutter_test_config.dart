import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the app's font, so that tests measure and draw the text users see.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final font = await File('assets/fonts/Archivo.ttf').readAsBytes();
  await (FontLoader('Archivo')..addFont(Future.value(ByteData.sublistView(font)))).load();
  await testMain();
}
