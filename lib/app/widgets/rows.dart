import 'package:material_ui/material_ui.dart';

import '../../core/prepare_status.dart';
import '../theme.dart';

/// One choice of a list: a ring, a title and a line about it, and [below] for more.
class RadioRow extends StatelessWidget {
  const RadioRow({super.key, required this.title, this.detail, this.below, this.plain = false, required this.selected, required this.onTap});

  final String title;
  final String? detail;
  final Widget? below;
  final bool plain; // a title alone, on a row 54 high
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          inMutuallyExclusiveGroup: true,
          checked: selected,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: plain ? 14 : 8),
              child: _MarkedRow(
                mark: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: selected ? Shades.text : Shades.strongOutline, width: selected ? 8 : 2),
                  ),
                ),
                title: Text(title, style: archivo(18, line: plain ? 26 : 25, weight: plain ? 700 : 800)),
                detail: detail == null ? null : Text(detail!, style: archivo(15, line: 21, color: Shades.secondary)),
                below: below,
                gap: 4,
              ),
            ),
          ),
        ),
      );
}

/// One step of getting the chords, with what came of it.
class StepRow extends StatelessWidget {
  const StepRow({super.key, required this.mark, required this.title, this.detail});

  final Progress mark;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          value: switch (mark) {
            Progress.waiting => 'Not started',
            Progress.running => 'Under way',
            Progress.done => 'Done',
            Progress.skipped => 'Skipped',
            Progress.failed => 'Failed',
          },
          child: _MarkedRow(
            mark: CustomPaint(painter: _MarkPainter(mark)),
            title: Text(title,
                style: archivo(17,
                    line: 25,
                    weight: 700,
                    color: mark == Progress.waiting || mark == Progress.skipped ? Shades.secondary : Shades.text)),
            detail: detail == null ? null : Text(detail!, style: archivo(14, line: 19, color: Shades.secondary, tabular: true)),
            gap: 1,
          ),
        ),
      );
}

class _MarkedRow extends StatelessWidget {
  const _MarkedRow({required this.mark, required this.title, required this.detail, required this.gap, this.below});

  final Widget mark, title;
  final Widget? detail, below;
  final double gap;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox.square(dimension: 26, child: mark),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: gap, children: [title, ?detail, ?below]),
        ),
      ]);
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.mark);
  final Progress mark;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero), radius = size.width / 2;
    void ring(Color color, double width) => canvas.drawCircle(
        centre,
        radius - width / 2,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width);
    void line(List<Offset> points, Color color) => canvas.drawPath(
        Path()..addPolygon([for (final p in points) centre + p], false),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6);
    switch (mark) {
      case Progress.waiting:
        ring(Shades.outline, 2);
      case Progress.running:
        ring(Shades.text, 8);
      case Progress.done:
        canvas.drawCircle(centre, radius, Paint()..color = Shades.text);
        line(const [Offset(-5, 0.5), Offset(-1.5, 4), Offset(5, -3.5)], Shades.background);
      case Progress.skipped:
        ring(Shades.outline, 2);
        line(const [Offset(-5, 0), Offset(5, 0)], Shades.secondary);
      case Progress.failed:
        canvas.drawCircle(centre, radius, Paint()..color = problemColor);
        line(const [Offset(-4.5, -4.5), Offset(4.5, 4.5)], Shades.background);
        line(const [Offset(4.5, -4.5), Offset(-4.5, 4.5)], Shades.background);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.mark != mark;
}
