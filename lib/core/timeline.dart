/// The reference recording's timeline: beat grid and one chroma vector per beat.
///
/// Port of the PoC's livechords/timeline.py, which repeats the first steps of
/// chordomatic.analyze(): HPSS, beat tracking, CQT chroma, beat sync, and chordomatic's own
/// major/minor decode (the fallback when there is no sheet, and a yardstick for how
/// well a sheet fits the recording).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'align.dart' show barAlignedBeats;
import 'chords.dart';
import 'dsp/beat.dart';
import 'dsp/cqt.dart';
import 'dsp/median.dart';
import 'dsp/separate.dart';
import 'dsp/viterbi.dart';

export 'dsp/separate.dart' show analysisRate, hopLength;

class Timeline {
  Timeline({
    required this.duration,
    required this.tempo,
    required this.key,
    required this.beats,
    required this.times,
    required this.chroma,
    required this.rms,
    required this.decoded,
  });

  final double duration;
  final double tempo;
  final String key;
  final Float64List beats; // beat onset times, seconds
  final Float64List times; // interval boundaries: 0, each beat, duration (intervals + 1)
  final Matrix chroma; // 12 x intervals, median chroma of each interval
  final Float64List rms; // one per interval
  final List<String> decoded; // the major/minor label decoded for each interval

  int get intervals => rms.length;

  /// Intervals quiet enough to count as no-chord (same rule as chordomatic).
  List<bool> get silent => silentIntervals(rms);

  List<ChordSegment> decodedSegments() => segmentsFromLabels(decoded, times);

  /// The decoded chords, for songs without a usable sheet.
  Analysis fallbackAnalysis({int beatsPerBar = 4}) => Analysis(
        duration: duration,
        tempo: tempo,
        key: key,
        beats: barAlignedBeats(this, decoded, beatsPerBar),
        segments: decodedSegments(),
        engine: 'librosa',
      );

  Map<String, dynamic> toJson() => {
        'duration': duration,
        'tempo': tempo,
        'key': key,
        'beats': beats,
        'times': times,
        'chroma': chroma,
        'rms': rms,
        'decoded': decoded,
      };

  factory Timeline.fromJson(Map<String, dynamic> json) {
    Float64List doubles(dynamic list) =>
        Float64List.fromList([for (final v in list as List) (v as num).toDouble()]);
    return Timeline(
      duration: (json['duration'] as num).toDouble(),
      tempo: (json['tempo'] as num).toDouble(),
      key: json['key'] as String,
      beats: doubles(json['beats']),
      times: doubles(json['times']),
      chroma: [for (final row in json['chroma'] as List) doubles(row)],
      rms: doubles(json['rms']),
      decoded: [for (final v in json['decoded'] as List) v as String],
    );
  }

  Future<void> save(String path) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(toJson()));
  }

  static Future<Timeline> load(String path) async =>
      Timeline.fromJson(jsonDecode(await File(path).readAsString()) as Map<String, dynamic>);
}

/// What [buildTimeline] computed on the way, for tests and timing reports.
class TimelineTrace {
  final Map<String, int> milliseconds = {};
  Float32List harmonic = Float32List(0);
  Float64List onsetEnvelope = Float64List(0);
  double tuning = 0;
  List<int> beatFrames = const [];
  List<int> bounds = const [];
  Matrix frameChroma = const [];
  Float64List frameRms = Float64List(0);
  bool keepCqt = false;
  List<Float32List>? cqt;
}

double framesToTime(int frame) => frame * hopLength / analysisRate;

/// librosa.feature.rms(y, frame_length=2048, hop_length=512), cut or zero-padded to [frames].
Float64List frameRms(Float32List y, int frames) {
  final blocks = y.length ~/ hopLength + 1;
  final sums = Float64List(blocks);
  for (var i = 0; i < y.length; i++) {
    sums[i ~/ hopLength] += y[i] * y[i];
  }
  final available = 1 + y.length ~/ hopLength;
  final out = Float64List(frames);
  const span = nFft ~/ hopLength ~/ 2; // blocks either side of the frame centre
  for (var t = 0; t < frames && t < available; t++) {
    var sum = 0.0;
    for (var b = t - span; b < t + span; b++) {
      if (b >= 0 && b < blocks) sum += sums[b];
    }
    out[t] = math.sqrt(sum / nFft);
  }
  return out;
}

