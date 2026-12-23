/// What the live display shows at a song position, and what its controls do.
///
/// The logic of chordomatic's play-along TUI as the PoC uses it (livechords/app.py): current
/// chord, next chord and beats until it, bar and beat, the bars, and the controls that tell the
/// tracker where the song is.
library;

import 'dart:math' as math;

import 'align.dart' show uncovered;
import 'chords.dart';
import 'tracker.dart';

const prevChordGrace = 1.0; // within this many seconds of a chord's start, "previous" goes one further back
const syncStep = 0.025; // seconds per press of the shift buttons
const seekStep = 1.0; // seconds per press of the -1 s / +1 s buttons

/// A part of the song on the chart: whole bars, from bar [first].
typedef ChartSection = ({String name, double start, int first, int bars});

/// Beats in a row with the same chord, within one bar.
typedef BarPart = ({String label, int beats});

class LiveState {
  LiveState({
    required this.position,
    required this.beat,
    required this.segment,
    required this.label,
    required this.nextLabel,
    required this.beatsToNext,
    this.known = true,
  });

  final double position;
  final int beat; // index of the beat being played, -1 before the first
  final int segment;
  final String label;
  final String? nextLabel;
  final int beatsToNext;
  final bool known; // false: this is how the song begins, not where it is
}

class LiveModel {
  LiveModel(
    this.analysis,
    this.player, {
    this.beatsPerBar = 4,
    this.capo = 0,
    this.sections = const [],
    bool extended = false,
  }) {
    _useChords(extended);
  }

  final Analysis analysis;
  final LivePlayer player;
  final int beatsPerBar;
  final int capo; // of the sheet, 0 for none
  final List<(double, String)> sections; // start time and name, in order; empty without a sheet

  bool extended = false;
  late List<String> labels; // one per beat
  late List<ChordSegment> segments;
  late List<double> _starts;

  void _useChords(bool value) {
    extended = value;
    labels = beatLabels(analysis, value);
    segments = analysis.chords(value);
    _starts = [for (final s in segments) s.start];
  }

  /// The [count] chords that sound longest, in the order the song brings them.
  List<String> mainChords({bool extended = false, int count = 4}) {
    final lasting = <String, double>{};
    for (final segment in analysis.chords(extended)) {
      if (segment.label == noChord) continue;
      lasting[segment.label] = (lasting[segment.label] ?? 0) + segment.end - segment.start;
    }
    final longest = (lasting.keys.toList()..sort((a, b) => lasting[b]!.compareTo(lasting[a]!))).take(count).toSet();
    return lasting.keys.where(longest.contains).toList();
  }

  bool get hasSecondSet => analysis.extendedSegments?.isNotEmpty ?? false;

  /// How many bars the song has; the last may be short.
  int get bars => (labels.length / beatsPerBar).ceil();

  /// The bar a beat is in, from 0. The time before the first beat counts as the first bar.
  int barOf(int beat) => beat < 0 ? 0 : beat ~/ beatsPerBar;

  /// The chords of a bar, with how long each lasts.
  List<BarPart> barParts(int bar) {
    final parts = <BarPart>[];
    for (var i = bar * beatsPerBar; i < (bar + 1) * beatsPerBar && i < labels.length; i++) {
      final label = labels[i];
      if (parts.isNotEmpty && parts.last.label == label) {
        parts.last = (label: label, beats: parts.last.beats + 1);
      } else {
        parts.add((label: label, beats: 1));
      }
    }
    return parts;
  }

  /// Whether a bar starts with another chord than the one before it ended with.
  bool startsNew(int bar) {
    final beat = bar * beatsPerBar;
    return beat == 0 || labels[beat] != labels[beat - 1];
  }

  /// The name of the part of the song at [position].
  String sectionAt(double position) {
    if (sections.isEmpty) return 'Whole song';
    var name = sections.first.$2;
    for (final (start, next) in sections) {
      if (start > position + 1e-3) break;
      name = next;
    }
    return _sectionName(name);
  }

  static String _sectionName(String name) => name == uncovered
      ? 'No chords'
      : name.replaceFirst(RegExp(r'^block (?=\d+$)'), 'Part '); // a section without a name

  double barStart(int bar) => analysis.beats[bar * beatsPerBar];

  /// The song as sections of whole bars. A section begins at the bar nearest to where it is
  /// heard; one that gets no bar that way is left out.
  late final List<ChartSection> chart = () {
    final starts = <int, String>{0: 'Whole song'}; // first bar -> name, in order
    for (final (at, name) in sections) {
      final beat = math.max(0, beatAt(at + 1e-3));
      starts[math.min((beat / beatsPerBar).round(), bars - 1)] = _sectionName(name);
    }
    final firsts = starts.keys.toList();
    return [
      for (final (i, first) in firsts.indexed)
        (
          name: starts[first]!,
          start: first == 0 ? 0.0 : barStart(first),
          first: first,
          bars: (i + 1 < firsts.length ? firsts[i + 1] : bars) - first,
        ),
    ];
  }();

  /// Key and tempo of the recording.
  String get about => '${analysis.key} \u{b7} ${analysis.tempo.toStringAsFixed(0)} BPM';

  /// Index of the beat containing [position], or -1 before the first beat.
  int beatAt(double position) => searchSortedRight(analysis.beats, position) - 1;

  int segmentAt(double position) {
    final k = searchSortedRight(_starts, position) - 1;
    return k < 0 ? 0 : k;
  }

  /// The first chord of the song.
  int get _opening => math.max(0, segments.indexWhere((segment) => segment.label != noChord));

  LiveState get state {
    if (!player.known) {
      final first = _opening;
      return LiveState(
        position: 0,
        beat: -1,
        segment: first,
        label: segments[first].label,
        nextLabel: segments.elementAtOrNull(first + 1)?.label,
        beatsToNext: 0,
        known: false,
      );
    }
    final position = player.position;
    final beat = beatAt(position), segment = segmentAt(position);
    final next = segment + 1 < segments.length ? segments[segment + 1] : null;
    return LiveState(
      position: position,
      beat: beat,
      segment: segment,
      label: segments[segment].label,
      nextLabel: next?.label,
      beatsToNext: next == null ? 0 : beatAt(next.start + 1e-3) - beat,
    );
  }

  // The controls. Seeking does not move any audio: it tells the tracker where the song is.

  void seek(double delta) => player.seek(player.position + delta);

  void seekToBeat(int beat) => player.seek(analysis.beats[beat]);

  void seekToBar(int bar) => seekToBeat(bar * beatsPerBar);

  /// The segment [prevChord] goes to: the first chord while the position is not known, else this one, or the one before when this one has only begun.
  int get prevTarget {
    if (!player.known) return _opening;
    final position = player.position;
    final k = segmentAt(position);
    return position - _starts[k] < prevChordGrace && k > 0 ? k - 1 : k;
  }

  /// The segment [nextChord] goes to; null in the last one.
  int? get nextTarget {
    if (!player.known) return _opening + 1 < _starts.length ? _opening + 1 : null;
    final k = searchSortedRight(_starts, player.position + 0.05);
    return k < _starts.length ? k : null;
  }

  void prevChord() => player.seek(_starts[prevTarget]);

  void nextChord() {
    final k = nextTarget;
    if (k != null) player.seek(_starts[k]);
  }

  /// Shows the second chord set (sounding pitch) or the first (as written).
  void showExtended(bool value) => _useChords(value);

  void nudge(double delta) =>
      player.latencyOffset = ((player.latencyOffset + delta) * 1000).roundToDouble() / 1000;
}
