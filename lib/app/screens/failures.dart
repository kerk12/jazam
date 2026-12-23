import 'package:material_ui/material_ui.dart';

import '../../core/failure.dart';
import '../../core/prepare_status.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/petal_wheel.dart';
import '../widgets/rows.dart';
import 'preparing.dart' show failedSteps;

typedef _Action = (String, VoidCallback);

/// Why there are no chords, and what to do about it.
class FailureScreen extends StatelessWidget {
  const FailureScreen({
    super.key,
    required this.failure,
    required this.links,
    required this.onMicrophone,
    required this.onAgain,
    required this.onAnother,
    required this.onPick,
    this.title = '',
    this.artist = '',
    this.status = const PrepareStatus(),
    this.foundAfter,
  });

  final Failure failure;
  final bool links; // whether the app can use links to songs, or only files
  final VoidCallback onMicrophone, onAgain, onAnother, onPick;

  // The song, when it has a name, and how far it came.
  final String title, artist;
  final PrepareStatus status;
  final int? foundAfter;

  @override
  Widget build(BuildContext context) {
    final pick = (links ? 'Start from a link or a file' : 'Start from a file', onPick);
    return switch (failure.trouble) {
      Trouble.microphone => _page(
          context,
          wheel: const _Wheel(size: 610, left: -60, top: -190, child: PetalWheel(size: 610)),
          title: 'Let Jazam hear the room',
          body: 'The microphone names the song and keeps the chords in time. '
              'The audio never leaves your phone, only a fingerprint of it.',
          actions: [
            ('Turn on the microphone', onMicrophone),
            (links ? 'Start from a link instead' : 'Start from a file instead', onPick),
          ],
        ),
      Trouble.noMatch => _page(
          context,
          title: failure.silent ? 'Nothing to hear' : 'No match for this one',
          body: failure.silent
              ? 'Jazam listened for ${failure.seconds} seconds and heard almost nothing. '
                  'Turn the music up, or move closer to the speaker.'
              : 'Jazam listened for ${failure.seconds} seconds. Moving closer to the speaker helps. '
                  'Live versions and covers often have no match.',
          actions: [('Listen again', onAgain), pick],
        ),
      Trouble.recording => _recording(),
      Trouble.offline => _page(
          context,
          title: 'No connection',
          body: '${failure.message} could not be reached. Check that your phone is online.',
          actions: [('Try again', onAgain), pick],
        ),
      Trouble.audio => _page(
          context,
          title: 'Something went wrong',
          body: 'Your phone cannot read this recording. Another one may work.',
          actions: [if (_another) ('Find another upload', onAnother), pick],
        ),
      Trouble.other => _page(
          context,
          title: 'Something went wrong',
          body: failure.message.isEmpty ? 'Jazam could not get the chords this time.' : failure.message,
          actions: [('Try again', onAgain), pick],
        ),
    };
  }

  bool get _another => links && title.isNotEmpty;

  /// The wheel at the top, and at the bottom what happened. Large text covers the wheel.
  Widget _page(BuildContext context, {Widget wheel = _grey, required String title, required String body, required List<_Action> actions}) =>
      Stack(children: [
        Positioned.fill(child: ExcludeSemantics(child: wheel)),
        FillOrScroll(children: [
          const Spacer(),
          ColoredBox(
            color: Shades.background,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 30),
              child: _words(title, archivo(54, line: 51, weight: 800, width: 80, spacing: -0.015).copyWith(wordSpacing: 4.3), 16, body, 28, actions),
            ),
          ),
        ]),
      ]);

  static const _grey = _Wheel(
    size: 490,
    left: -50,
    top: 14,
    child: PetalWheel(size: 490, radii: [92, 80, 98, 76, 88, 84, 78, 96, 82, 90, 76, 86], color: Color(0xFF3A3F4D)),
  );

  Widget _recording() {
    final sheet = status.sheetStep == Progress.done;
    return FillOrScroll(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
          if (title.isNotEmpty) Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: archivo(20, line: 26, weight: 800)),
          if (artist.isNotEmpty)
            Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(17, line: 23, color: Shades.secondary)),
        ]),
      ),
      const SizedBox(height: 24),
      const SizedBox(height: 104, child: CustomPaint(painter: _GreyStrip())),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
          for (final step in failedSteps(status, foundAfter: foundAfter, message: failure.message, found: failure.another))
            StepRow(mark: step.state, title: step.title, detail: step.detail),
        ]),
      ),
      const Spacer(),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 30),
        child: _words(
          'The chords need a recording',
          archivo(46, line: 45, weight: 800, width: 80, spacing: -0.015).copyWith(wordSpacing: 3.7),
          14,
          'Jazam uses it to ${sheet ? 'time the sheet' : 'work out the chords'} and follow the room.'
          '${failure.another && _another ? ' Another upload of the song usually works.' : ''}',
          24,
          [
            if (failure.another && _another) ('Find another upload', onAnother),
            (links ? 'Use my own link or file' : 'Use my own file', onPick),
          ],
        ),
      ),
    ]);
  }

  Widget _words(String title, TextStyle large, double gap, String body, double space, List<_Action> actions) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, liveRegion: true, child: Text(title, style: large)),
        SizedBox(height: gap),
        Text(body, style: archivo(17, line: 25, color: Shades.body)),
        SizedBox(height: space),
        for (final (i, (label, action)) in actions.indexed) ...[
          if (i > 0) const SizedBox(height: 10),
          PillButton(label, kind: i == 0 ? ButtonKind.primary : ButtonKind.outlined, onPressed: action),
        ],
      ]);
}

/// A wheel placed as on an artboard of 390 by 844, larger or smaller with the screen.
class _Wheel extends StatelessWidget {
  const _Wheel({required this.size, required this.left, required this.top, required this.child});
  final double size, left, top;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final scale = box.maxHeight / 844;
        return ClipRect(
          child: Stack(children: [
            Positioned(
              left: box.maxWidth / 2 + (left - 195) * scale,
              top: top * scale,
              width: size * scale,
              height: size * scale,
              child: FittedBox(child: child),
            ),
          ]),
        );
      });
}

/// A song without its colours.
class _GreyStrip extends CustomPainter {
  const _GreyStrip();
  static const _parts = [(8, 0xFF3A3F4D), (8, 0xFF2B2F3B), (4, 0xFF454B5A), (4, 0xFF333744)];

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 240; // ten times 24
    var x = 0.0;
    for (var i = 0; i < 40; i++) {
      final (wide, color) = _parts[i % 4];
      canvas.drawRect(Rect.fromLTRB(x, 0, x + wide * unit, size.height), Paint()
        ..color = Color(color)
        ..isAntiAlias = false);
      x += wide * unit;
    }
  }

  @override
  bool shouldRepaint(_GreyStrip old) => false;
}
