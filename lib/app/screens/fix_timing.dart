import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/chords.dart';
import '../../core/live.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chord_text.dart';

/// When the song was last heard, and how sure that was.
String lastHeardText(double? since, {bool? strong}) {
  if (since == null) return 'Not heard yet';
  final seconds = math.max(0, since.floor()), minutes = seconds ~/ 60;
  final ago = switch (seconds) {
    0 => 'just now',
    1 => '1 second ago',
    < 60 => '$seconds seconds ago',
    < 120 => '1 minute ago',
    _ => '$minutes minutes ago',
  };
  return 'Last heard $ago${strong == null ? '' : ', a ${strong ? 'strong' : 'weak'} match'}';
}

/// A shift in seconds as the screen writes it: "+50 ms".
String shiftText(double seconds) {
  final ms = (seconds * 1000).round();
  return '${ms > 0 ? '+' : ms < 0 ? '\u{2212}' : ''}${ms.abs()} ms';
}

/// Telling the app by hand where the song is. The chords stay in view at the top.
class FixTiming extends StatelessWidget {
  const FixTiming({
    super.key,
    required this.model,
    required this.title,
    required this.heard,
    required this.onAct,
    required this.onDone,
  });

  final LiveModel model;
  final String title, heard;
  final void Function(VoidCallback action) onAct; // does it and redraws
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final state = model.state;
    final top = math.min(270.0, MediaQuery.sizeOf(context).height * 0.32);
    return Material(
      color: Shades.background,
      child: Stack(children: [
        Positioned(left: 0, right: 0, top: 0, height: top, child: _now(context, state, top)),
        Positioned.fill(
          top: top - 24,
          child: Container(
            padding: EdgeInsets.fromLTRB(20, 26, 20, math.max(30, MediaQuery.paddingOf(context).bottom + 12)),
            decoration: const BoxDecoration(color: Shades.raised, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: SingleChildScrollView(child: _controls(state))),
              const SizedBox(height: 16),
              PillButton('Done', onPressed: onDone),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _now(BuildContext context, LiveState state, double height) {
    final now = chordInk(state.label), next = state.nextLabel, inset = MediaQuery.paddingOf(context).top;
    final room = height - 46 - (inset + 18 + 20 + 16);
    return LayoutBuilder(builder: (context, box) {
      final aside = next == null ? 0.0 : box.maxWidth * 160 / 390;
      ChordText fit(String label, double wide, double high) {
        final (size, width) = fitChord(label, wide: wide, high: math.max(20, high));
        return ChordText(label, size: size, width: width);
      }

      return ColoredBox(
        color: now.fill,
        child: DefaultTextStyle.merge(
          style: TextStyle(color: now.letters),
          child: Stack(children: [
            Positioned(
              left: 20,
              right: 20,
              top: inset + 18,
              child: Row(spacing: 16, children: [
                Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(15, line: 20, weight: 700))),
                Text(model.sectionAt(state.position), style: archivo(15, line: 20, weight: 700)),
              ]),
            ),
            Positioned(left: 18, bottom: 46, child: fit(shownChord(state.label), box.maxWidth - aside - 36, room)),
            if (next != null)
              Positioned(
                right: 0,
                top: inset + 54,
                bottom: 0,
                width: aside,
                child: Container(
                  color: chordInk(next).fill,
                  padding: const EdgeInsets.only(left: 18, top: 24),
                  alignment: Alignment.topLeft,
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: chordInk(next).letters),
                    child: fit(shownChord(next), aside - 34, math.min(73, room - 12)),
                  ),
                ),
              ),
          ]),
        ),
      );
    });
  }

  Widget _controls(LiveState state) {
    final next = model.nextTarget;
    Widget heading(String text) => Semantics(header: true, child: Text(text, style: archivo(15, line: 20, weight: 700)));
    Widget stepper(String minus, String plus, String minusSpoken, String plusSpoken, String value, ValueChanged<int> onStep) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final (label, spoken, way) in [(minus, minusSpoken, -1), (plus, plusSpoken, 1)]) ...[
              if (way == 1) Text(value, style: archivo(30, line: 34, weight: 800, width: 85, tabular: true)),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 92),
                child: PillButton(label,
                    spoken: spoken, kind: ButtonKind.raised, height: 52, fontSize: 16, padding: 12, onPressed: () => onAct(() => onStep(way))),
              ),
            ],
          ],
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Fix the timing', style: archivo(34, line: 38, weight: 800, width: 90))),
      const SizedBox(height: 4),
      Text(heard, style: archivo(15, line: 21, color: Shades.body)),
      const SizedBox(height: 22),
      heading('Tap when this chord starts'),
      const SizedBox(height: 10),
      Row(spacing: 4, children: [
        Expanded(child: _ChordButton(state.known ? 'Previous' : 'First', model.segments[model.prevTarget].label, () => onAct(model.prevChord))),
        Expanded(child: next == null ? const SizedBox() : _ChordButton('Next', model.segments[next].label, () => onAct(model.nextChord))),
      ]),
      const SizedBox(height: 22),
      heading('Where the song is'),
      const SizedBox(height: 10),
      stepper('\u{2212} 1 s', '+ 1 s', 'Back one second', 'Forward one second', fmtTime(state.position.floorToDouble()),
          (way) => model.seek(way * seekStep)),
      const SizedBox(height: 22),
      heading('Show chords later or sooner'),
      const SizedBox(height: 2),
      Text('For speakers that lag behind, like Bluetooth.', style: archivo(14, line: 19, color: Shades.body)),
      const SizedBox(height: 10),
      stepper('\u{2212} 25 ms', '+ 25 ms', 'Shift by minus 25 milliseconds', 'Shift by plus 25 milliseconds',
          shiftText(model.player.latencyOffset), (way) => model.nudge(way * syncStep)),
    ]);
  }
}

/// A chord to tap on the moment it starts.
class _ChordButton extends StatelessWidget {
  const _ChordButton(this.which, this.label, this.onTap);
  final String which, label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = chordInk(label), text = shownChord(label);
    final width = text.length == 1 ? 85.0 : (text.length > 2 ? 62.0 : 75.0);
    return Semantics(
      button: true,
      label: '$which chord, $text. Tap when it starts',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: ink.fill,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 96,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: ink.letters),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisAlignment: MainAxisAlignment.spaceBetween, spacing: 6, children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => Align(
                      alignment: Alignment.bottomLeft,
                      heightFactor: 1,
                      child: ChordText(text, size: math.min(68, fitWidth(text, box.maxWidth, width: width)), width: width),
                    ),
                  ),
                ),
                Text(which, textScaler: TextScaler.noScaling, style: archivo(14, weight: 700)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
