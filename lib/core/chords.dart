/// Chord labels and the sheet-free chord decode, ported from chordomatic.py.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// A matrix as rows: m[row][column].
typedef Matrix = List<Float64List>;

Matrix zeros(int rows, int columns) => List.generate(rows, (_) => Float64List(columns));

const pitches = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
const noChord = 'N';

/// State order of the decoder: 12 major, 12 minor, then no-chord.
final List<String> chordLabels = [...pitches, for (final p in pitches) '${p}m', noChord];

const triadWeights = [1.0, 1.0, 0.8]; // root, third, fifth
const softmaxBeta = 25.0;
const selfTransition = 0.7;
const silenceDb = 35.0;
const noChordEps = 1e-3;
const outOfKeyWeight = 0.3;

const majorProfile = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88];
const minorProfile = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17];

class ChordSegment {
  ChordSegment(this.start, this.end, this.label);
  double start;
  double end;
  String label;

  @override
  String toString() => '${start.toStringAsFixed(2)}-${end.toStringAsFixed(2)} $label';
}

class Analysis {
  Analysis({
    required this.duration,
    required this.tempo,
    required this.key,
    required this.beats,
    required this.segments,
    required this.engine,
    this.extendedSegments,
  });

  final double duration;
  final double tempo;
  final String key;
  final Float64List beats; // beat onset times, seconds
  final List<ChordSegment> segments;
  final String engine;
  final List<ChordSegment>? extendedSegments; // the second chord set (sounding pitch)

  Analysis withBeats(Float64List beats) => Analysis(
        duration: duration,
        tempo: tempo,
        key: key,
        beats: beats,
        segments: segments,
        engine: engine,
        extendedSegments: extendedSegments,
      );

  List<ChordSegment> chords([bool extended = false]) {
    final other = extendedSegments;
    return extended && other != null && other.isNotEmpty ? other : segments;
  }
}

const _noteBase = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11};

int pitchClass(String name) {
  var value = _noteBase[name[0]]!;
  for (var i = 1; i < name.length; i++) {
    value += name[i] == '#' ? 1 : -1;
  }
  return value % 12;
}

Matrix? _templates;

/// Unit-norm 24x12 matrix of major then minor triad templates.
Matrix chordTemplates() {
  final cached = _templates;
  if (cached != null) return cached;
  final templates = zeros(24, 12);
  for (var root = 0; root < 12; root++) {
    final major = [root, (root + 4) % 12, (root + 7) % 12];
    final minor = [root, (root + 3) % 12, (root + 7) % 12];
    for (var i = 0; i < 3; i++) {
      templates[root][major[i]] = triadWeights[i];
      templates[root + 12][minor[i]] = triadWeights[i];
    }
  }
  for (final row in templates) {
    var norm = 0.0;
    for (final v in row) {
      norm += v * v;
    }
    norm = math.sqrt(norm);
    for (var i = 0; i < 12; i++) {
      row[i] /= norm;
    }
  }
  return _templates = templates;
}

double _correlation(List<double> a, List<double> b) {
  final n = a.length;
  var ma = 0.0, mb = 0.0;
  for (var i = 0; i < n; i++) {
    ma += a[i];
    mb += b[i];
  }
  ma /= n;
  mb /= n;
  var sab = 0.0, saa = 0.0, sbb = 0.0;
  for (var i = 0; i < n; i++) {
    final da = a[i] - ma, db = b[i] - mb;
    sab += da * db;
    saa += da * da;
    sbb += db * db;
  }
  return sab / math.sqrt(saa * sbb);
}

/// Krumhansl-Schmuckler key from a 12-row chroma: (tonic pitch class, 'major' | 'minor').
(int, String) estimateKey(Matrix chroma) {
  final mean = Float64List(12);
  for (var p = 0; p < 12; p++) {
    var sum = 0.0;
    final row = chroma[p];
    for (final v in row) {
      sum += v;
    }
    mean[p] = row.isEmpty ? 0 : sum / row.length;
  }
  var best = double.negativeInfinity;
  var bestTonic = 0;
  var bestMode = 'major';
  for (final (mode, profile) in [('major', majorProfile), ('minor', minorProfile)]) {
    for (var tonic = 0; tonic < 12; tonic++) {
      final rolled = [for (var i = 0; i < 12; i++) profile[(i - tonic) % 12]];
      final c = _correlation(mean, rolled);
      // Python takes max() of (correlation, tonic, mode) tuples: ties go to the later candidate.
      if (c >= best) {
        best = c;
        bestTonic = tonic;
        bestMode = mode;
      }
    }
  }
  return (bestTonic, bestMode);
}

