// Helpers for the widget tests.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The size of the artboards.
const artboard = Size(390, 844);

/// Shows [child] as the app would, on a screen of [size].
Future<void> show(WidgetTester tester, Widget child,
    {Size size = artboard, double textScale = 1, EdgeInsets padding = const EdgeInsets.only(top: 44)}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: jazamTheme(),
    builder: (context, app) => MediaQuery(
      data: MediaQuery.of(context).copyWith(padding: padding, viewPadding: padding, textScaler: TextScaler.linear(textScale)),
      child: app!,
    ),
    home: Material(color: Shades.background, child: child),
  ));
}

/// Compares the screen with test/goldens/ui/[name].png. Other systems draw text slightly
/// differently, so this is only checked on Windows, where the images were made.
Future<void> looksLike(String name) async {
  if (!Platform.isWindows) return;
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ui/$name.png'));
}

/// Shows [build]'s screen on a small phone and with large system text. An overflow fails the test.
Future<void> fitsSmallAndLarge(WidgetTester tester, Widget Function() build) async {
  for (final (size, scale) in [(const Size(360, 640), 1.0), (artboard, 1.5), (const Size(320, 568), 1.3)]) {
    await show(tester, build(), size: size, textScale: scale, padding: const EdgeInsets.only(top: 24));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: '$size with text at $scale');
  }
  await tester.pumpWidget(const SizedBox());
}
