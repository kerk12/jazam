import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'chord_text.dart';

/// Up to four chords side by side, each on its colour.
class ChordBlocks extends StatelessWidget {
  const ChordBlocks(this.labels, {super.key, required this.height});
  final List<String> labels;
  final double height;

  static const _width = 75.0, _inset = 10.0;

  @override
  Widget build(BuildContext context) => Row(spacing: 3, children: [
        for (var i = 0; i < 4; i++)
          Expanded(child: i < labels.length ? _block(labels[i]) : SizedBox(height: height)),
      ]);

  Widget _block(String label) {
    final ink = chordInk(label);
    return Container(
      height: height,
      color: ink.fill,
      padding: const EdgeInsets.only(left: _inset),
      alignment: Alignment.centerLeft,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: ink.letters),
        child: LayoutBuilder(builder: (context, box) {
          final fits = fitWidth(label, box.maxWidth - 4, width: _width);
          return ChordText(label, size: fits < 26 ? fits : 26, width: _width);
        }),
      ),
    );
  }
}
