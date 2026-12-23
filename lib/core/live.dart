/// What the live display shows at a song position, and what its controls do.
///
/// The logic of chordomatic's play-along TUI as the PoC uses it (livechords/app.py): current
/// chord, next chord and beats until it, bar and beat, the bar grid, and the keys that tell
/// the tracker where the song is.
library;

import 'chords.dart';
import 'tracker.dart';

const prevChordGrace = 1.0; // within this many seconds of a chord's start, "previous" goes one further back
const syncStep = 0.025; // seconds per press of the shift buttons
const seekStep = 1.0; // seconds per press of the -1 s / +1 s buttons

class LiveState {
  LiveState({
    required this.position,
    required this.beat,
    required this.segment,
    required this.label,
    required this.nextLabel,
    required this.beatsToNext,
  });

  final double position;
  final int beat; // index of the beat being played, -1 before the first
  final int segment;
  final String label;
  final String? nextLabel;
  final int beatsToNext;
}

class LiveModel {
  LiveModel(this.analysis, this.player, {this.beatsPerBar = 4, this.notes = const ('', ''), bool extended = false}) {
    _useChords(extended);
  }

  final Analysis analysis;
  final LivePlayer player;
  final int beatsPerBar;

  /// What to call the first and the second chord set (written / sounding).
  final (String, String) notes;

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

  bool get hasSecondSet => analysis.extendedSegments?.isNotEmpty ?? false;

  String get note => extended && hasSecondSet ? notes.$2 : notes.$1;

  String get subtitle => '${analysis.key} \u{b7} ${analysis.tempo.toStringAsFixed(0)} BPM${note.isEmpty ? '' : ' \u{b7} $note'}';

  /// Index of the beat containing [position], or -1 before the first beat.
  int beatAt(double position) => searchSortedRight(analysis.beats, position) - 1;

  int segmentAt(double position) {
    final k = searchSortedRight(_starts, position) - 1;
    return k < 0 ? 0 : k;
  }

  LiveState get state {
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

  void prevChord() {
    final position = player.position;
    var k = segmentAt(position);
    if (position - _starts[k] < prevChordGrace && k > 0) k--;
    player.seek(_starts[k]);
  }

  void nextChord() {
    final k = searchSortedRight(_starts, player.position + 0.05);
    if (k < _starts.length) player.seek(_starts[k]);
  }

  void toggleExtended() => _useChords(!extended);

  void nudge(double delta) =>
      player.latencyOffset = ((player.latencyOffset + delta) * 1000).roundToDouble() / 1000;
}
