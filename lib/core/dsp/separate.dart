/// The first half of the analysis: librosa.effects.hpss, and what the PoC then takes from the two
/// parts. From the percussive part comes the onset strength envelope (for beat tracking); from
/// the harmonic part the tuning estimate and the signal the chroma is computed on.
///
/// Three FFT passes instead of librosa's five: the percussive signal is never built, because
/// with librosa's default masks (which add up to one) it is exactly y - harmonic, and so its
/// spectrum is STFT(y) - STFT(harmonic).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'fft.dart';
import 'median.dart';

const analysisRate = 22050;
const nFft = 2048;
const hopLength = 512;
const nMels = 128;
const _bins = nFft ~/ 2 + 1;
const _tiny32 = 1.1754943508222875e-38; // numpy.finfo(float32).tiny

class Separation {
  Separation(this.harmonic, this.onsetEnvelope, this.tuning);

  /// librosa.effects.hpss(y)[0]
  final Float32List harmonic;

  /// librosa.onset.onset_strength(y=y_percussive), one value per frame
  final Float64List onsetEnvelope;

  /// librosa.estimate_tuning(y=y_harmonic, bins_per_octave=36), in fractions of a CQT bin
  final double tuning;

  int get frames => onsetEnvelope.length;
}

class _MelFilter {
  _MelFilter(this.start, this.weights);
  final int start;
  final Float64List weights;
}

double _hzToMel(double hz) {
  const fSp = 200.0 / 3;
  const minLogHz = 1000.0;
  if (hz < minLogHz) return hz / fSp;
  return minLogHz / fSp + math.log(hz / minLogHz) / (math.log(6.4) / 27.0);
}

double _melToHz(double mel) {
  const fSp = 200.0 / 3;
  const minLogHz = 1000.0;
  const minLogMel = minLogHz / fSp;
  if (mel < minLogMel) return fSp * mel;
  return minLogHz * math.exp((math.log(6.4) / 27.0) * (mel - minLogMel));
}

/// librosa.filters.mel(sr, n_fft, n_mels=128, fmax=sr/2): Slaney scale, area-normalised triangles.
List<_MelFilter> _melFilterbank() {
  final lo = _hzToMel(0), hi = _hzToMel(analysisRate / 2);
  final melF = [for (var i = 0; i < nMels + 2; i++) _melToHz(lo + (hi - lo) * i / (nMels + 1))];
  final filters = <_MelFilter>[];
  for (var m = 0; m < nMels; m++) {
    final lowerWidth = melF[m + 1] - melF[m];
    final upperWidth = melF[m + 2] - melF[m + 1];
    final norm = 2.0 / (melF[m + 2] - melF[m]);
    var start = -1;
    final weights = <double>[];
    for (var k = 0; k < _bins; k++) {
      final f = k * analysisRate / nFft;
      final w = math.max(0.0, math.min((f - melF[m]) / lowerWidth, (melF[m + 2] - f) / upperWidth));
      if (w > 0) {
        if (start < 0) start = k;
        weights.add(w * norm);
      } else if (start >= 0) {
        break;
      }
    }
    filters.add(_MelFilter(start < 0 ? 0 : start, Float64List.fromList(weights)));
  }
  return filters;
}

class _FloatBuffer {
  Float32List _data = Float32List(1 << 16);
  int length = 0;

  void add(double value) {
    if (length == _data.length) {
      final grown = Float32List(_data.length * 2)..setAll(0, _data);
      _data = grown;
    }
    _data[length++] = value;
  }

  double operator [](int i) => _data[i];
}

