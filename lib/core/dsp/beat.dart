/// librosa.beat.beat_track on an onset strength envelope: tempo from the envelope's
/// autocorrelation, then Ellis's dynamic-programming beat tracker.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../util.dart';
import 'fft.dart';
import 'median.dart';
import 'separate.dart';

const _frameRate = analysisRate / hopLength;
const _tiny32 = 1.1754943508222875e-38;

class Beats {
  Beats(this.tempo, this.frames);
  final double tempo; // BPM
  final List<int> frames; // analysis frame of every beat
}

/// librosa.feature.tempo: the lag that best explains the envelope, favouring tempos near 120 BPM.
double estimateTempo(Float64List onset, {double startBpm = 120.0}) {
  final n = onset.length;
  final winLength = (8.0 * analysisRate).toInt() ~/ hopLength; // 8 s of frames
  final window = hannPeriodic(winLength);
  final pad = winLength ~/ 2;
  // Padded with a linear ramp down to zero at both ends.
  final padded = Float64List(n + 2 * pad);
  for (var i = 0; i < pad; i++) {
    padded[i] = onset[0] * i / pad;
    padded[pad + n + i] = onset[n - 1] * (pad - 1 - i) / pad;
  }
  padded.setAll(pad, onset);

  var size = 1;
  while (size < 2 * winLength - 1) {
    size <<= 1;
  }
  final fft = Fft(size);
  final re = Float64List(size), im = Float64List(size);
  final mean = Float64List(size); // mean over frames of the power spectrum / energy
  for (var t = 0; t < n; t++) {
    var energy = 0.0;
    for (var i = 0; i < winLength; i++) {
      final v = padded[t + i] * window[i];
      re[i] = v;
      energy += v * v;
    }
    re.fillRange(winLength, size, 0.0);
    im.fillRange(0, size, 0.0);
    fft.forward(re, im);
    final scale = energy < _tiny32 ? 1.0 : 1.0 / energy;
    for (var k = 0; k < size; k++) {
      mean[k] += (re[k] * re[k] + im[k] * im[k]) * scale;
    }
  }
  // One inverse transform gives the mean of the normalised autocorrelations.
  for (var k = 0; k < size; k++) {
    re[k] = mean[k] / n;
    im[k] = 0.0;
  }
  fft.inverse(re, im);

  var best = 0;
  var bestScore = double.negativeInfinity;
  for (var lag = 1; lag < winLength; lag++) {
    final bpm = 60.0 * _frameRate / lag;
    if (bpm >= 320.0) continue;
    final offset = (math.log(bpm) - math.log(startBpm)) / math.ln2;
    final value = re[lag] < 0 ? 0.0 : re[lag];
    final score = math.log(1 + 1e6 * value) - 0.5 * offset * offset;
    if (score > bestScore) {
      bestScore = score;
      best = lag;
    }
  }
  return best == 0 ? 0.0 : 60.0 * _frameRate / best;
}

