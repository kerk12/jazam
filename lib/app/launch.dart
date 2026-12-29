import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;

/// Taps on the Quick Settings tile, and on Listen in the app icon's shortcuts, sent by
/// MainActivity.kt. A tap that opened the app counts too.
Stream<void> listenRequests() {
  const channel = MethodChannel('me.kgiannakis.jazam/launch');
  final requests = StreamController<void>();
  Future<void> take() async {
    try {
      if (await channel.invokeMethod<bool>('takeListen') ?? false) requests.add(null);
    } catch (problem) {
      debugPrint('[jazam] Launch: $problem');
    }
  }

  requests
    ..onListen = () {
      channel.setMethodCallHandler((call) async {
        if (call.method == 'listen') await take();
      });
      take();
    }
    ..onCancel = () => channel.setMethodCallHandler(null);
  return requests.stream;
}