/// Split mono audio at [analysisRate] and measure what the later stages need.
Separation separate(Float32List y, {void Function(String stage)? onStage}) {
  final length = y.length;
  final frames = 1 + length ~/ hopLength;
  final window = hannPeriodic(nFft);
  final fft = Fft(nFft);
  final fr = Float64List(nFft), fi = Float64List(nFft);
  const half = nFft ~/ 2;

  // 1. STFT of the mix: frame t is centred on sample t * hop, zeros beyond the ends.
  onStage?.call('Separating harmonic and percussive parts');
  final re = Float32List(frames * _bins), im = Float32List(frames * _bins);
  for (var t = 0; t < frames; t++) {
    final start = t * hopLength - half;
    for (var i = 0; i < nFft; i++) {
      final n = start + i;
      fr[i] = n >= 0 && n < length ? y[n] * window[i] : 0.0;
      fi[i] = 0.0;
    }
    fft.forward(fr, fi);
    final base = t * _bins;
    for (var k = 0; k < _bins; k++) {
      re[base + k] = fr[k];
      im[base + k] = fi[k];
    }
  }

  // 2. Harmonic estimate: each bin's magnitude, median-filtered along time.
  final harm = Float32List(frames * _bins);
  final median = SlidingMedian(31);
  final column = Float64List(frames), filtered = Float64List(frames);
  for (var k = 0; k < _bins; k++) {
    for (var t = 0, p = k; t < frames; t++, p += _bins) {
      final a = re[p], b = im[p];
      column[t] = math.sqrt(a * a + b * b);
    }
    median.filter(column, frames, filtered);
    for (var t = 0, p = k; t < frames; t++, p += _bins) {
      harm[p] = filtered[t];
    }
  }

  // 3. Percussive estimate (median along frequency), soft mask, and back to a signal.
  final ola = Float32List(length + nFft);
  final mags = Float64List(_bins), perc = Float64List(_bins);
  for (var t = 0; t < frames; t++) {
    final base = t * _bins;
    for (var k = 0; k < _bins; k++) {
      final a = re[base + k], b = im[base + k];
      mags[k] = math.sqrt(a * a + b * b);
    }
    median.filter(mags, _bins, perc);
    for (var k = 0; k < _bins; k++) {
      final h = harm[base + k];
      final p = perc[k];
      final z = h > p ? h : p;
      double mask;
      if (z < _tiny32) {
        mask = 0.5;
      } else {
        final a = (h / z) * (h / z), b = (p / z) * (p / z);
        mask = a / (a + b);
      }
      final xr = re[base + k] * mask, xi = im[base + k] * mask;
      fr[k] = xr;
      fi[k] = xi;
      if (k > 0 && k < half) {
        fr[nFft - k] = xr;
        fi[nFft - k] = -xi;
      }
    }
    fi[0] = 0;
    fi[half] = 0;
    fft.inverse(fr, fi);
    final start = t * hopLength;
    for (var i = 0; i < nFft; i++) {
      ola[start + i] += fr[i] * window[i];
    }
  }
  final w2 = Float64List(nFft);
  for (var i = 0; i < nFft; i++) {
    w2[i] = window[i] * window[i];
  }
  final harmonic = Float32List(length);
  for (var n = 0; n < length; n++) {
    final p = n + half;
    var sum = 0.0;
    var t = p ~/ hopLength;
    if (t > frames - 1) t = frames - 1;
    for (; t >= 0; t--) {
      final i = p - t * hopLength;
      if (i >= nFft) break;
      sum += w2[i];
    }
    harmonic[n] = sum > _tiny32 ? ola[p] / sum : ola[p];
  }

  // 4. STFT of the harmonic signal. Its magnitude peaks give the tuning; the mix's spectrum
  //    minus it is the percussive spectrum, whose mel power gives the onset envelope.
  onStage?.call('Measuring onsets and tuning');
  final mel = _melFilterbank();
  final melPower = Float32List(frames * nMels);
  final pitches = _FloatBuffer(), pitchMags = _FloatBuffer();
  final spectrum = Float64List(_bins), power = Float64List(_bins);
  const binHz = analysisRate / nFft;
  final kMin = (150.0 / binHz).ceil();
  var kMax = (4000.0 / binHz).ceil() - 1; // frequencies strictly below 4 kHz
  if (kMax > _bins - 2) kMax = _bins - 2;
  for (var t = 0; t < frames; t++) {
    final start = t * hopLength - half;
    for (var i = 0; i < nFft; i++) {
      final n = start + i;
      fr[i] = n >= 0 && n < length ? harmonic[n] * window[i] : 0.0;
      fi[i] = 0.0;
    }
    fft.forward(fr, fi);
    final base = t * _bins;
    var top = 0.0;
    for (var k = 0; k < _bins; k++) {
      final hr = fr[k], hi = fi[k];
      final s = math.sqrt(hr * hr + hi * hi);
      spectrum[k] = s;
      if (s > top) top = s;
      final pr = re[base + k] - hr, pi = im[base + k] - hi;
      power[k] = pr * pr + pi * pi;
    }
    final melBase = t * nMels;
    for (var m = 0; m < nMels; m++) {
      final filter = mel[m];
      final weights = filter.weights;
      var sum = 0.0;
      for (var j = 0, k = filter.start; j < weights.length; j++, k++) {
        sum += weights[j] * power[k];
      }
      melPower[melBase + m] = sum;
    }
    // librosa.piptrack: spectral peaks, refined by a parabola through their neighbours.
    final floor = 0.1 * top;
    for (var k = kMin; k <= kMax; k++) {
      final centre = spectrum[k];
      if (centre <= floor || centre <= spectrum[k - 1] || centre < spectrum[k + 1]) continue;
      final plus = spectrum[k + 1], minus = spectrum[k - 1];
      final a = plus + minus - 2.0 * centre;
      final b = 0.5 * (plus - minus);
      final shift = b.abs() < a.abs() ? -b / a : 0.0;
      pitches.add((k + shift) * binHz);
      pitchMags.add(centre + 0.5 * b * shift);
    }
  }

  return Separation(harmonic, onsetStrength(melPower, frames), _tuning(pitches, pitchMags));
}