/// librosa.util.fix_frames(frames, x_min=0, x_max=limit): sorted, unique, with both ends added.
List<int> fixFrames(List<int> frames, int limit) {
  final all = <int>{0, limit, for (final f in frames) f.clamp(0, limit)}.toList()..sort();
  return all;
}

/// Analyse mono audio sampled at [analysisRate].
Timeline buildTimeline(Float32List y, {void Function(String stage)? onStage, TimelineTrace? trace}) {
  final stage = onStage ?? (_) {};
  final clock = Stopwatch()..start();
  void lap(String name) {
    trace?.milliseconds[name] = clock.elapsedMilliseconds;
    clock.reset();
  }

  final duration = y.length / analysisRate;
  final separation = separate(y, onStage: stage);
  lap('separate');

  stage('Tracking beats');
  final tracked = beatTrack(separation.onsetEnvelope);
  var tempo = tracked.tempo;
  var beatFrames = tracked.frames;
  if (beatFrames.length < 8 || tempo <= 0) {
    // Too little found: a fixed 120 BPM grid.
    tempo = 120.0;
    beatFrames = [
      for (var i = 0; i * 0.5 < duration; i++) (i * 0.5 * analysisRate).toInt() ~/ hopLength,
    ];
  }
  lap('beats');

  stage('Computing chroma');
  final cqt = trace != null && trace.keepCqt ? <Float32List>[] : null;
  final chroma = chromaCqt(separation.harmonic, separation.tuning, cqt: cqt);
  final (tonic, mode) = estimateKey(chroma);
  lap('chroma');

  // Same beat sync as chordomatic.recognize_librosa.
  final frames = chroma[0].length;
  final bounds = fixFrames(beatFrames, frames);
  final count = bounds.length - 1;
  final beatChroma = zeros(12, count);
  final scratch = Float64List(frames);
  for (var i = 0; i < count; i++) {
    final from = bounds[i], to = bounds[i + 1];
    for (var c = 0; c < 12; c++) {
      final row = chroma[c];
      for (var t = from; t < to; t++) {
        scratch[t - from] = row[t];
      }
      beatChroma[c][i] = medianInPlace(scratch, to - from);
    }
  }
  final rms = frameRms(separation.harmonic, frames);
  final beatRms = Float64List(count);
  for (var i = 0; i < count; i++) {
    var sum = 0.0;
    for (var t = bounds[i]; t < bounds[i + 1]; t++) {
      sum += rms[t];
    }
    beatRms[i] = sum / (bounds[i + 1] - bounds[i]);
  }
  final times = Float64List.fromList([for (final b in bounds) framesToTime(b)]);
  times[times.length - 1] = duration;

  stage('Decoding chords without a sheet');
  final probs = chordProbabilities(beatChroma, beatRms, diatonicChords(tonic, mode));
  final states = viterbiDiscriminative(probs, transitionLoop(chordLabels.length, selfTransition));
  lap('chords'); // not "decode": that name is the pipeline's, for decoding the audio file

  if (trace != null) {
    trace
      ..harmonic = separation.harmonic
      ..onsetEnvelope = separation.onsetEnvelope
      ..tuning = separation.tuning
      ..beatFrames = beatFrames
      ..bounds = bounds
      ..frameChroma = chroma
      ..frameRms = rms
      ..cqt = cqt;
  }

  return Timeline(
    duration: duration,
    tempo: tempo,
    key: '${pitches[tonic]} $mode',
    beats: Float64List.fromList([for (final f in beatFrames) framesToTime(f)]),
    times: times,
    chroma: beatChroma,
    rms: beatRms,
    decoded: [for (final s in states) chordLabels[s]],
  );
}
