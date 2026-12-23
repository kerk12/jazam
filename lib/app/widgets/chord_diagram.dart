import 'package:material_ui/material_ui.dart';

import '../../core/shapes.dart';
import '../theme.dart';

const diagramShape = 114 / 134; // width to height

/// Whether there is a diagram to draw for [label].
bool hasShape(String label, Instrument instrument) => switch (instrument) {
      Instrument.guitar => guitarShape(label) != null,
      Instrument.bass => bassShape(label) != null,
    };

/// What a screen reader says for the diagram of [label]; null when there is none to draw.
String? diagramSpoken(String label, Instrument instrument) {
  switch (instrument) {
    case Instrument.guitar:
      final shape = guitarShape(label);
      return shape == null ? null : '$label on guitar, frets from the low string: ${shape.frets.map((f) => f < 0 ? 'x' : f).join(' ')}';
    case Instrument.bass:
      const names = {'R': 'root', '2': 'second', 'b3': 'minor third', '3': 'third', '4': 'fourth', 'b5': 'flat fifth', '5': 'fifth', '#5': 'raised fifth', '8': 'octave'};
      const strings = ['E', 'A', 'D', 'G'];
      return bassShape(label)?.fold<String>('$label on bass', (text, spot) => '$text, ${names[spot.tone]} on ${strings[spot.string]} ${spot.fret}');
  }
}

/// Where the fingers go for a chord: the neck, the nut or the first fret's number, open and
/// muted strings, and a dot per finger. Draws nothing for a chord without a shape.
class ChordDiagram extends StatelessWidget {
  const ChordDiagram(this.label, this.instrument, {super.key, required this.height, required this.ink, required this.paper});

  final String label;
  final Instrument instrument;
  final double height;
  final Color ink, paper; // the lines, and what they are drawn on

  @override
  Widget build(BuildContext context) {
    final spoken = diagramSpoken(label, instrument);
    if (spoken == null) return const SizedBox();
    return Semantics(
      image: true,
      label: spoken,
      child: CustomPaint(size: Size(height * diagramShape, height), painter: _DiagramPainter(label, instrument, ink, paper)),
    );
  }
}

class _DiagramPainter extends CustomPainter {
  const _DiagramPainter(this.label, this.instrument, this.ink, this.paper);
  final String label;
  final Instrument instrument;
  final Color ink, paper;

  // In the units of the artboards: 114 by 134, the first string at 8 or 10.
  static const _top = 24.0, _fret = 26.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.height / 134)
      ..translate(18, 0);
    switch (instrument) {
      case Instrument.guitar:
        if (guitarShape(label) case final shape?) _guitar(canvas, shape);
      case Instrument.bass:
        if (bassShape(label) case final spots?) _bass(canvas, spots);
    }
  }

  Paint _line(double width, [double opacity = 1]) => Paint()
    ..color = ink.withValues(alpha: opacity)
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;

  /// Draws the neck. Gives the height of a fret's middle.
  double Function(int fret) _neck(Canvas canvas, List<double> strings, Iterable<int> frets) {
    final base = firstFret(frets), grid = _line(1.6, 0.7);
    for (final x in strings) {
      canvas.drawLine(Offset(x, _top), Offset(x, _top + 4 * _fret), grid);
    }
    for (var i = 0; i <= 4; i++) {
      canvas.drawLine(Offset(strings.first, _top + i * _fret), Offset(strings.last, _top + i * _fret), grid);
    }
    if (base == 1) {
      canvas.drawLine(Offset(strings.first - 1, _top - 2), Offset(strings.last + 1, _top - 2), _line(5));
    } else {
      final number = _text('${base}fr', 11, ink);
      number.paint(canvas, Offset(-1 - number.width, 37 - number.height / 2));
    }
    return (fret) => _top + (fret - base + 0.5) * _fret;
  }

  void _guitar(Canvas canvas, GuitarShape shape) {
    final strings = [for (var i = 0; i < 6; i++) 8.0 + i * 16];
    final y = _neck(canvas, strings, shape.frets), barre = shape.barre;
    if (barre != null) {
      canvas.drawLine(Offset(strings[barre.$2], y(barre.$1)), Offset(strings.last, y(barre.$1)), _line(15.2)..strokeCap = StrokeCap.round);
    }
    for (final (i, fret) in shape.frets.indexed) {
      final x = strings[i];
      if (fret == 0) {
        canvas.drawCircle(Offset(x, 11), 4.5, _line(2));
      } else if (fret < 0) {
        canvas
          ..drawLine(Offset(x - 4, 7), Offset(x + 4, 15), _line(2))
          ..drawLine(Offset(x + 4, 7), Offset(x - 4, 15), _line(2));
      } else if (barre == null || fret != barre.$1 || i == barre.$2) {
        _dot(canvas, Offset(x, y(fret)), 7.6, '${shape.fingers[i]}', filled: true);
      }
    }
  }

  void _bass(Canvas canvas, List<BassSpot> spots) {
    final strings = [for (var i = 0; i < 4; i++) 10.0 + i * 25];
    final y = _neck(canvas, strings, [for (final spot in spots) spot.fret]);
    for (final (:string, :fret, :tone) in spots) {
      _dot(canvas, Offset(strings[string], fret == 0 ? 11 : y(fret)), 9.6, tone, filled: tone == 'R');
    }
  }

  void _dot(Canvas canvas, Offset at, double radius, String text, {required bool filled}) {
    canvas
      ..drawCircle(at, radius, Paint()..color = filled ? ink : paper)
      ..drawCircle(at, radius, _line(1.8));
    final letters = _text(text, 12, filled ? paper : ink);
    letters.paint(canvas, at - Offset(letters.width / 2, letters.height / 2));
  }

  TextPainter _text(String text, double size, Color color) => TextPainter(
        text: TextSpan(text: text, style: archivo(size, line: size, weight: 800, color: color)),
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  bool shouldRepaint(_DiagramPainter old) =>
      old.label != label || old.instrument != instrument || old.ink != ink || old.paper != paper;
}

/// Shows or hides the diagrams.
class DiagramButton extends StatelessWidget {
  const DiagramButton({super.key, required this.on, required this.onPressed, this.size = 50, this.off = Colors.transparent, this.outlined = true});

  final bool on;
  final VoidCallback onPressed;
  final double size;
  final Color off; // the button's colour while they are hidden
  final bool outlined;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        toggled: on,
        label: 'Chord diagrams',
        child: Material(
          color: on ? Shades.text : off,
          shape: CircleBorder(side: outlined ? const BorderSide(color: Shades.outline, width: 2) : BorderSide.none),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox.square(
              dimension: size,
              child: Center(child: CustomPaint(size: const Size.square(26), painter: _NeckIcon(on ? Shades.background : Shades.text))),
            ),
          ),
        ),
      );
}

class _NeckIcon extends CustomPainter {
  const _NeckIcon(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    Paint line(double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    for (final x in const [5.0, 13.0, 21.0]) {
      canvas.drawLine(Offset(x, 5), Offset(x, 23), line(1.8));
    }
    for (final y in const [14.0, 23.0]) {
      canvas.drawLine(Offset(5, y), Offset(21, y), line(1.8));
    }
    canvas
      ..drawLine(const Offset(4, 4), const Offset(22, 4), line(4))
      ..drawCircle(const Offset(13, 18.5), 3.6, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_NeckIcon old) => old.color != color;
}
