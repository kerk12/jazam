import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/live.dart' show BarPart;
import '../theme.dart';
import 'chord_text.dart';

/// One bar: a block per chord. The current bar has a ring, and one tick per beat.
class BarCell extends StatelessWidget {
  const BarCell({
    super.key,
    required this.number,
    required this.parts,
    required this.beatsPerBar,
    required this.onTap,
    this.beat,
    this.firstLabel = true,
    this.outlined = false,
    this.height = 54,
    this.fontSize = 25,
    this.ticks = true,
  });

  final int number; // from 1
  final List<BarPart> parts;
  final int beatsPerBar;
  final VoidCallback onTap;
  final int? beat; // of this bar, from 0, when the song is here; -1 just before it starts
  final bool firstLabel; // false when the bar only carries on the chord before it
  final bool outlined;
  final double height, fontSize;
  final bool ticks; // whether the current bar shows its beats

  @override
  Widget build(BuildContext context) {
    final beat = this.beat;
    final chords = parts.map((part) => shownChord(part.label)).join(', ');
    return Semantics(
      button: true,
      label: 'Bar $number, $chords. Tap if the song is here',
      selected: beat != null,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: height,
          decoration: BoxDecoration(boxShadow: [
            if (beat != null) ...const [
              BoxShadow(color: Shades.text, spreadRadius: 6),
              BoxShadow(color: Shades.background, spreadRadius: 3),
            ],
          ]),
          child: LayoutBuilder(builder: (context, box) {
            final perBeat = box.maxWidth / beatsPerBar;
            return Stack(children: [
              Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, part) in parts.indexed)
                  SizedBox(width: perBeat * part.beats, child: _part(part, perBeat * part.beats, i > 0 || firstLabel || beat != null)),
              ]),
              if (beat != null && ticks) Positioned(left: 6, right: 6, bottom: 6, child: _ticks(beat)),
            ]);
          }),
        ),
      ),
    );
  }

  Widget _part(BarPart part, double wide, bool labelled) {
    final ink = chordInk(part.label), text = shownChord(part.label);
    final whole = part.beats == beatsPerBar;
    final width = text.length > 2 || !whole ? 62.0 : 75.0, inset = whole ? 10.0 : 6.0;
    return Container(
      padding: EdgeInsets.only(left: inset, bottom: ticks ? 4 : 0),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: outlined ? Shades.background : ink.fill,
        border: outlined ? Border.all(color: ink.outline, width: 2) : null,
      ),
      child: labelled
          ? Text(
              text,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              textScaler: TextScaler.noScaling,
              style: archivo(math.min(fontSize, fitWidth(text, math.max(1, wide - inset - 4), width: width)),
                  weight: 800, width: width, spacing: -0.02, color: outlined ? Shades.text : ink.letters),
            )
          : null,
    );
  }

  Widget _ticks(int beat) {
    final colors = [
      for (final part in parts)
        for (var i = 0; i < part.beats; i++) outlined ? Shades.text : chordInk(part.label).letters,
    ];
    return Row(spacing: 3, children: [
      for (var i = 0; i < beatsPerBar; i++)
        Expanded(
          child: SizedBox(
            height: 4,
            child: ColoredBox(color: (i < colors.length ? colors[i] : Shades.text).withValues(alpha: i <= beat ? 1 : 0.28)),
          ),
        ),
    ]);
  }
}
