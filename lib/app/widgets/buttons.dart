import 'package:material_ui/material_ui.dart';

import '../theme.dart';

enum ButtonKind {
  primary(Shades.text, Shades.background, null),
  outlined(Colors.transparent, Shades.text, Shades.outline),
  outlinedRaised(Colors.transparent, Shades.text, Shades.strongOutline),
  raised(Shades.outline, Shades.text, null); // on a raised surface

  const ButtonKind(this.fill, this.letters, this.line);
  final Color fill, letters;
  final Color? line;
}

/// A pill-shaped button. It grows when large system text needs more than [height].
class PillButton extends StatelessWidget {
  const PillButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.kind = ButtonKind.primary,
    this.height = 56,
    this.fontSize = 17,
    this.padding = 20,
    this.spoken,
  });

  final String label;
  final VoidCallback? onPressed;
  final ButtonKind kind;
  final double height, fontSize, padding;

  /// What a screen reader says, when the label alone is not clear.
  final String? spoken;

  @override
  Widget build(BuildContext context) {
    final line = kind.line;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: kind.fill,
        foregroundColor: kind.letters,
        textStyle: archivo(fontSize, weight: 700),
        minimumSize: Size(0, height),
        padding: EdgeInsets.symmetric(horizontal: padding, vertical: 4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(height / 2)),
        side: line == null ? null : BorderSide(color: line, width: 2),
      ),
      child: Text(label, semanticsLabel: spoken, textAlign: TextAlign.center),
    );
  }
}

/// The arrow at the top left.
class JazamBackButton extends StatelessWidget {
  const JazamBackButton({super.key, required this.onPressed, this.color = Shades.text});

  final VoidCallback onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Back',
        child: InkResponse(
          onTap: onPressed,
          radius: 22,
          child: SizedBox.square(dimension: 44, child: Center(child: CustomPaint(size: const Size.square(24), painter: _Arrow(color)))),
        ),
      );
}

class _Arrow extends CustomPainter {
  const _Arrow(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
      Path()
        ..moveTo(15, 4)
        ..lineTo(7, 12)
        ..lineTo(15, 20),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5);

  @override
  bool shouldRepaint(_Arrow old) => old.color != color;
}

/// A few choices side by side, one of them on.
class SegmentedSwitch extends StatelessWidget {
  const SegmentedSwitch({super.key, required this.labels, required this.selected, required this.onSelected, this.fontSize = 14, this.flex});

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final double fontSize;
  final List<int>? flex; // how the width is shared; evenly without it

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: Shades.raised, borderRadius: BorderRadius.circular(25)),
        child: Row(children: [
          for (final (i, label) in labels.indexed)
            Expanded(
              flex: flex?[i] ?? 1,
              child: Semantics(
                selected: i == selected,
                inMutuallyExclusiveGroup: true,
                child: TextButton(
                  onPressed: () => onSelected(i),
                  style: TextButton.styleFrom(
                    backgroundColor: i == selected ? Shades.text : Colors.transparent,
                    foregroundColor: i == selected ? Shades.background : Shades.text,
                    textStyle: archivo(fontSize, weight: 700),
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.standard,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
                  ),
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
        ]),
      );
}
