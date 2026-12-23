/// librosa.feature.chroma_cqt(y, sr=22050, hop_length=512, bins_per_octave=36, tuning=...):
/// a constant-Q transform over seven octaves from C1, folded into twelve pitch classes.
///
/// As in librosa, the top octave is analysed at the full rate and each octave below it on a
/// signal downsampled by two, so every octave uses the same 36 filters and a 1024-point FFT.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../chords.dart';
import 'fft.dart';
import 'resample.dart';
import 'separate.dart';

const binsPerOctave = 36;
const cqtOctaves = 7;
const cqtBins = binsPerOctave * cqtOctaves;
const _c1 = 32.70319566257483; // librosa.note_to_hz('C1')
const _sparsity = 0.01;

class _Filters {
  _Filters(this.nFft, this.index, this.re, this.im, this.scale);
  final int nFft;
  final List<Int32List> index; // FFT bins each filter keeps
  final List<Float64List> re, im; // its response at those bins
  final Float64List scale; // 1 / sqrt(filter length)
}

/// The 36 filters of one octave in the frequency domain (librosa's __vqt_filter_fft), for an
/// octave whose lowest bin sits at [lowest] Hz when sampled at [rate].
_Filters _octaveFilters(double lowest, double rate) {
  final ratio = math.pow(2.0, 2.0 / binsPerOctave).toDouble();
  final alpha = (ratio - 1) / (ratio + 1);
  final q = 1.0 / alpha;
  final freqs = [for (var k = 0; k < binsPerOctave; k++) lowest * math.pow(2.0, k / binsPerOctave)];
  final lengths = [for (final f in freqs) q * rate / f];
  var nFft = 1;
  while (nFft < lengths.first) {
    nFft <<= 1;
  }
  final fft = Fft(nFft);
  final re = Float64List(nFft), im = Float64List(nFft);
  final half = nFft ~/ 2 + 1;
  final mags = Float64List(half), sorted = Float64List(half);
  final index = <Int32List>[], outRe = <Float64List>[], outIm = <Float64List>[];
  final scale = Float64List(binsPerOctave);
  for (var k = 0; k < binsPerOctave; k++) {
    final length = lengths[k];
    final lo = -(length / 2).ceil(), hi = (length / 2).floor();
    final n = hi - lo;
    final window = hannPeriodic(n);
    var windowSum = 0.0;
    for (final w in window) {
      windowSum += w;
    }
    re.fillRange(0, nFft, 0.0);
    im.fillRange(0, nFft, 0.0);
    final pad = (nFft - n) ~/ 2;
    final gain = length / nFft / windowSum;
    final omega = 2 * math.pi * freqs[k] / rate;
    for (var j = 0; j < n; j++) {
      final phase = (lo + j) * omega;
      re[pad + j] = math.cos(phase) * window[j] * gain;
      im[pad + j] = math.sin(phase) * window[j] * gain;
    }
    fft.forward(re, im);
    // Keep the strongest bins: everything but the weakest 1% of the summed magnitude.
    var total = 0.0;
    for (var f = 0; f < half; f++) {
      mags[f] = math.sqrt(re[f] * re[f] + im[f] * im[f]);
      sorted[f] = mags[f];
      total += mags[f];
    }
    sorted.sort();
    var threshold = sorted[0];
    var cumulative = 0.0;
    for (var f = 0; f < half; f++) {
      cumulative += sorted[f] / total;
      if (cumulative >= _sparsity) {
        threshold = sorted[f];
        break;
      }
    }
    final keep = [for (var f = 0; f < half; f++) if (mags[f] >= threshold) f];
    index.add(Int32List.fromList(keep));
    outRe.add(Float64List.fromList([for (final f in keep) re[f]]));
    outIm.add(Float64List.fromList([for (final f in keep) im[f]]));
    scale[k] = 1.0 / math.sqrt(length);
  }
  return _Filters(nFft, index, outRe, outIm, scale);
}

Float64List? _halfbandTaps;

