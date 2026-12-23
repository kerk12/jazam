import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/chords.dart';
import '../theme.dart';

const _box = 350.0, _centre = 175.0, _inner = 64.0, _gap = 2.2;
const shortestPetal = 70.0, longestPetal = 172.0, _shortPetal = 126.0;

/// The mark: one petal per pitch class, C at the top, the natural notes longer.
const markPetals = [
  longestPetal, _shortPetal, longestPetal, _shortPetal, longestPetal, longestPetal, //
  _shortPetal, longestPetal, _shortPetal, longestPetal, _shortPetal, longestPetal,
];

/// The outline of petal [pitch] reaching [radius], in a box of 350 units.
Path petalPath(int pitch, double radius) {
  final from = (pitch * 30 - 105) * math.pi / 180, to = from + math.pi / 6;
  Rect circle(double r) => Rect.fromCircle(center: const Offset(_centre, _centre), radius: r);
  // The gap is as wide at the rim as it is in the middle.
  final outer = _gap / radius, inner = _gap / _inner;
  return Path()
    ..arcTo(circle(radius), from + outer, math.pi / 6 - 2 * outer, true)
    ..arcTo(circle(_inner), to - inner, 2 * inner - math.pi / 6, false)
    ..close();
}

/// Twelve petals around a hole of 128 parts in 350.
class PetalWheel extends StatelessWidget {
  const PetalWheel({super.key, required this.size, this.radii = markPetals, this.named = false, this.color, this.child});

  final double size;
  final List<double> radii; // in the 350 unit box, by pitch class
  final bool named; // writes the natural notes on their petals
  final Color? color; // for all petals; without it each has its note's
  final Widget? child; // in the middle

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _WheelPainter(radii, named, color),
          child: Center(
            child: SizedBox.square(dimension: size * 2 * _inner / _box, child: child),
          ),
        ),
      );
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter(this.radii, this.named, this.color);
  final List<double> radii;
  final bool named;
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / _box);
    for (var pitch = 0; pitch < 12; pitch++) {
      canvas.drawPath(petalPath(pitch, radii[pitch]), Paint()..color = color ?? majorColors[pitch]);
      if (!named || pitches[pitch].length > 1) continue;
      final angle = (pitch * 30 - 90) * math.pi / 180;
      final text = TextPainter(
        text: TextSpan(text: pitches[pitch], style: archivo(20, line: 14, weight: 800, color: Shades.background)),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(_centre + 150 * math.cos(angle), _centre + 150 * math.sin(angle)) - text.size.center(Offset.zero));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_WheelPainter old) => old.radii != radii || old.named != named || old.color != color;
}
