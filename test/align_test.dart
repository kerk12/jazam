// Alignment on synthetic chroma: a known walk through a small sheet, transposed and noisy.
// Port of the PoC's tests/test_align.py.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/align.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/timeline.dart';
import 'package:jazam/core/vocab.dart';

Sheet makeSheet({int capo = 0, String credit = ''}) => Sheet.fromSections([
      ('Intro', [intro]),
      ('Verse', [verse.sublist(0, 4), verse.sublist(4)]),
      ('Chorus', [chorus.sublist(0, 4), chorus.sublist(4)]),
    ], capo: capo, credit: credit);

/// Chromatic major chords: no transposition turns this into the song's progression.
Sheet wrongSheet() => Sheet.fromSections([
      ('Verse', [
        ['C', 'C#', 'D', 'Eb'],
      ]),
    ]);

const intro = ['C', 'G', 'Am', 'F'];
const verse = ['C', 'G', 'Am', 'F', 'C', 'G', 'F', 'F'];
const chorus = ['F', 'G', 'Em', 'Am', 'Dm7', 'G7', 'C', 'C'];
// What is "played": intro twice (written once), and a second chorus the sheet does not repeat.
const song = [...intro, ...intro, ...verse, ...chorus, ...verse, ...chorus, ...chorus];
const beatsPerChord = 4;

(Timeline, List<String>) makeTimeline(List<String> labels, int transpose, {double noise = 0.25, int silentBeats = 4, int seed = 0}) {
  final rng = math.Random(seed);
  var perBeat = [for (final label in labels) for (var i = 0; i < beatsPerChord; i++) label];
  final n = perBeat.length + silentBeats;
  final chroma = zeros(12, n);
  final rms = Float64List(n)..fillRange(0, n, 1.0);
  for (var t = 0; t < n; t++) {
    if (t < silentBeats) {
      // a quiet lead-in before the song starts
      rms[t] = 1e-4;
      for (var p = 0; p < 12; p++) {
        chroma[p][t] = 0.01 * rng.nextDouble();
      }
    } else {
      final template = chordTemplate(parseChord(perBeat[t - silentBeats])!, transpose);
      for (var p = 0; p < 12; p++) {
        chroma[p][t] = template[p] + noise * rng.nextDouble();
      }
    }
  }
  perBeat = [for (var i = 0; i < silentBeats; i++) noChord, ...perBeat];
  final times = Float64List.fromList([for (var i = 0; i <= n; i++) i * 0.5]);
  final timeline = Timeline(
    duration: times.last,
    tempo: 120.0,
    key: 'C major',
    beats: Float64List.sublistView(times, 1, n),
    times: times,
    chroma: chroma,
    rms: rms,
    decoded: [for (final l in perBeat) l != noChord ? transposeLabel(parseChord(l)!.triad, transpose) : noChord],
  );
  return (timeline, perBeat);
}

List<String> labelsPerInterval(Analysis analysis, Float64List times, {bool extended = false}) {
  final segments = analysis.chords(extended);
  final starts = [for (final s in segments) s.start];
  return [
    for (var i = 0; i + 1 < times.length; i++)
      segments[searchSortedRight(starts, (times[i] + times[i + 1]) / 2) - 1].label,
  ];
}

double share(List<String> a, List<String> b) {
  var same = 0;
  for (var i = 0; i < a.length; i++) {
    if (a[i] == b[i]) same++;
  }
  return same / a.length;
}

void main() {
  test('finds transposition and places chords', () {
    final sheet = makeSheet();
    final (timeline, truth) = makeTimeline(song, 2);
    final result = align(sheet, timeline);

    expect(result.transpose, 2);
    final got = labelsPerInterval(result.analysis, timeline.times);
    expect(share(got, truth), greaterThan(0.95));
    expect(got.sublist(0, 4), List.filled(4, noChord)); // the silent lead-in is no-chord
    expect(result.jumps, greaterThanOrEqualTo(2)); // intro repeat and the extra chorus
    expect(result.agreement, greaterThan(0.95));
    expect(result.fit, greaterThan(-0.05));
  });

  test('sounding labels are the second chord set', () {
    final sheet = makeSheet();
    final (timeline, truth) = makeTimeline(song, 2);
    final result = align(sheet, timeline);
    final sounding = labelsPerInterval(result.analysis, timeline.times, extended: true);
    final expected = [for (final label in truth) label != noChord ? transposeLabel(label, 2) : label];
    expect(share(sounding, expected), greaterThan(0.95));
    expect(result.analysis.engine, 'sheet');
  });

  test('no transposition means no second set', () {
    final sheet = makeSheet();
    final (timeline, _) = makeTimeline(song, 0, silentBeats: 0);
    final result = align(sheet, timeline);
    expect(result.transpose, 0);
    expect(result.analysis.extendedSegments, isNull);
    expect(result.path, isNot(contains(noState)));
  });

  test('a wrong capo does not override the audio', () {
    final sheet = makeSheet(capo: 5);
    final (timeline, _) = makeTimeline(song, 2);
    expect(align(sheet, timeline).transpose, 2);
  });

  test('wrong sheet covers little of the song', () {
    final sheet = wrongSheet();
    final (timeline, _) = makeTimeline(song, 0);
    final good = align(makeSheet(), timeline);
    final bad = align(sheet, timeline);
    expect(good.coverage, greaterThan(0.95));
    expect(good.agreement, greaterThan(0.95));
    expect(bad.coverage, lessThan(0.8));
    expect(bad.fit, lessThan(good.fit - 0.05));
  });
}
