import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/petal_wheel.dart';

/// How wide the wheel is drawn: nearly the whole screen, less when the screen is short.
double wheelSize(BuildContext context) {
  final screen = MediaQuery.sizeOf(context);
  return math.min(screen.width - 8, screen.height * 0.4526).clamp(200.0, 480.0);
}

/// The start: one thing to do.
class StartScreen extends StatelessWidget {
  const StartScreen({super.key, required this.onListen, required this.onPick, this.links = true, this.error});

  final VoidCallback onListen, onPick;
  final bool links; // whether the app can use links to songs
  final String? error; // why the last run ended, until each failure has its own screen

  @override
  Widget build(BuildContext context) {
    final size = wheelSize(context), disc = size * 128 / 382;
    final error = this.error;
    return FillOrScroll(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Semantics(header: true, child: Text('Jazam', style: Styles.wordmark)),
      ),
      const Spacer(),
      Center(
        child: Semantics(
          button: true,
          label: 'Listen to the room',
          onTap: onListen,
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onListen,
            child: PetalWheel(
              size: size,
              named: true,
              child: Center(
                child: Container(
                  width: disc,
                  height: disc,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: Shades.text, shape: BoxShape.circle),
                  child: Text('Listen',
                      textScaler: TextScaler.noScaling,
                      style: archivo(disc * 27 / 128, weight: 800, spacing: -0.01, color: Shades.background)),
                ),
              ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
        child: Column(spacing: 16, children: [
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(error, key: const Key('error'), textAlign: TextAlign.center, style: archivo(17, line: 25, weight: 700)),
            ),
          Text('Play a song near your phone. Get its chords, in time with the music.',
              textAlign: TextAlign.center, style: archivo(19, line: 27)),
        ]),
      ),
      const Spacer(),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
        child: PillButton(links ? 'Start from a link or a file' : 'Start from a file',
            kind: ButtonKind.outlined, onPressed: onPick),
      ),
    ]);
  }
}
