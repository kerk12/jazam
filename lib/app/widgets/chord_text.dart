import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

const _capital = 0.7; // height of a capital letter, in ems
const _tight = -0.02, _loose = 0.05; // letter spacing; outlined letters need more

final _emWidths = <(String, double, double), double>{};

/// The width of [text] in ems, in extra bold.
double _ems(String text, double width, double spacing) => _emWidths.putIfAbsent((text, width, spacing), () {
      final painter = TextPainter(
        text: TextSpan(text: text, style: archivo(100, weight: 800, width: width, spacing: spacing)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final ems = painter.width / 100;
      painter.dispose();
      return ems;
    });

/// The largest size at which [text] fits [wide], when set in [width].
double fitWidth(String text, double wide, {required double width, bool outlined = false}) =>
    wide / _ems(text, width, outlined ? _loose : _tight);

/// (font size, font width) for a chord in a box: one letter is set wide, anything longer narrow.
(double, double) fitChord(String text, {required double wide, required double high, bool outlined = false}) {
  final width = text.length == 1 ? 110.0 : 62.0;
  final size = math.min(high / _capital, fitWidth(text, wide, width: width, outlined: outlined));
  return (math.max(1.0, text.length == 1 ? math.min(size, 400) : size), width);
}

/// A chord in capitals exactly as high as its box: 0.7 of [size]. System text size does not
/// apply, as the chord already takes all the room there is.
class ChordText extends StatelessWidget {
  const ChordText(this.text, {super.key, required this.size, required this.width, this.outline, this.textKey});

  final String text;
  final double size, width;
  final Color? outline; // draws hollow letters in this colour
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final line = outline;
    final style = archivo(size, line: _capital * size, weight: 800, width: width, spacing: line == null ? _tight : _loose);
    Text letters(TextStyle style, {Key? key}) =>
        Text(text, key: key, style: style, maxLines: 1, softWrap: false, overflow: TextOverflow.visible, textScaler: TextScaler.noScaling);
    if (line == null) return letters(style, key: textKey);
    // The fill on top hides the inner half of the stroke, and where the font's shapes overlap.
    return Stack(clipBehavior: Clip.none, children: [
      ExcludeSemantics(
        child: letters(style.copyWith(
          foreground: Paint()
            ..color = line
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 0.045 * size,
        )),
      ),
      letters(style.copyWith(color: Shades.background), key: textKey),
    ]);
  }
}
