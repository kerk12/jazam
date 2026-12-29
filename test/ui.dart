// Helpers for the widget tests.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/session.dart';
import 'package:jazam/app/theme.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/tracker.dart';
import 'package:jazam/main.dart';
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

/// Shows the whole app around [session], on an upright phone.
Future<void> showApp(WidgetTester tester, Session session, {Stream<void>? listenRequests}) async {
  tester.view
    ..physicalSize = artboard
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(JazamApp(session: session, listenRequests: listenRequests));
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

class FakeClock {
  double now = 0.0;
  double call() => now;
}

/// 88 bars at 120 BPM, a bar being [per] beats: G G Em Em C/D G G, over and over.
/// With a second set two semitones up when there is a [capo].
(LiveModel, SyncTracker, FakeClock) song({int per = 4, int? capo = 2, List<(double, String)>? sections}) {
  const written = ['G', 'Em', 'C', 'D', 'G'], sounding = ['A', 'F#m', 'D', 'E', 'A'];
  final lengths = [2 * per, 2 * per, per - per ~/ 2, per ~/ 2, 2 * per];
  const beatSeconds = 0.5;
  final beats = 88 * per;
  List<ChordSegment> segments(List<String> labels) {
    final out = <ChordSegment>[];
    var at = 0;
    for (var i = 0; at < beats; i++) {
      final end = at + lengths[i % 5] < beats ? at + lengths[i % 5] : beats;
      out.add(ChordSegment(at * beatSeconds, end * beatSeconds, labels[i % 5]));
      at = end;
    }
    return mergeAdjacent(out);
  }

  final analysis = Analysis(
    duration: beats * beatSeconds,
    tempo: 120,
    key: 'A major',
    beats: Float64List.fromList([for (var i = 0; i < beats; i++) i * beatSeconds]),
    segments: segments(written),
    engine: 'sheet',
    extendedSegments: capo == null ? null : segments(sounding),
  );
  final clock = FakeClock();
  final tracker = SyncTracker(clock: clock.call);
  final model = LiveModel(analysis, LivePlayer(tracker, analysis.duration),
      beatsPerBar: per, capo: capo ?? 0, sections: sections ?? (capo == null ? const [] : const [(0, 'Intro'), (16, 'Verse 1')]));
  return (model, tracker, clock);
}
