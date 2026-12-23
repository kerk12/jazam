import 'package:material_ui/material_ui.dart';

import '../../core/live.dart';
import 'bar_cell.dart';

/// Bars of the song in rows, as many as [count] from bar [first] on.
class BarGrid extends StatelessWidget {
  const BarGrid({
    super.key,
    required this.model,
    required this.first,
    required this.count,
    required this.bar,
    required this.beat,
    required this.onBar,
    this.outlined = false,
    this.perRow = 4,
    this.height = 54,
    this.fontSize = 25,
    this.ticks = true,
    this.currentKey,
  });

  final LiveModel model;
  final int first, count, perRow;
  final int bar, beat; // where the song is
  final bool outlined, ticks;
  final double height, fontSize;
  final ValueChanged<int> onBar;
  final Key? currentKey; // for the bar the song is in

  static const gap = 3.0;

  @override
  Widget build(BuildContext context) {
    final rows = (count / perRow).ceil();
    return SizedBox(
      height: rows * (height + gap) - gap,
      child: LayoutBuilder(builder: (context, box) {
        final wide = (box.maxWidth - (perRow - 1) * gap) / perRow;
        final last = first + count < model.bars ? first + count : model.bars;
        final here = bar >= first && bar < last;
        return Stack(clipBehavior: Clip.none, children: [
          // The current bar last, so that its ring lies on top.
          for (final b in [for (var b = first; b < last; b++) if (b != bar) b, if (here) bar])
            Positioned(
              key: ValueKey(b),
              left: (b - first) % perRow * (wide + gap),
              top: (b - first) ~/ perRow * (height + gap),
              width: wide,
              child: BarCell(
                key: b == bar ? currentKey : null,
                number: b + 1,
                parts: model.barParts(b),
                beatsPerBar: model.beatsPerBar,
                beat: b == bar ? beat - b * model.beatsPerBar : null,
                firstLabel: (b - first) % perRow == 0 || model.startsNew(b),
                outlined: outlined,
                height: height,
                fontSize: fontSize,
                ticks: ticks,
                onTap: () => onBar(b),
              ),
            ),
        ]);
      }),
    );
  }
}
