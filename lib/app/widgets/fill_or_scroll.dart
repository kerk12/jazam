import 'package:material_ui/material_ui.dart';

/// A page that fills the screen, so that a [Spacer] in [children] works, and scrolls when a
/// small screen or large system text leaves too little room. The safe area is kept clear.
class FillOrScroll extends StatelessWidget {
  const FillOrScroll({super.key, required this.children, this.crossAxisAlignment = CrossAxisAlignment.stretch});

  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: CustomScrollView(slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Column(crossAxisAlignment: crossAxisAlignment, children: children),
          ),
        ]),
      );
}
