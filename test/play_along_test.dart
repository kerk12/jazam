import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/play_along.dart';
import 'package:jazam/app/widgets/bar_cell.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/tracker.dart';
import 'package:material_ui/material_ui.dart';

import 'ui.dart';

class FakeClock {
  double now = 0.0;
  double call() => now;
}

/// 88 bars at 120 BPM, a bar being [per] beats: G G Em Em C/D G G, over and over.
/// With a second set two semitones up when there is a [capo].
(LiveModel, SyncTracker, FakeClock) song({int per = 4, int? capo = 2}) {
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
      beatsPerBar: per, capo: capo ?? 0, sections: capo == null ? const [] : const [(0, 'Intro'), (16, 'Verse 1')]);
  return (model, tracker, clock);
}

void main() {
  String chord(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

  /// Lets the screen look at the clock, and any animation end.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 40));
  }

  PlayAlong screen(LiveModel model, {VoidCallback? onBack}) =>
      PlayAlong(model: model, title: 'Stand By Me', artist: 'Ben E. King', onBack: onBack ?? () {});

  testWidgets('follows the song', (tester) async {
    final (model, tracker, clock) = song();
    var back = 0;
    await show(tester, screen(model, onBack: () => back++));
    expect(chord(tester, 'current-chord'), 'G');
    expect(find.text('Intro'), findsOneWidget);
    expect(chord(tester, 'sync-state'), 'Listening');

    tracker.observe(19.1, 0); // the third beat of bar 10, six before the change
    await settle(tester);
    expect(chord(tester, 'current-chord'), 'Em');
    expect(chord(tester, 'next-chord'), 'C');
    expect(find.text('Verse 1'), findsOneWidget);
    expect(find.text('Bar 10 of 88'), findsOneWidget);
    expect(find.text('Ben E. King \u{b7} A major \u{b7} 120 BPM'), findsOneWidget);
    expect(find.text('0:19'), findsOneWidget);
    expect(chord(tester, 'sync-state'), 'In sync');
    await looksLike('play_along');

    clock.now = 2.5; // the last beat of bar 11
    await settle(tester);
    expect(find.text('Bar 11 of 88'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('beat'), findsOneWidget);
    await looksLike('play_along_last_beat');

    await tester.tap(find.bySemanticsLabel('Back'));
    expect(back, 1);
  });

  testWidgets('the next panel grows, and starts over at once when the chord changes', (tester) async {
    final (model, tracker, clock) = song();
    double panel() => tester.getSize(find.ancestor(of: find.byKey(const Key('next-chord')), matching: find.byType(ColoredBox)).first).height;
    tracker.observe(0.05, 0);
    await show(tester, screen(model));
    final heights = <double>[];
    for (var beat = 0; beat < 8; beat++) {
      clock.now = beat * 0.5;
      await settle(tester);
      heights.add(panel());
    }
    expect(heights, [122, 122, 122, 122, 150, 182, 220, 262]);

    clock.now = 3.0; // back to two beats left, then watch one change on its way
    await settle(tester);
    clock.now = 3.5;
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 60));
    expect(panel(), inExclusiveRange(220, 262));
    clock.now = 4.0; // the change itself
    await tester.pump(const Duration(milliseconds: 40));
    expect(chord(tester, 'current-chord'), 'Em');
    expect(panel(), 122);
  });

  testWidgets('tapping a bar says the song is there, and the switch changes the chords', (tester) async {
    final (model, tracker, _) = song();
    tracker.observe(0.05, 0);
    await show(tester, screen(model));
    await settle(tester);
    expect(find.byType(BarCell), findsNWidgets(8));
    await tester.tap(find.bySemanticsLabel('Bar 5, C, D. Tap if the song is here'));
    await settle(tester);
    expect((tracker.position(), tracker.source), (8.0, 'manual'));
    expect(chord(tester, 'current-chord'), 'C');
    await tester.tap(find.text('Sounding'));
    await settle(tester);
    expect(chord(tester, 'current-chord'), 'D');
    await tester.tap(find.text('Capo 2'));
    await settle(tester);
    expect(chord(tester, 'current-chord'), 'C');
  });

  testWidgets('three beats in a bar, without a sheet', (tester) async {
    final (model, tracker, _) = song(per: 3, capo: null);
    tracker.observe(12 * 0.5 + 0.05, 0); // the bar with C and D
    await show(tester, screen(model));
    await settle(tester);
    expect(find.text('Whole song'), findsOneWidget);
    expect(find.text('Sounding'), findsNothing);
    expect(chord(tester, 'current-chord'), 'C');
    expect(tester.widgetList<BarCell>(find.byType(BarCell)).last.parts, [(label: 'C', beats: 2), (label: 'D', beats: 1)]);
    await looksLike('play_along_open');
  });

  testWidgets('the end of the song has no next chord', (tester) async {
    final (model, tracker, _) = song();
    tracker.observe(model.analysis.duration - 0.2, 0);
    await show(tester, screen(model));
    await settle(tester);
    expect(find.byKey(const Key('next-chord')), findsNothing);
  });

  testWidgets('fits small screens and large text', (tester) async {
    final (model, tracker, _) = song();
    tracker.observe(3.6, 0); // the last beat of G: the panel at its highest
    await fitsSmallAndLarge(tester, () => screen(model));
  });
}