/// Half the sample rate, scaled by sqrt(2) as librosa does between octaves. librosa uses
/// soxr here; this filter (flat to 0.4 of the input Nyquist, 100 dB down from 0.6) gives the
/// same result in the bands the transform reads afterwards.
Float32List halve(Float32List x) {
  const taps = 67, centre = taps ~/ 2;
  final h = _halfbandTaps ??= firwinKaiser(taps, 0.5, 0.1102 * (100 - 8.7));
  final n = x.length;
  final out = Float32List((n + 1) ~/ 2);
  const gain = math.sqrt2;
  final safeFrom = (centre + 1) ~/ 2, safeTo = (n - centre) ~/ 2;
  for (var m = 0; m < out.length; m++) {
    final at = 2 * m;
    var sum = h[centre] * x[at];
    if (m >= safeFrom && m < safeTo) {
      for (var d = 1; d <= centre; d += 2) {
        sum += h[centre + d] * (x[at - d] + x[at + d]);
      }
    } else {
      for (var d = 1; d <= centre; d += 2) {
        final a = at - d, b = at + d;
        sum += h[centre + d] * ((a >= 0 ? x[a] : 0.0) + (b < n ? x[b] : 0.0));
      }
    }
    out[m] = sum * gain;
  }
  return out;
}

/// Chroma of [y] (mono, [analysisRate]): 12 rows (C..B), one column per [hopLength] samples,
/// each column scaled so its largest value is 1. [tuning] is in fractions of a CQT bin.
/// When [cqt] is given it is filled with the 252 magnitude rows of the transform itself.
Matrix chromaCqt(Float32List y, double tuning, {List<Float32List>? cqt}) {
  final fmin = _c1 * math.pow(2.0, tuning / binsPerOctave);
  final filters = _octaveFilters(fmin * math.pow(2.0, cqtOctaves - 1), analysisRate.toDouble());
  final nFft = filters.nFft, half = nFft ~/ 2;

  // Frames every octave can supply.
  var frames = 1 << 62;
  for (var i = 0, length = y.length, hop = hopLength; i < cqtOctaves; i++) {
    frames = math.min(frames, 1 + length ~/ hop);
    length = (length + 1) ~/ 2;
    hop ~/= 2;
  }

  final chroma = zeros(12, frames);
  if (cqt != null) {
    cqt
      ..clear()
      ..addAll(List.generate(cqtBins, (_) => Float32List(frames)));
  }
  final fft = Fft(nFft);
  final re = Float64List(nFft), im = Float64List(nFft);
  var signal = y;
  var hop = hopLength;
  for (var octave = 0; octave < cqtOctaves; octave++) {
    final length = signal.length;
    final firstBin = cqtBins - binsPerOctave * (octave + 1);
    for (var t = 0; t < frames; t++) {
      final start = t * hop - half;
      for (var i = 0; i < nFft; i++) {
        final n = start + i;
        re[i] = n >= 0 && n < length ? signal[n] : 0.0;
        im[i] = 0.0;
      }
      fft.forward(re, im);
      for (var k = 0; k < binsPerOctave; k++) {
        final index = filters.index[k];
        final fr = filters.re[k], fi = filters.im[k];
        var sumRe = 0.0, sumIm = 0.0;
        for (var j = 0; j < index.length; j++) {
          final f = index[j];
          final a = fr[j], b = fi[j], c = re[f], d = im[f];
          sumRe += a * c - b * d;
          sumIm += a * d + b * c;
        }
        final magnitude = math.sqrt(sumRe * sumRe + sumIm * sumIm) * filters.scale[k];
        // Three bins per semitone, centred on it: the bin below, the bin on, the bin above.
        chroma[((k + 1) ~/ 3) % 12][t] += magnitude;
        if (cqt != null) cqt[firstBin + k][t] = magnitude;
      }
    }
    if (octave < cqtOctaves - 1) {
      signal = halve(signal);
      hop ~/= 2;
    }
  }

  for (var t = 0; t < frames; t++) {
    var top = 0.0;
    for (var c = 0; c < 12; c++) {
      if (chroma[c][t] > top) top = chroma[c][t];
    }
    if (top < 2.2250738585072014e-308) continue;
    for (var c = 0; c < 12; c++) {
      chroma[c][t] /= top;
    }
  }
  return chroma;
}