/// librosa.onset.onset_strength from a mel power spectrogram (frames x [nMels], row per frame).
Float64List onsetStrength(Float32List melPower, int frames) {
  // power_to_db with top_db=80
  final db = Float32List(melPower.length);
  var top = double.negativeInfinity;
  for (var i = 0; i < melPower.length; i++) {
    final v = melPower[i];
    final d = 10.0 * math.log(v < 1e-10 ? 1e-10 : v) / math.ln10;
    db[i] = d;
    if (d > top) top = d;
  }
  final floor = top - 80.0;
  for (var i = 0; i < db.length; i++) {
    if (db[i] < floor) db[i] = floor;
  }
  // Mean over bands of the positive first difference; shifted to the frame centres (lag + n_fft/2 hops).
  final envelope = Float64List(frames);
  const shift = 1 + nFft ~/ (2 * hopLength);
  for (var t = shift; t < frames; t++) {
    final now = (t - shift + 1) * nMels, before = (t - shift) * nMels;
    var sum = 0.0;
    for (var m = 0; m < nMels; m++) {
      final d = db[now + m] - db[before + m];
      if (d > 0) sum += d;
    }
    envelope[t] = sum / nMels;
  }
  return envelope;
}

/// librosa.estimate_tuning's second half: the most common deviation of the stronger half of
/// the peaks from a 36-bins-per-octave grid on A440.
double _tuning(_FloatBuffer pitches, _FloatBuffer mags) {
  final n = pitches.length;
  if (n == 0) return 0.0;
  final sorted = Float64List(n);
  for (var i = 0; i < n; i++) {
    sorted[i] = mags[i];
  }
  final threshold = medianInPlace(sorted);
  const bins = 100;
  final counts = Int32List(bins);
  double edge(int j) => j == bins ? 0.5 : -0.5 + j * (1.0 / bins);
  // librosa does this arithmetic in single precision. The histogram is often nearly flat, so
  // the rounding decides which bin wins; each step is rounded here the same way.
  final single = Float32List(1);
  double round32(double v) {
    single[0] = v;
    return single[0];
  }

  for (var i = 0; i < n; i++) {
    if (mags[i] < threshold) continue;
    final octaves = round32(math.log(round32(pitches[i] / 27.5)) / math.ln2);
    var residual = round32(36.0 * octaves);
    residual -= residual.floorToDouble();
    if (residual >= 0.5) residual -= 1.0;
    var index = ((residual + 0.5) * bins).floor();
    if (index >= bins) index = bins - 1;
    if (index < 0) index = 0;
    if (residual < edge(index) && index > 0) {
      index--;
    } else if (index < bins - 1 && residual >= edge(index + 1)) {
      index++;
    }
    counts[index]++;
  }
  var best = 0;
  for (var j = 1; j < bins; j++) {
    if (counts[j] > counts[best]) best = j;
  }
  return edge(best);
}