/// librosa.beat.beat_track(onset_envelope=...), with tightness 100 and trimming.
Beats beatTrack(Float64List onset, {double tightness = 100.0}) {
  final n = onset.length;
  var any = false;
  for (final v in onset) {
    if (v != 0) {
      any = true;
      break;
    }
  }
  if (!any || n < 2) return Beats(0.0, const []);
  final tempo = estimateTempo(onset);
  if (tempo <= 0) return Beats(0.0, const []);
  final period = roundHalfEven(_frameRate * 60.0 / tempo);

  // Onsets normalised by their standard deviation.
  var mean = 0.0;
  for (final v in onset) {
    mean += v;
  }
  mean /= n;
  var variance = 0.0;
  for (final v in onset) {
    variance += (v - mean) * (v - mean);
  }
  final std = math.sqrt(variance / (n - 1));
  final normalised = Float64List(n);
  for (var i = 0; i < n; i++) {
    normalised[i] = onset[i] / (std + _tiny32);
  }

  // Local score: the envelope smoothed by a Gaussian about a beat wide.
  final k = 2 * period + 1;
  final gaussian = Float64List(k);
  for (var i = 0; i < k; i++) {
    final x = (i - period) * 32.0 / period;
    gaussian[i] = math.exp(-0.5 * x * x);
  }
  final localScore = Float64List(n);
  var localMax = double.negativeInfinity;
  for (var i = 0; i < n; i++) {
    var sum = 0.0;
    final from = math.max(0, i + k ~/ 2 - n + 1);
    final to = math.min(i + k ~/ 2, k);
    for (var j = from; j < to; j++) {
      sum += gaussian[j] * normalised[i + k ~/ 2 - j];
    }
    localScore[i] = sum;
    if (sum > localMax) localMax = sum;
  }

  // Dynamic programme: each frame's best predecessor about one period back.
  final backlink = Int32List(n);
  final cumScore = Float64List(n);
  final scoreThreshold = 0.01 * localMax;
  final logPeriod = math.log(period);
  var firstBeat = true;
  final nearest = roundHalfEven(period / 2);
  for (var i = 0; i < n; i++) {
    var bestScore = double.negativeInfinity;
    var location = -1;
    for (var loc = i - nearest; loc > i - 2 * period - 1; loc--) {
      if (loc < 0) break;
      final gap = math.log(i - loc) - logPeriod;
      final score = cumScore[loc] - tightness * gap * gap;
      if (score > bestScore) {
        bestScore = score;
        location = loc;
      }
    }
    cumScore[i] = location >= 0 ? localScore[i] + bestScore : localScore[i];
    if (firstBeat && localScore[i] < scoreThreshold) {
      backlink[i] = -1;
    } else {
      backlink[i] = location;
      firstBeat = false;
    }
  }

  // The last beat: the last local maximum of the cumulative score that is at least half the median one.
  final isMax = List<bool>.filled(n, false);
  for (var i = 1; i < n - 1; i++) {
    isMax[i] = cumScore[i] > cumScore[i - 1] && cumScore[i] >= cumScore[i + 1];
  }
  isMax[n - 1] = cumScore[n - 1] > cumScore[n - 2];
  final maxima = Float64List(n);
  var count = 0;
  for (var i = 0; i < n; i++) {
    if (isMax[i]) maxima[count++] = cumScore[i];
  }
  final threshold = count == 0 ? double.nan : 0.5 * medianInPlace(maxima, count);
  var tail = n - 1;
  for (var i = n - 1; i >= 0; i--) {
    if (isMax[i] && cumScore[i] >= threshold) {
      tail = i;
      break;
    }
  }

  final isBeat = List<bool>.filled(n, false);
  for (var i = tail; i >= 0; i = backlink[i]) {
    isBeat[i] = true;
  }

  // Trim weak beats from both ends.
  final atBeats = <double>[for (var i = 0; i < n; i++) if (isBeat[i]) localScore[i]];
  const hann5 = [0.0, 0.5, 1.0, 0.5, 0.0];
  var squares = 0.0;
  final full = atBeats.length + 4; // length of the full convolution
  var kept = 0;
  for (var m = 2; m < full && m < n + 2; m++) {
    var value = 0.0;
    for (var j = 0; j < 5; j++) {
      final source = m - j;
      if (source >= 0 && source < atBeats.length) value += hann5[j] * atBeats[source];
    }
    squares += value * value;
    kept++;
  }
  final trimBelow = kept == 0 ? 0.0 : 0.5 * math.sqrt(squares / kept);
  for (var i = 0; i < n && localScore[i] <= trimBelow; i++) {
    isBeat[i] = false;
  }
  for (var i = n - 1; i >= 0 && localScore[i] <= trimBelow; i--) {
    isBeat[i] = false;
  }

  return Beats(tempo, [for (var i = 0; i < n; i++) if (isBeat[i]) i]);
}
