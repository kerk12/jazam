import 'package:material_ui/material_ui.dart';

import '../../core/chords.dart';
import '../theme.dart';

/// The whole song as runs of chord colour, with a playhead.
class SongStrip extends StatelessWidget {
  const SongStrip({
    super.key,
    required this.segments,
    required this.duration,
    required this.height,
    this.position,
    this.shown = 1,
    this.overhang = 0,
  });

  final List<ChordSegment> segments; // empty: only the track
  final double duration; // seconds
  final double height;
  final double? position; // seconds; null hides the playhead
  final double shown; // share of the song uncovered, from the left
  final double overhang; // how far the playhead sticks out above and below

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: RepaintBoundary(child: CustomPaint(painter: _StripPainter(this))),
      );
}

class _StripPainter extends CustomPainter {
  const _StripPainter(this.strip);
  final SongStrip strip;

  @override
  void paint(Canvas canvas, Size size) {
    double x(double seconds) => strip.duration <= 0 ? 0 : (seconds / strip.duration).clamp(0.0, 1.0) * size.width;
    final edge = size.width * strip.shown;
    canvas.drawRect(Offset.zero & size, Paint()..color = Shades.raised);
    for (final segment in strip.segments) {
      final from = x(segment.start), to = x(segment.end).clamp(0.0, edge);
      if (from >= to) continue;
      canvas.drawRect(Rect.fromLTRB(from, 0, to, size.height), Paint()
        ..color = chordInk(segment.label).fill
        ..isAntiAlias = false);
    }
    final position = strip.position;
    if (position == null || strip.duration <= 0) return;
    final head = Rect.fromLTRB(x(position) - 2, -strip.overhang, x(position) + 2, size.height + strip.overhang);
    canvas.drawRect(head.inflate(2), Paint()..color = Shades.background);
    canvas.drawRect(head, Paint()..color = Shades.text);
  }

  @override
  bool shouldRepaint(_StripPainter old) =>
      old.strip.segments != strip.segments ||
      old.strip.duration != strip.duration ||
      old.strip.position != strip.position ||
      old.strip.shown != strip.shown;
}
