import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/fix_timing.dart';
import 'package:jazam/app/screens/play_along.dart';
import 'package:jazam/app/widgets/bar_cell.dart';
import 'package:jazam/app/widgets/chord_diagram.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/shapes.dart';
import 'package:material_ui/material_ui.dart';

import 'ui.dart';

void main() {
  String chord(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

  /// Lets the screen look at the clock, and any animation end.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 40));
  }

  PlayAlong screen(LiveModel model,
          {VoidCallback? onBack, ValueNotifier<bool>? fixing, bool? strong, Instrument? instrument, bool diagrams = true, ValueChanged<bool>? onDiagrams, bool hearing = true, VoidCallback? onChooseSheet}) =>
      PlayAlong(
        model: model,
        title: 'Stand By Me',
        artist: 'Ben E. King',
        onBack: onBack ?? () {},
        onChart: () {},
        onSounding: model.showExtended,
        fixing: fixing ?? ValueNotifier(false),
        strongMatch: () => strong,
        instrument: instrument,
        diagrams: diagrams,
        hearing: hearing,
        onChooseSheet: onChooseSheet,
        onDiagrams: onDiagrams,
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

  testWidgets('diagrams for guitar and bass', (tester) async {
    final (model, tracker, clock) = song();
    double panel() => tester.getSize(find.byKey(const Key('next-panel'))).height;
    final asked = <bool>[];
    tracker.observe(19.1, 0);
    await show(tester, screen(model, instrument: Instrument.guitar, onDiagrams: asked.add));
    await settle(tester);
    expect(find.byType(ChordDiagram), findsNWidgets(2));
    expect(find.bySemanticsLabel('Em on guitar, frets from the low string: 0 2 2 0 0 0'), findsOneWidget);
    expect(find.text('Sounding'), findsOneWidget);
    expect(panel(), 176);
    await looksLike('play_along_guitar');
    await tester.tap(find.bySemanticsLabel('Chord diagrams'));
    expect(asked, [false]);
    clock.now = 2.5; // the last beat before the change
    await settle(tester);
    expect(panel(), 250);
    await looksLike('play_along_guitar_last_beat');

    // Hidden for now, but the button stays.
    await show(tester, screen(model, instrument: Instrument.guitar, diagrams: false, onDiagrams: asked.add));
    await settle(tester);
    expect(find.byType(ChordDiagram), findsNothing);
    await tester.tap(find.bySemanticsLabel('Chord diagrams'));
    expect(asked, [false, true]);

    model.showExtended(true); // as the session does for a bass
    await show(tester, screen(model, instrument: Instrument.bass));
    await settle(tester);
    expect(find.text('Sounding'), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r'^F#m on bass, root on E 2, minor third on E 5')), findsOneWidget);
    await looksLike('play_along_bass');

    clock.now = 17;
    await settle(tester);
    expect(find.byType(ChordDiagram), findsNWidgets(2));
    await looksLike('lost_bass');
  });

  group('on a music stand', () {
    const side = Size(844, 390);

    testWidgets('now on the left, next on the right, over a row of eight bars', (tester) async {
      final (model, tracker, clock) = song();
      double panel() => tester.getSize(find.byKey(const Key('next-panel'))).width;
      Future<List<double>> widths({Instrument? instrument}) async {
        clock.now = 0;
        tracker.observe(0.05, 0);
        await show(tester, screen(model, instrument: instrument), size: side, padding: EdgeInsets.zero);
        final out = <double>[];
        for (final beat in [0, 4, 5, 6, 7]) {
          clock.now = beat * 0.5;
          await settle(tester);
          out.add(panel());
        }
        return out;
      }

      expect(await widths(), [250, 290, 335, 380, 430]);
      expect(find.byType(BarCell), findsNWidgets(8));
      expect(find.text('Chart'), findsNothing);
      expect(find.bySemanticsLabel('Back'), findsNothing);
      expect(find.text('Ben E. King \u{b7} A major \u{b7} 120 BPM'), findsOneWidget);
      await looksLike('stand_last_beat');
      expect(await widths(instrument: Instrument.guitar), [310, 334, 358, 380, 400]);
      await looksLike('stand_guitar_last_beat');
      clock.now = 20;
      await settle(tester);
      expect(find.text('Last heard 20 seconds ago. Still counting.'), findsOneWidget);
      await looksLike('stand_lost');
    });

    testWidgets('turning the phone in the middle of a song', (tester) async {
      final (model, tracker, _) = song();
      tracker.observe(19.1, 0);
      final playing = screen(model);
      await show(tester, playing);
      await settle(tester);
      await show(tester, playing, size: side, padding: EdgeInsets.zero);
      await settle(tester);
      expect((chord(tester, 'current-chord'), chord(tester, 'next-chord')), ('Em', 'C'));
      expect((chord(tester, 'sync-state'), tracker.position()), ('In sync', 19.1));
      await looksLike('stand');
      await show(tester, playing);
      await settle(tester);
      expect(chord(tester, 'current-chord'), 'Em');
      expect(find.text('Chart'), findsOneWidget);
    });

    testWidgets('only this screen turns, and not under Fix the timing', (tester) async {
      final asked = <int>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') asked.add((call.arguments as List).length);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final (model, tracker, _) = song();
      tracker.observe(0.05, 0);
      final fixing = ValueNotifier(false);
      await show(tester, screen(model, fixing: fixing));
      fixing.value = true;
      await settle(tester);
      fixing.value = false;
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
      expect(asked, [3, 1, 3, 1]);
    });

    testWidgets('fits short screens, cutouts and large text', (tester) async {
      final (model, tracker, clock) = song();
      for (final (size, scale, padding) in [
        (const Size(640, 360), 1.0, EdgeInsets.zero),
        (const Size(568, 320), 1.3, const EdgeInsets.only(top: 24, bottom: 24)),
        (side, 1.5, const EdgeInsets.only(left: 60, right: 60, top: 24, bottom: 24)),
      ]) {
        for (final instrument in [null, ...Instrument.values]) {
          for (final now in [0.0, 3.55, 20.0]) {
            clock.now = 0;
            tracker.observe(0.05, 0);
            clock.now = now;
            await show(tester, screen(model, instrument: instrument), size: size, textScale: scale, padding: padding);
            await settle(tester);
            expect(tester.takeException(), isNull, reason: '$size $scale $instrument $now');
          }
        }
      }
      await looksLike('stand_cutout');
      await show(tester, screen(model, fixing: ValueNotifier(true)), size: const Size(640, 360));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('before the song is heard nothing counts', (tester) async {
    final (model, tracker, clock) = song();
    await show(tester, screen(model));
    clock.now = 30;
    await settle(tester);
    expect((chord(tester, 'current-chord'), chord(tester, 'next-chord')), ('G', 'Em'));
    expect(find.text('Play the song.\nThe chords start when Jazam hears it.'), findsOneWidget);
    expect(find.text('88 bars'), findsOneWidget);
    expect(find.textContaining('beat'), findsNothing);
    expect(find.text('0:00'), findsNothing);
    await looksLike('not_heard');
    await show(tester, screen(model), size: const Size(844, 390), padding: EdgeInsets.zero);
    await settle(tester);
    await looksLike('stand_not_heard');

    await show(tester, screen(model, hearing: false));
    await settle(tester);
    expect(find.text('The microphone is off. Set the timing by hand.'), findsOneWidget);
    expect(chord(tester, 'sync-state'), 'Mic off');
    await tester.tap(find.text('Set the timing by hand'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel(RegExp('^First chord, G')));
    await settle(tester);
    expect(tracker.position(), 0);
    clock.now = 34.1;
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(chord(tester, 'current-chord'), 'Em');
    expect(find.text('The microphone is off. Still counting.'), findsOneWidget);

    await fitsSmallAndLarge(tester, () => screen(song().$1));
    await fitsSmallAndLarge(tester, () => screen(song().$1, hearing: false, instrument: Instrument.guitar));
  });

  testWidgets('sideways, the chord stays below the title under a tall status bar', (tester) async {
    final (model, tracker, _) = song();
    tracker.observe(19.1, 0);
    for (final hearing in [true, false]) {
      await show(tester, screen(model, hearing: hearing), size: const Size(952, 427), padding: const EdgeInsets.only(top: 52));
      await settle(tester);
      final title = tester.getRect(find.text('Stand By Me')), chord = tester.getRect(find.byKey(const Key('current-chord')));
      expect(chord.top, greaterThan(title.bottom + 2));
    }
  });

  testWidgets('a note when no sheet fits', (tester) async {
    final (model, tracker, clock) = song(capo: null);
    var asked = 0;
    tracker.observe(19.1, 0);
    await show(tester, screen(model, onChooseSheet: () => asked++));
    await settle(tester);
    expect(find.textContaining('No sheet fits this recording.'), findsOneWidget);
    await looksLike('no_sheet');
    await tester.tap(find.text('Choose a chord sheet'));
    expect(asked, 1);
    await fitsSmallAndLarge(tester, () => screen(model, onChooseSheet: () {}));
    clock.now = 20; // losing the song is more urgent
    await show(tester, screen(model, onChooseSheet: () => asked++));
    await settle(tester);
    expect(find.textContaining('No sheet fits'), findsNothing);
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
    for (final instrument in Instrument.values) {
      await fitsSmallAndLarge(tester, () => screen(model, instrument: instrument));
    }
    clock.now = 20;
    await fitsSmallAndLarge(tester, () => screen(model));
    await fitsSmallAndLarge(tester, () => screen(model, instrument: Instrument.guitar));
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
