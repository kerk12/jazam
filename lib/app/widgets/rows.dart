import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// One choice of a list: a ring, a title and a line about it.
class RadioRow extends StatelessWidget {
  const RadioRow({super.key, required this.title, this.detail, required this.selected, required this.onTap});

  final String title;
  final String? detail;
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
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: _MarkedRow(
                mark: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: selected ? Shades.text : Shades.strongOutline, width: selected ? 8 : 2),
                  ),
                ),
                title: title,
                detail: detail,
              ),
            ),
          ),
        ),
      );
}

enum StepMark { waiting, running, done, skipped }

/// One step of getting the chords, with what came of it.
class StepRow extends StatelessWidget {
  const StepRow({super.key, required this.mark, required this.title, this.detail});

  final StepMark mark;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Semantics(
          value: switch (mark) {
            StepMark.waiting => 'Not started',
            StepMark.running => 'Under way',
            StepMark.done => 'Done',
            StepMark.skipped => 'Skipped',
          },
          child: _MarkedRow(
            mark: CustomPaint(painter: _MarkPainter(mark)),
            title: title,
            detail: detail,
            dim: mark == StepMark.waiting || mark == StepMark.skipped,
          ),
        ),
      );
}

class _MarkedRow extends StatelessWidget {
  const _MarkedRow({required this.mark, required this.title, this.detail, this.dim = false});

  final Widget mark;
  final String title;
  final String? detail;
  final bool dim;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox.square(dimension: 26, child: mark),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: archivo(17, line: 25, weight: 700, color: dim ? Shades.secondary : Shades.text)),
            if (detail case final detail?)
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(detail, style: archivo(14, line: 19, color: Shades.secondary, tabular: true)),
              ),
          ]),
        ),
      ]);
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.mark);
  final StepMark mark;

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
      case StepMark.waiting:
        ring(Shades.outline, 2);
      case StepMark.running:
        ring(Shades.text, 8);
      case StepMark.done:
        canvas.drawCircle(centre, radius, Paint()..color = Shades.text);
        line(const [Offset(-5, 0.5), Offset(-1.5, 4), Offset(5, -3.5)], Shades.background);
      case StepMark.skipped:
        ring(Shades.outline, 2);
        line(const [Offset(-5, 0), Offset(5, 0)], Shades.secondary);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.mark != mark;
}