/// Indices into [chordLabels] of the six diatonic major/minor triads of a key.
Set<int> diatonicChords(int tonic, String mode) {
  final majorTonic = mode == 'major' ? tonic : (tonic + 3) % 12;
  return {
    majorTonic,
    (majorTonic + 5) % 12,
    (majorTonic + 7) % 12,
    for (final step in [2, 4, 9]) 12 + (majorTonic + step) % 12,
  };
}

/// Intervals quiet enough to count as no-chord.
List<bool> silentIntervals(Float64List rms) {
  var top = double.negativeInfinity;
  final db = Float64List(rms.length);
  for (var i = 0; i < rms.length; i++) {
    db[i] = 20 * math.log(rms[i] + 1e-10) / math.ln10;
    if (db[i] > top) top = db[i];
  }
  return [for (final v in db) v < top - silenceDb];
}

/// Per-beat probabilities over [chordLabels] (25 x beats), biased toward the chords of the key.
Matrix chordProbabilities(Matrix beatChroma, Float64List beatRms, Set<int>? inKey) {
  final n = beatRms.length;
  final templates = chordTemplates();
  final probs = zeros(25, n);
  final silent = silentIntervals(beatRms);
  final column = Float64List(12);
  final logits = Float64List(24);
  for (var t = 0; t < n; t++) {
    var norm = 0.0;
    for (var p = 0; p < 12; p++) {
      column[p] = beatChroma[p][t];
      norm += column[p] * column[p];
    }
    norm = math.sqrt(norm) + 1e-9;
    var top = double.negativeInfinity;
    for (var s = 0; s < 24; s++) {
      var dot = 0.0;
      final template = templates[s];
      for (var p = 0; p < 12; p++) {
        dot += template[p] * column[p];
      }
      logits[s] = softmaxBeta * dot / norm;
      if (logits[s] > top) top = logits[s];
    }
    var sum = 0.0;
    for (var s = 0; s < 24; s++) {
      var p = math.exp(logits[s] - top);
      if (inKey != null && inKey.isNotEmpty && !inKey.contains(s)) p *= outOfKeyWeight;
      logits[s] = p;
      sum += p;
    }
    if (silent[t]) {
      for (var s = 0; s < 24; s++) {
        probs[s][t] = noChordEps / 24;
      }
      probs[24][t] = 1 - noChordEps;
    } else {
      for (var s = 0; s < 24; s++) {
        probs[s][t] = logits[s] / sum * (1 - noChordEps);
      }
      probs[24][t] = noChordEps;
    }
  }
  return probs;
}

List<ChordSegment> mergeAdjacent(Iterable<ChordSegment> segments) {
  final merged = <ChordSegment>[];
  for (final seg in segments) {
    if (merged.isNotEmpty && merged.last.label == seg.label) {
      merged.last.end = seg.end;
    } else {
      merged.add(ChordSegment(seg.start, seg.end, seg.label));
    }
  }
  return merged;
}

/// One segment per interval between [times], neighbours with the same label merged.
List<ChordSegment> segmentsFromLabels(List<String> labels, Float64List times) => mergeAdjacent([
      for (var i = 0; i < labels.length; i++) ChordSegment(times[i], times[i + 1], labels[i]),
    ]);

/// The chord with the largest overlap for each beat interval.
List<String> beatLabels(Analysis analysis, [bool extended = false]) {
  final segments = analysis.chords(extended);
  final beats = analysis.beats;
  final labels = <String>[];
  for (var b = 0; b < beats.length; b++) {
    final start = beats[b];
    final end = b + 1 < beats.length ? beats[b + 1] : analysis.duration;
    var best = double.negativeInfinity;
    var bestIndex = 0;
    for (var s = 0; s < segments.length; s++) {
      final overlap = math.min(end, segments[s].end) - math.max(start, segments[s].start);
      if (overlap > best) {
        best = overlap;
        bestIndex = s;
      }
    }
    labels.add(segments[bestIndex].label);
  }
  return labels;
}

/// First index whose value is greater than [x] (numpy.searchsorted(side='right')).
int searchSortedRight(List<double> sorted, double x) {
  var lo = 0, hi = sorted.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] <= x) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// First index whose value is not less than [x] (numpy.searchsorted(side='left')).
int searchSortedLeft(List<double> sorted, double x) {
  var lo = 0, hi = sorted.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] < x) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

String fmtTime(double seconds) {
  final total = seconds.round();
  return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
}
