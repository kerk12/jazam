import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/identify.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/petal_wheel.dart';
import 'start.dart' show wheelSize;

/// What the app is doing to find out which song this is.
String listeningStatus(IdentifyProgress progress) {
  final late = progress.attempt >= schedule.length;
  return switch (progress.hearing) {
    Hearing.listening => 'Hearing the first few seconds',
    Hearing.quiet => 'It is very quiet. Waiting for sound',
    Hearing.asking when progress.attempt == 1 => 'Asking Shazam',
    Hearing.asking when progress.attempt <= schedule.length => 'Asking Shazam with a longer clip',
    Hearing.noMatch when !late => 'No match yet, still listening',
    Hearing.asking || Hearing.noMatch => 'Still listening',
    Hearing.slow => 'Shazam is slow to answer. Trying again',
    Hearing.failed => 'Shazam could not be reached. Trying again',
  };
}

/// How far each scheduled try is, 0 to 1, once [heard] seconds of audio are in.
List<double> triesDone(double heard) => [
      for (final (i, end) in schedule.indexed)
        ((heard - (i == 0 ? 0 : schedule[i - 1])) / (end - (i == 0 ? 0 : schedule[i - 1]))).clamp(0.0, 1.0),
    ];

/// Naming the song: the seconds heard so far, and the notes in the room as petals.
class ListeningScreen extends StatefulWidget {
  const ListeningScreen({super.key, required this.progress, required this.heard, required this.levels, required this.onStop});

  final IdentifyProgress progress;
  final double Function() heard; // seconds of audio so far
  final List<double> Function() levels; // how strongly each note sounds now, 0..1 by pitch class
  final VoidCallback onStop;

  @override
  State<ListeningScreen> createState() => _ListeningScreenState();
}

class _ListeningScreenState extends State<ListeningScreen> {
  late final Timer _timer;
  double _heard = 0;
  List<double> _levels = List.filled(12, 0);
  bool _still = false; // the system asks for reduced motion

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 125), (_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _look() => setState(() {
        _heard = widget.heard();
        if (_still) return;
        final now = widget.levels();
        // Up at once, down in steps: a struck note fades.
        _levels = [for (var p = 0; p < 12; p++) math.max(now[p], (now[p] + _levels[p]) / 2)];
      });

  @override
  Widget build(BuildContext context) {
    final size = wheelSize(context);
    return FillOrScroll(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 26),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
          Semantics(
            header: true,
            child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.2, child: Text('Listening', style: Styles.listening)),
          ),
          Semantics(
            liveRegion: true,
            child: Text(listeningStatus(widget.progress), key: const Key('status'), style: archivo(17, line: 24, color: Shades.secondary)),
          ),
        ]),
      ),
      Center(
        child: PetalWheel(
          size: size,
          radii: _still ? markPetals : [for (final level in _levels) shortestPetal + (longestPetal - shortestPetal) * level],
          child: MediaQuery.withNoTextScaling(
            child: MergeSemantics(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('${_heard.floor()}', style: archivo(size * 62 / 382, line: size * 56 / 382, weight: 800, width: 80, tabular: true)),
                Text(_heard.floor() == 1 ? 'second' : 'seconds', style: archivo(14, line: 18, weight: 600)),
              ]),
            ),
          ),
        ),
      ),
      const Spacer(),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 30),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ExcludeSemantics(child: _tries()),
          const SizedBox(height: 24),
          Text('Only a fingerprint of the sound is sent to name the song. The audio stays on your phone.', style: archivo(15, line: 21)),
          const SizedBox(height: 24),
          PillButton('Stop', kind: ButtonKind.outlined, onPressed: widget.onStop),
        ]),
      ),
    ]);
  }

  Widget _tries() => Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
        for (final (i, share) in triesDone(_heard).indexed)
          Expanded(
            flex: (schedule[i] - (i == 0 ? 0 : schedule[i - 1])).round(),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
              Container(
                height: 8,
                color: Shades.raised,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(widthFactor: share, heightFactor: 1, child: const ColoredBox(color: Shades.text)),
              ),
              Text(const ['1st try', '2nd try', '3rd try'][i],
                  textAlign: TextAlign.right, style: archivo(13, line: 18, color: Shades.secondary)),
            ]),
          ),
      ]);
}
