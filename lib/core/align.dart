/// Place a chord sheet on the timeline of a recording.
///
/// Port of the PoC's livechords/align.py. The sheet gives the chords and their order but no
/// timing; the timeline gives one chroma vector per beat. Every chord token on the sheet is a
/// state, and a Viterbi pass finds the walk through the sheet that best explains the chroma.
///
/// The walk may step to the next chord, skip one, or go from the end of a section to the start
/// of any section. Those jumps absorb what sheets leave out: repeats written once, solos,
/// fade-outs. It may also sit in a no-chord state through silence or music the sheet does not
/// cover.
///
/// Each chord is held for a whole number of beats, and lengths of whole bars are preferred.
/// Sheets are often written in another key than the recording (capo, easier shapes), so all
/// twelve transpositions are tried and the best one kept.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'chords.dart';
import 'sheet.dart';
import 'timeline.dart';
import 'vocab.dart';

const beta = softmaxBeta; // log-score per unit of cosine similarity, as in chordomatic
const skipPenalty = 4.0; // leaving one chord of the sheet out
const jumpPenalty = 8.0; // end of a section -> start of any section; end of a line -> its own start
const holdPenalty = 2.0; // holding a chord beyond maxBeats
const halfBarPenalty = 1.5; // a chord lasting a whole number of half bars, but not of bars
const offBarPenalty = 4.0; // any other length
const maxBeats = 32; // longest single stretch of one chord token
const meters = [4, 3]; // beats per bar that are tried
const noChordMargin = 0.25; // the no-chord state scores like a chord this far below the best triad
const extensionWeight = 0.5; // template weight of 7ths, 9ths, added tones
const bassWeight = 0.3; // extra template weight on a slash chord's bass note
const capoBonus = 0.25; // per-beat score bonus for the transposition the sheet's capo predicts
const sheetEngine = 'sheet';

const noState = -1; // value in Alignment.path for the no-chord state

class Alignment {
  Alignment({
    required this.analysis,
    required this.transpose,
    required this.beatsPerBar,
    required this.fit,
    required this.coverage,
    required this.agreement,
    required this.jumps,
    required this.path,
    required this.scores,
    required this.sections,
  });

  final Analysis analysis;
  final int transpose; // semitones the sheet goes up to sound like the recording (0-11)
  final int beatsPerBar; // the meter whose bar lengths fit best
  final double fit; // mean cosine gap to the best triad on the beats it labels; 0 is as good as free choice
  final double coverage; // share of the non-silent beats that got a chord from the sheet
  final double agreement; // share of labelled beats whose triad matches the decoded one
  final int jumps;
  final List<int> path; // sheet token per interval, noState where no chord
  final List<double> scores; // Viterbi score of each transposition
  final List<(double, String)> sections; // [sectionWalk]
}

/// Unit-norm pitch-class weights: triad weighted as in chordomatic, extensions and bass lighter.
Float64List chordTemplate(Chord chord, [int transpose = 0]) {
  final template = Float64List(12);
  final intervals = chord.intervals;
  for (var i = 0; i < intervals.length; i++) {
    var weight = i < 3 && intervals.length >= 3 ? triadWeights[i] : extensionWeight;
    if (i == 0) weight = triadWeights[0];
    template[(chord.root + intervals[i] + transpose) % 12] += weight;
  }
  final bass = chord.bass;
  if (bass != null) template[(bass + transpose) % 12] += bassWeight;
  var norm = 0.0;
  for (final v in template) {
    norm += v * v;
  }
  norm = math.sqrt(norm);
  for (var i = 0; i < 12; i++) {
    template[i] /= norm;
  }
  return template;
}

/// Unit-length chroma columns of a timeline, as intervals x 12.
List<Float64List> _unitChroma(Timeline timeline) {
  final n = timeline.intervals;
  final out = <Float64List>[];
  for (var t = 0; t < n; t++) {
    final column = Float64List(12);
    var norm = 0.0;
    for (var p = 0; p < 12; p++) {
      column[p] = timeline.chroma[p][t];
      norm += column[p] * column[p];
    }
    norm = math.sqrt(norm) + 1e-9;
    for (var p = 0; p < 12; p++) {
      column[p] /= norm;
    }
    out.add(column);
  }
  return out;
}

