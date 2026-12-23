import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/theme.dart';
import 'package:jazam/app/widgets/bar_cell.dart';
import 'package:jazam/app/widgets/buttons.dart';
import 'package:jazam/app/widgets/chord_text.dart';
import 'package:jazam/app/widgets/petal_wheel.dart';
import 'package:jazam/app/widgets/rows.dart';
import 'package:jazam/app/widgets/song_strip.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/prepare_status.dart';
import 'package:material_ui/material_ui.dart';

import 'ui.dart';

void main() {
  test('every triad has its colour', () {
    for (final (i, root) in pitches.indexed) {
      final major = chordInk(root), minor = chordInk('${root}m');
      expect((major.fill, major.letters, major.outline), (majorColors[i], Shades.background, majorColors[i]), reason: root);
      expect((minor.fill, minor.letters, minor.outline), (minorColors[i], Shades.text, minorOutlines[i]), reason: '${root}m');
    }
    // Spot checks against the design, in case the lists are ever sorted differently.
    expect(chordInk('G').fill, const Color(0xFFFE796B));
    expect(chordInk('Em').fill, const Color(0xFF7F211B));
    expect(chordInk('Em').outline, const Color(0xFFDB6D60));
  });

  test('other chords take the colour of their root and third', () {
    expect(chordInk('A7sus4').fill, chordInk('A').fill);
    expect(chordInk('F#m7').fill, chordInk('F#m').fill);
    expect(chordInk('G/B').fill, chordInk('G').fill);
    expect(chordInk('Cmaj7').fill, chordInk('C').fill);
    expect(chordInk('Bdim').fill, chordInk('Bm').fill);
    expect(chordInk('Db').fill, chordInk('C#').fill);
    expect(chordInk(noChord), ChordInk.none);
    expect(shownChord(noChord), 'N.C.');
  });

  testWidgets('a chord is as large as its box allows', (tester) async {
    final (one, wide) = fitChord('G', wide: 352, high: 200);
    expect(one, closeTo(200 / 0.7, 0.01));
    expect(wide, 110);
    expect(fitChord('G', wide: 5000, high: 5000).$1, 400);
    final (long, narrow) = fitChord('Cadd9', wide: 352, high: 5000);
    expect(narrow, 62);
    await show(tester, Center(child: ChordText('Cadd9', size: long, width: narrow)));
    expect(tester.getSize(find.byType(ChordText)).width, closeTo(352, 1));
    expect(fitChord('Cadd9', wide: 352, high: 5000, outlined: true).$1, lessThan(long));
  });

  testWidgets('the shared widgets look right', (tester) async {
    final segments = [
      for (final (i, label) in ['G', 'Em', 'C', 'D', 'G', 'N'].indexed) ChordSegment(i * 10.0, i * 10.0 + 10, label),
    ];
    Widget bar(List<BarPart> parts, {int? beat, bool first = true, bool outlined = false, int per = 4}) => Expanded(
        child: BarCell(number: 1, parts: parts, beatsPerBar: per, beat: beat, firstLabel: first, outlined: outlined, onTap: () {}));
    await show(
      tester,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
            const Center(child: PetalWheel(size: 180, named: true)),
            PillButton('Primary', onPressed: () {}),
            PillButton('Outlined', kind: ButtonKind.outlined, onPressed: () {}),
            SegmentedSwitch(labels: const ['Capo 2', 'Sounding'], selected: 0, onSelected: (_) {}),
            const StepRow(mark: Progress.done, title: 'Done', detail: 'With a detail'),
            const StepRow(mark: Progress.running, title: 'Running'),
            const StepRow(mark: Progress.waiting, title: 'Waiting'),
            const StepRow(mark: Progress.skipped, title: 'Skipped'),
            RadioRow(title: 'On', detail: 'What it does', selected: true, onTap: () {}),
            SongStrip(segments: segments, duration: 60, height: 22, position: 25, overhang: 4),
            SongStrip(segments: segments, duration: 60, height: 22, shown: 0.5),
            Row(spacing: 3, children: [
              bar([(label: 'G', beats: 4)]),
              bar([(label: 'G', beats: 4)], first: false),
              bar([(label: 'C', beats: 2), (label: 'D/F#', beats: 2)]),
              bar([(label: 'F#m7', beats: 4)]),
            ]),
            Row(spacing: 3, children: [
              bar([(label: 'Em', beats: 1), (label: 'N', beats: 2)], per: 3, outlined: true),
              bar([(label: 'Em', beats: 4)], outlined: true, beat: 1),
              bar([(label: 'C', beats: 4)], outlined: true),
            ]),
            const Row(spacing: 30, children: [
              ChordText('Em', size: 80, width: 62),
              ChordText('G', size: 80, width: 110, outline: Color(0xFFFE796B)),
              ChordText('F#m', size: 80, width: 62, outline: Color(0xFFB48C05)),
            ]),
          ]),
        ),
      ),
      size: const Size(390, 1000),
    );
    await looksLike('widgets');
  });
}
