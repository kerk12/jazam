// The display model on a fake clock: what the PoC's tests/test_app.py checks of its TUI.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/tracker.dart';

const written = ['G', 'Em', 'Cadd9', 'D/F#', 'G', 'Em', 'Cadd9', 'D/F#']; // 2 s each
const sounding = ['A', 'F#m', 'Dadd9', 'E/Ab', 'A', 'F#m', 'Dadd9', 'E/Ab'];

class FakeClock {
  double now = 0.0;
  double call() => now;
}

(LiveModel, SyncTracker, FakeClock) makeModel() {
  List<ChordSegment> segments(List<String> labels) =>
      [for (var i = 0; i < labels.length; i++) ChordSegment(i * 2.0, (i + 1) * 2.0, labels[i])];
  final analysis = Analysis(
    duration: 16.0,
    tempo: 120.0,
    key: 'A major',
    beats: Float64List.fromList([for (var i = 0; i < 32; i++) i * 0.5]),
    segments: segments(written),
    engine: 'sheet',
    extendedSegments: segments(sounding),
  );
  final clock = FakeClock();
  final tracker = SyncTracker(clock: clock.call);
  final model = LiveModel(analysis, LivePlayer(tracker, analysis.duration), capo: 2);
  return (model, tracker, clock);
}

void main() {
  test('follows the tracker', () {
    final (model, tracker, clock) = makeModel();
    expect(model.state.label, 'G');
    expect(model.player.playing, isFalse);
    tracker.observe(4.5, 0.0); // a match: the song is in the third chord
    expect(model.state.label, 'Cadd9');
    expect(model.state.nextLabel, 'D/F#');
    expect(model.state.beatsToNext, 3);
    expect(model.state.beat, 9);
    clock.now = 2.0;
    expect(model.state.label, 'D/F#');
    expect(model.player.playing, isTrue);
  });

  test('switches written and sounding', () {
    final (model, tracker, _) = makeModel();
    tracker.observe(2.5, 0.0);
    expect(model.state.label, 'Em');
    model.showExtended(true);
    expect(model.state.label, 'F#m');
    expect(model.labels[5], 'F#m');
  });

  test('chord buttons resync by hand', () {
    final (model, tracker, _) = makeModel();
    tracker.observe(2.5, 0.0);
    model.nextChord(); // "the next chord starts now"
    expect(tracker.position(), 4.0);
    expect(tracker.source, 'manual');
    model.seek(1.0);
    expect(tracker.position(), 5.0);
    model.nudge(syncStep);
    expect(model.player.latencyOffset, 0.025);
    model.prevChord(); // 4.975 shown: within a second of the chord's start, so one further back
    expect(model.state.label, 'Em');
    model.seekToBeat(12);
    expect(model.state.label, 'D/F#');
    expect(model.state.position, closeTo(6.0, 1e-9));
  });

  test('bars, split where the chord changes inside them', () {
    final analysis = Analysis(
      duration: 5.5,
      tempo: 120,
      key: 'C major',
      beats: Float64List.fromList([for (var i = 0; i < 11; i++) i * 0.5]),
      segments: [ChordSegment(0, 2, 'C'), ChordSegment(2, 3, 'F'), ChordSegment(3, 5.5, 'G')],
      engine: 'sheet',
    );
    LiveModel model(int beatsPerBar) => LiveModel(analysis, LivePlayer(SyncTracker(), 5.5), beatsPerBar: beatsPerBar);
    final four = model(4);
    expect(four.bars, 3);
    expect(four.barParts(0), [(label: 'C', beats: 4)]);
    expect(four.barParts(1), [(label: 'F', beats: 2), (label: 'G', beats: 2)]);
    expect(four.barParts(2), [(label: 'G', beats: 3)]); // the last bar is short
    expect([for (var b = 0; b < 3; b++) four.startsNew(b)], [true, true, false]);
    expect([four.barOf(-1), four.barOf(3), four.barOf(4)], [0, 0, 1]);
    final three = model(3);
    expect(three.bars, 4);
    expect(three.barParts(1), [(label: 'C', beats: 1), (label: 'F', beats: 2)]);
  });

  test('the chart: sections of whole bars', () {
    final (plain, _, _) = makeModel(); // 8 bars of 2 s
    expect(plain.chart, [(name: 'Whole song', start: 0.0, first: 0, bars: 8)]);
    final model = LiveModel(plain.analysis, plain.player, sections: const [
      (0, '(no chord)'),
      (4.5, 'Verse 1'), // a beat late: still the bar at 4 s
      (7.5, 'block 3'), // a beat early: the bar at 8 s
      (8.5, 'Chorus'), // takes the bar of the one before it
    ]);
    expect(model.chart, [
      (name: 'No chords', start: 0.0, first: 0, bars: 2),
      (name: 'Verse 1', start: 4.0, first: 2, bars: 2),
      (name: 'Chorus', start: 8.0, first: 4, bars: 4),
    ]);
  });

  test('the name of the section', () {
    final (plain, _, _) = makeModel();
    expect(plain.sectionAt(5), 'Whole song');
    final model = LiveModel(plain.analysis, plain.player,
        sections: const [(0, '(no chord)'), (4, 'Verse 1'), (8, 'block 3'), (12, 'Chorus')]);
    expect([for (final t in [0.0, 3.9, 4.0, 9.0, 15.0]) model.sectionAt(t)], ['No chords', 'No chords', 'Verse 1', 'Part 3', 'Chorus']);
  });
}