double _dot(Float64List a, Float64List b) {
  var sum = 0.0;
  for (var i = 0; i < 12; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

/// Penalty for holding one chord token d beats, d = 1..maxBeats: whole bars are free.
Float64List durationCosts(int beatsPerBar) {
  final costs = Float64List(maxBeats)..fillRange(0, maxBeats, offBarPenalty);
  for (var d = 1; d <= maxBeats; d++) {
    if (beatsPerBar.isEven && d % (beatsPerBar ~/ 2) == 0) costs[d - 1] = halfBarPenalty;
    if (d % beatsPerBar == 0) costs[d - 1] = 0.0;
  }
  return costs;
}

/// Best walk through the sheet, as (token per interval, score).
///
/// [emissions] is tokens x intervals. A token is held for a stretch of d beats at a time,
/// paying durationCost[d - 1]; the no-chord state is entered and left beat by beat.
(List<int>, double) sheetViterbi(
  List<Float64List> emissions,
  Float64List noChordScore,
  List<int> sectionStarts,
  List<int> sectionEnds,
  List<int> lineStarts,
  List<int> lineEnds,
  Float64List durationCost,
) {
  final states = emissions.length;
  final steps = noChordScore.length;
  final none = states, start = states + 1; // the no-chord state, and "before the song"
  const neg = double.negativeInfinity;
  final longest = durationCost.length;

  final cum = List.generate(states, (s) {
    final row = Float64List(steps + 1);
    final e = emissions[s];
    for (var t = 0; t < steps; t++) {
      row[t + 1] = row[t] + e[t];
    }
    return row;
  });

  // ended[t][s]: best score of the beats before t when a stretch of token s ends exactly at t.
  final ended = List.generate(steps + 1, (_) => Float64List(states)..fillRange(0, states, neg));
  final stretch = List.generate(steps + 1, (_) => Int32List(states)); // its length
  // entered[t][s]: best score of everything before t when a stretch of s starts at t, minus cum.
  final entered = List.generate(steps + 1, (_) => Float64List(states)..fillRange(0, states, neg));
  final enteredFrom = List.generate(steps + 1, (_) => Int32List(states)..fillRange(0, states, start));
  final silent = Float64List(steps + 1)..fillRange(0, steps + 1, neg); // best score when the beat before t was no-chord
  final silentFrom = Int32List(steps + 1)..fillRange(0, steps + 1, none);

  for (final s in sectionStarts) {
    entered[0][s] = -jumpPenalty / 2;
  }
  entered[0][sectionStarts[0]] = 0.0;
  silent[0] = 0.0;

  final toNone = Float64List(states)..fillRange(0, states, jumpPenalty); // leaving the sheet mid-section costs a full jump
  for (final s in sectionEnds) {
    toNone[s] = jumpPenalty / 2;
  }

  final best = Float64List(states);
  final prev = Int32List(states);
  for (var t = 1; t <= steps; t++) {
    // Stretches ending at t: started at t - d for d = 1..longest.
    final span = math.min(longest, t);
    final endedNow = ended[t], stretchNow = stretch[t];
    for (var s = 0; s < states; s++) {
      var top = neg;
      var length = 1;
      for (var d = 1; d <= span; d++) {
        final option = entered[t - d][s] - durationCost[d - 1];
        if (option > top) {
          top = option;
          length = d;
        }
      }
      endedNow[s] = top + cum[s][t];
      stretchNow[s] = length;
    }

    final before = ended[t - 1];
    var source = 0;
    var leave = before[0] - toNone[0];
    for (var s = 1; s < states; s++) {
      final value = before[s] - toNone[s];
      if (value > leave) {
        leave = value;
        source = s;
      }
    }
    if (leave > silent[t - 1]) {
      silent[t] = leave + noChordScore[t - 1];
      silentFrom[t] = source;
    } else {
      silent[t] = silent[t - 1] + noChordScore[t - 1];
    }

    if (t == steps) break;
    // Stretches starting at t.
    final done = endedNow;
    for (var s = 0; s < states; s++) {
      var top = s >= 1 ? done[s - 1] : neg; // the next chord
      var from = s - 1;
      final skip = s >= 2 ? done[s - 2] - skipPenalty : neg; // skip one
      if (skip > top) {
        top = skip;
        from = s - 2;
      }
      final hold = done[s] - holdPenalty; // the same chord, longer than maxBeats
      if (hold > top) {
        top = hold;
        from = s;
      }
      best[s] = top;
      prev[s] = from;
    }

    for (var i = 0; i < lineStarts.length; i++) {
      // a line again, from its last chord to its first
      final repeat = done[lineEnds[i]] - jumpPenalty;
      if (repeat > best[lineStarts[i]]) {
        best[lineStarts[i]] = repeat;
        prev[lineStarts[i]] = lineEnds[i];
      }
    }

    // any section next, or back from no-chord
    source = sectionEnds[0];
    for (final s in sectionEnds) {
      if (done[s] > done[source]) source = s;
    }
    var jump = done[source] - jumpPenalty;
    if (silent[t] > jump) {
      source = none;
      jump = silent[t];
    }
    for (final s in sectionStarts) {
      if (jump > best[s]) {
        best[s] = jump;
        prev[s] = source;
      }
    }

    final enteredNow = entered[t], fromNow = enteredFrom[t];
    for (var s = 0; s < states; s++) {
      enteredNow[s] = best[s] - cum[s][t];
      fromNow[s] = prev[s];
    }
  }

  var state = 0;
  for (var s = 1; s < states; s++) {
    if (ended[steps][s] > ended[steps][state]) state = s;
  }
  var score = ended[steps][state];
  if (silent[steps] > score) {
    state = none;
    score = silent[steps];
  }

  final path = List<int>.filled(steps, noState);
  var t = steps;
  while (t > 0 && state != start && state >= 0) {
    if (state == none) {
      state = silentFrom[t];
      t -= 1;
    } else {
      final length = stretch[t][state];
      for (var i = t - length; i < t; i++) {
        path[i] = state;
      }
      t -= length;
      state = enteredFrom[t][state];
    }
  }
  return (path, score);
}

/// Find when each chord of the sheet sounds in the recording.
Alignment align(Sheet sheet, Timeline timeline) {
  final tokens = sheet.tokens;
  final chords = [for (final token in tokens) parseChord(token.label)!];
  final unique = <String>[];
  for (final chord in chords) {
    if (!unique.contains(chord.label)) unique.add(chord.label);
  }
  final uniqueChords = [for (final label in unique) parseChord(label)!];
  final tokenChord = [for (final chord in chords) unique.indexOf(chord.label)];

  final sectionStarts = [for (final section in sheet.sections) section.start];
  final sectionEnds = [for (final section in sheet.sections) section.end - 1];
  final lines = <int>[];
  for (final token in tokens) {
    if (!lines.contains(token.line)) lines.add(token.line);
  }
  final lineStarts = [for (final line in lines) tokens.indexWhere((token) => token.line == line)];
  final lineEnds = [for (final line in lines) tokens.lastIndexWhere((token) => token.line == line)];

  final n = timeline.intervals;
  final silent = timeline.silent;
  final noChordScore = Float64List.fromList([for (final s in silent) s ? 0.0 : -beta * noChordMargin]);
  final chroma = _unitChroma(timeline);
  final triads = chordTemplates();
  final bestTriad = Float64List(n);
  for (var t = 0; t < n; t++) {
    var top = double.negativeInfinity;
    for (final triad in triads) {
      top = math.max(top, _dot(triad, chroma[t]));
    }
    bestTriad[t] = top;
  }

  // (score, path, gap of every distinct chord on every interval; 0 = as good as any triad)
  (double, List<int>, List<Float64List>) run(int transpose, int beatsPerBar) {
    final gap = <Float64List>[];
    for (final chord in uniqueChords) {
      final template = chordTemplate(chord, transpose);
      final row = Float64List(n);
      for (var t = 0; t < n; t++) {
        row[t] = _dot(template, chroma[t]) - bestTriad[t];
      }
      gap.add(row);
    }
    final perChord = [
      for (final row in gap)
        Float64List.fromList([for (var t = 0; t < n; t++) silent[t] ? -beta * 0.5 : beta * row[t]]),
    ];
    final emissions = [for (final c in tokenChord) perChord[c]];
    var (path, score) = sheetViterbi(
        emissions, noChordScore, sectionStarts, sectionEnds, lineStarts, lineEnds, durationCosts(beatsPerBar));
    if (transpose == sheet.capo % 12) score += capoBonus * n;
    return (score, path, gap);
  }

  final runs = [for (var transpose = 0; transpose < 12; transpose++) run(transpose, meters[0])];
  final scores = [for (final r in runs) r.$1];
  var transpose = 0;
  for (var i = 1; i < 12; i++) {
    if (scores[i] > scores[transpose]) transpose = i;
  }
  var (score, path, gap) = runs[transpose];
  var beatsPerBar = meters[0];
  for (final meter in meters.skip(1)) {
    // the key is settled; see whether another meter explains the lengths better
    final other = run(transpose, meter);
    if (other.$1 > score) {
      (score, path, gap) = other;
      beatsPerBar = meter;
    }
  }

  final steps = [for (var t = 0; t < n; t++) if (path[t] != noState) t];
  var fit = -1.0;
  if (steps.isNotEmpty) {
    fit = 0.0;
    for (final t in steps) {
      fit += gap[tokenChord[path[t]]][t];
    }
    fit /= steps.length;
  }
  var audible = 0, covered = 0;
  for (var t = 0; t < n; t++) {
    if (silent[t]) continue;
    audible++;
    if (path[t] != noState) covered++;
  }
  final coverage = audible == 0 ? 0.0 : covered / audible;
  var agreeing = 0;
  for (final t in steps) {
    if (transposeLabel(chords[path[t]].triad, transpose) == timeline.decoded[t]) agreeing++;
  }
  final agreement = steps.isEmpty ? 0.0 : agreeing / steps.length;
  var jumps = 0;
  for (var i = 1; i < steps.length; i++) {
    final move = path[steps[i]] - path[steps[i - 1]];
    if (move < 0 || move > 2) jumps++;
  }

  final written = [for (final state in path) state != noState ? tokens[state].label : noChord];
  final sounding = [for (final label in written) transposeLabel(label, transpose)];
  final analysis = Analysis(
    duration: timeline.duration,
    tempo: timeline.tempo,
    key: timeline.key,
    beats: barAlignedBeats(timeline, path, beatsPerBar),
    segments: segmentsFromLabels(written, timeline.times),
    engine: sheetEngine,
    extendedSegments: transpose != 0 ? segmentsFromLabels(sounding, timeline.times) : null,
  );
  return Alignment(
    analysis: analysis,
    transpose: transpose,
    beatsPerBar: beatsPerBar,
    fit: fit,
    coverage: coverage,
    agreement: agreement,
    jumps: jumps,
    path: path,
    scores: scores,
    sections: sectionWalk(sheet, timeline, path),
  );
}

/// The beat grid, starting on the beat where most chord changes fall.
///
/// The sheet view draws a bar line every beatsPerBar beats from the first beat, and the beat
/// tracker does not know downbeats. Chords mostly change on the downbeat, so dropping the first
/// few beats lines the bars up with the changes.
///
/// [path] has what is played in each interval: anything that changes when the chord does.
Float64List barAlignedBeats(Timeline timeline, List<Object> path, int beatsPerBar) {
  final beats = timeline.beats;
  final changes = [
    for (var i = 0; i + 1 < path.length; i++)
      if (path[i + 1] != path[i]) timeline.times[i + 1],
  ];
  if (changes.isEmpty || beats.length <= beatsPerBar) return beats;
  final counts = List<int>.filled(beatsPerBar, 0);
  for (final change in changes) {
    counts[searchSortedLeft(beats, change - 1e-3) % beatsPerBar]++;
  }
  var phase = 0;
  for (var i = 1; i < beatsPerBar; i++) {
    if (counts[i] > counts[phase]) phase = i;
  }
  return Float64List.sublistView(beats, phase);
}

/// What [sectionWalk] calls the stretches the sheet does not cover.
const uncovered = '(no chord)';

/// (start time, section name) each time the walk enters a section: the song's structure as found.
List<(double, String)> sectionWalk(Sheet sheet, Timeline timeline, List<int> path) {
  final walk = <(double, String)>[];
  (int, int)? previous; // (section, token); (-1, -1) for no chord
  for (var t = 0; t < path.length; t++) {
    final state = path[t];
    if (state == noState) {
      if (previous != (-1, -1)) walk.add((timeline.times[t], uncovered));
      previous = (-1, -1);
      continue;
    }
    final section = sheet.tokens[state].section;
    if (previous == null || section != previous.$1 || state < previous.$2) {
      final name = sheet.sections[section].name;
      walk.add((timeline.times[t], name.isNotEmpty ? name : 'block ${section + 1}'));
    }
    previous = (section, state);
  }
  return walk;
}
