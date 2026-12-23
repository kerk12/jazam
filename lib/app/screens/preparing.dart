import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/chords.dart';
import '../../core/prepare_status.dart';
import '../../core/recordings.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/rows.dart';
import '../widgets/song_strip.dart';

typedef PrepareStep = ({Progress state, String title, String? detail});

/// What came of looking for a chord sheet; null when nobody was asked.
PrepareStep? _sheetStep(PrepareStatus status) {
  final step = status.sheetStep, sheet = status.sheet;
  if (step == null) return null;
  return (
    state: step,
    title: switch (step) {
      Progress.done => 'Chord sheet found',
      Progress.skipped => 'No chord sheet found',
      _ => 'Looking for a chord sheet',
    },
    detail: step == Progress.skipped
        ? 'The chords come from the recording'
        : [
            ?status.sheetFrom,
            if (sheet != null && sheet.credit.isNotEmpty) sheet.credit,
            if (sheet != null && sheet.capo > 0) 'capo ${sheet.capo}',
          ].join(', '),
  );
}

/// How far a song came whose recording could not be had. [foundAfter] is null when the user
/// named it, [message] what went wrong.
List<PrepareStep> failedSteps(PrepareStatus status, {int? foundAfter, required String message, required bool found}) => [
      if (foundAfter != null)
        (state: Progress.done, title: 'Song recognised', detail: 'After $foundAfter second${foundAfter == 1 ? '' : 's'}'),
      if (status.sheetStep == Progress.done || status.sheetStep == Progress.skipped) ?_sheetStep(status),
      (state: Progress.failed, title: found ? 'Recording not downloaded' : 'No recording found', detail: message),
    ];

/// The steps in the order the screen lists them, in words.
///
/// [joining] is false when nothing was heard yet: the song starts once the chords are there.
/// With [retention] the recording's step says when it is deleted.
List<PrepareStep> prepareSteps(PrepareStatus status, {bool joining = true, Retention? retention}) {
  final kept = switch (retention) {
    null => null,
    Retention.song => 'deleted when you leave the song',
    Retention.day => 'deleted after 1 day',
    Retention.week => 'deleted after 1 week',
    Retention.month => 'deleted after 1 month',
  };
  final from = status.recordingFrom, share = status.downloaded, timeline = status.timeline;
  final sheetStep = status.sheetStep;
  // Until a lookup comes back empty, a sheet is what the chords will come from.
  final placing = sheetStep != null && sheetStep != Progress.skipped;
  return [
    (
      state: status.recording,
      title: switch (status.recording) {
        Progress.done => from == null ? 'Recording ready' : 'Recording downloaded',
        _ => from == null ? 'Finding a recording' : 'Downloading the recording',
      },
      detail: switch (from) {
        null => status.recording == Progress.done ? 'From your phone' : null,
        _ when status.recording == Progress.done && kept != null => 'From $from, $kept',
        _ when status.recording == Progress.done || share == null => 'From $from',
        _ => 'From $from, ${(100 * share).floor()}%',
      },
    ),
    ?_sheetStep(status),
    (
      state: status.beats,
      title: status.beats == Progress.done ? 'Beats and key found' : 'Finding the beats and the key',
      detail: timeline == null ? null : '${timeline.tempo.round()} BPM, ${timeline.key}',
    ),
    (
      state: status.chords,
      title: switch (status.chords) {
        Progress.done => placing ? 'Chords placed' : 'Chords worked out',
        _ => placing ? 'Placing the chords' : 'Working out the chords',
      },
      detail: placing ? 'Matching the sheet to every beat' : 'Listening to every beat of the recording',
    ),
    (
      state: status.chords == Progress.done ? Progress.running : Progress.waiting,
      title: joining ? 'Join the song' : 'Listen for the song',
      detail: joining ? 'You come in wherever it is by then' : 'Play it near your phone',
    ),
  ];
}

/// Where the song in the room is, in words.
String songIsAt(double position, double? duration) =>
    duration != null && position > duration ? 'The song has ended' : 'The song is at ${fmtTime(position.floorToDouble())}';

/// Between naming the song and playing along: the title, the song filling with colour, the steps.
class PreparingScreen extends StatefulWidget {
  const PreparingScreen({
    super.key,
    required this.title,
    required this.artist,
    required this.status,
    required this.position,
    required this.onCancel,
    this.foundAfter,
    this.retention,
  });

  final String title, artist;
  final PrepareStatus status;
  final double? Function() position; // of the song in the room, seconds; null when it was not heard
  final VoidCallback onCancel;
  final int? foundAfter; // seconds it took to name the song
  final Retention? retention; // how long the recording is kept

  @override
  State<PreparingScreen> createState() => _PreparingScreenState();
}

class _PreparingScreenState extends State<PreparingScreen> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status, duration = status.duration, after = widget.foundAfter;
    final position = widget.position();
    final shown = status.chords == Progress.done ? 1.0 : (status.timeline != null ? 0.6 : 0.0);
    return FillOrScroll(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 26),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (after != null)
            Text('Found after $after second${after == 1 ? '' : 's'}', style: archivo(15, line: 20, weight: 600, color: Shades.secondary)),
          const SizedBox(height: 10),
          Semantics(header: true, child: _Title(widget.title)),
          const SizedBox(height: 12),
          Text(widget.artist, maxLines: 2, overflow: TextOverflow.ellipsis, style: archivo(20, line: 26, weight: 600)),
        ]),
      ),
      ExcludeSemantics(
        child: TweenAnimationBuilder(
          tween: Tween<double>(end: shown),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 1200),
          curve: Curves.easeOut,
          builder: (context, shown, _) => SongStrip(
            segments: status.segments,
            duration: duration ?? 0,
            height: 104,
            position: position,
            shown: shown,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 26),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(position == null ? '' : songIsAt(position, duration), style: archivo(14, line: 18, tabular: true)),
          if (duration != null) Text(fmtTime(duration), style: archivo(14, line: 18, tabular: true, color: Shades.secondary)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 13, children: [
          for (final step in prepareSteps(status, joining: position != null, retention: widget.retention)) StepRow(mark: step.state, title: step.title, detail: step.detail),
        ]),
      ),
      const Spacer(),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 30),
        child: PillButton('Cancel', kind: ButtonKind.outlined, height: 52, onPressed: widget.onCancel),
      ),
    ]);
  }
}

/// The song title at 84 pixels, smaller when it would take more than three lines or a word
/// would not fit on one.
class _Title extends StatelessWidget {
  const _Title(this.title);
  final String title;

  static TextStyle _style(double size) => archivo(size, line: size * 74 / 84, weight: 800, width: 78, spacing: -0.02).copyWith(wordSpacing: 0.06 * size);

  bool _fits(double size, double wide) {
    final painter = TextPainter(textDirection: TextDirection.ltr, text: TextSpan(text: title, style: _style(size)));
    painter.layout(maxWidth: wide);
    final fits = painter.computeLineMetrics().length <= 3 && painter.minIntrinsicWidth <= wide;
    painter.dispose();
    return fits;
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width - 48;
    var size = 84.0;
    while (size > 30 && !_fits(size, wide)) {
      size -= 2;
    }
    return Text(title, style: _style(size), maxLines: 3, overflow: TextOverflow.ellipsis, textScaler: TextScaler.noScaling);
  }
}
