import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/fix_timing.dart';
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

  PlayAlong screen(LiveModel model, {VoidCallback? onBack, ValueNotifier<bool>? fixing, bool? strong}) => PlayAlong(
        model: model,
        title: 'Stand By Me',
        artist: 'Ben E. King',
        onBack: onBack ?? () {},
        fixing: fixing ?? ValueNotifier(false),
        strongMatch: () => strong,
      );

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
    double panel() => tester.getSize(find.byKey(const Key('next-panel'))).height;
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
    final (model, tracker, clock) = song();
    tracker.observe(3.6, 0); // the last beat of G: the panel at its highest
    await fitsSmallAndLarge(tester, () => screen(model));
    await fitsSmallAndLarge(tester, () => screen(model, fixing: ValueNotifier(true)));
    clock.now = 20;
    await fitsSmallAndLarge(tester, () => screen(model));
  });

  testWidgets('loses the song, counts on, and finds it again', (tester) async {
    final (model, tracker, clock) = song();
    tracker.observe(2.1, 0);
    await show(tester, screen(model));
    clock.now = 14.9;
    await settle(tester);
    expect(chord(tester, 'sync-state'), 'In sync');
    expect(find.textContaining('Last heard'), findsNothing);

    clock.now = 17; // at 19.1 in the song, the same place as the first picture
    await settle(tester);
    expect(chord(tester, 'sync-state'), 'Listening');
    expect(chord(tester, 'current-chord'), 'Em');
    expect(find.text('Last heard 17 seconds ago. Still counting.'), findsOneWidget);
    expect(find.text('Sounding'), findsNothing);
    expect(tester.widgetList<BarCell>(find.byType(BarCell)).every((bar) => bar.outlined), isTrue);
    await looksLike('lost');

    // A fix by hand moves the position, but nobody has heard the song.
    await tester.tap(find.text('Set the timing by hand'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel(RegExp('^Next chord, C')));
    await settle(tester);
    expect(tracker.position(), 22);
    expect(find.text('Last heard 17 seconds ago'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(chord(tester, 'current-chord'), 'C');
    expect(chord(tester, 'sync-state'), 'Listening');

    tracker.observe(22.1, 17);
    await settle(tester);
    expect(chord(tester, 'sync-state'), 'In sync');
    expect(find.text('Sounding'), findsOneWidget);
  });

  testWidgets('fix the timing', (tester) async {
    final (model, tracker, clock) = song();
    tracker.observe(18.7, 0); // Em began at 18.0
    final fixing = ValueNotifier(false);
    await show(tester, screen(model, fixing: fixing, strong: true));
    await tester.tap(find.byKey(const Key('sync-state')));
    await settle(tester);
    expect(fixing.value, isTrue);
    expect(find.text('Last heard just now, a strong match'), findsOneWidget);

    // Within a second of its start "Previous" is the chord before, after that this one.
    expect(find.bySemanticsLabel(RegExp('^Previous chord, G')), findsOneWidget);
    clock.now = 0.4;
    await settle(tester);
    expect(find.bySemanticsLabel(RegExp('^Previous chord, Em')), findsOneWidget);
    await looksLike('fix_timing');
    await tester.tap(find.bySemanticsLabel(RegExp('^Previous chord')));
    await settle(tester);
    expect(tracker.position(), 18);
    expect(find.bySemanticsLabel(RegExp('^Previous chord, G')), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Forward one second'));
    await settle(tester);
    expect(tracker.position(), 19);
    expect(find.text('0:19'), findsWidgets);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.bySemanticsLabel('Shift by plus 25 milliseconds'));
    }
    await settle(tester);
    expect(model.player.latencyOffset, 0.05);
    expect(find.text('+50 ms'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(fixing.value, isFalse);
    expect(find.text('Fix the timing'), findsNothing);
  });

  test('when the song was last heard, and the shift, in words', () {
    expect(lastHeardText(null), 'Not heard yet');
    expect(lastHeardText(0.4), 'Last heard just now');
    expect(lastHeardText(1.9, strong: false), 'Last heard 1 second ago, a weak match');
    expect(lastHeardText(59.9), 'Last heard 59 seconds ago');
    expect(lastHeardText(61), 'Last heard 1 minute ago');
    expect(lastHeardText(200), 'Last heard 3 minutes ago');
    expect([shiftText(0), shiftText(0.05), shiftText(-0.025)], ['0 ms', '+50 ms', '\u{2212}25 ms']);
  });
}
