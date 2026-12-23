/// Find where a few seconds of microphone audio sit inside a known recording.
///
/// Port of the PoC's livechords/fingerprint.py. Landmark fingerprints, the scheme Shazam made
/// famous: take the strongest peaks of the spectrogram, hash pairs of nearby peaks (frequency,
/// frequency step, time step), and look the query's hashes up in the reference. Every true
/// match votes for the same time shift, so the shift with the most votes is the position.
/// Peaks survive noise, room echo, talking and small speakers far better than the waveform.
///
/// The reference is one song, so the "database" is two sorted arrays.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'dsp/fft.dart';
import 'dsp/resample.dart';
import 'util.dart';

const fpRate = 8000; // everything is matched at 8 kHz mono: the band phones and small speakers share
const fpFft = 512;
const fpHop = 128; // 16 ms: the resolution of a match
const fpFrame = fpHop / fpRate;
const minBin = 8; // ignore rumble below 125 Hz
const peakBins = 25, peakFrames = 11; // (frequency bins, frames) a peak must dominate
const peaksPerSecond = 32;
const fanout = 10; // pairs made from each peak
const dtMin = 2, dtMax = 96; // frames between the peaks of a pair
const dfMax = 63; // bins between them

const minVotes = 12; // votes a shift needs before it is believed
const minRatio = 2.0; // ... and how many times the best unrelated shift it must reach
const nearWindow = 1.0; // seconds around the expected position that count as "where we thought"
const nearRatio = 0.5; // the expected position wins when it has this share of the top votes
const nearMinVotes = 7; // a match where we expected it needs less evidence
const nearMinRatio = 1.5;

const _bins = fpFft ~/ 2 + 1;

class Match {
  Match(this.offset, this.votes, this.runnerUp, this.hashes, {this.expected = false});

  final double offset; // song position of the first query sample, seconds
  final int votes;
  final int runnerUp; // best vote count at an unrelated shift
  final int hashes; // query hashes found in the reference at any shift
  final bool expected; // it is where the caller said the song should be

  bool get confident {
    final (needed, ratio) = expected ? (nearMinVotes, nearMinRatio) : (minVotes, minRatio);
    return votes >= needed && votes >= ratio * math.max(runnerUp, 1);
  }

  /// Well beyond what it takes to be believed.
  bool get strong => confident && votes >= 2 * minVotes;

  @override
  String toString() => 'Match(${offset.toStringAsFixed(3)} s, $votes votes, runner-up $runnerUp, $hashes hashes${expected ? ', expected' : ''})';
}

/// Mono samples at [fpRate].
Float32List toFpRate(Float32List samples, int sampleRate) =>
    sampleRate == fpRate ? samples : resampleTo(samples, sampleRate, fpRate);

/// Log-magnitude STFT as frames x 257 bins, row after row.
Float32List spectrogram(Float32List x) {
  if (x.length < fpFft) return Float32List(0);
  final frames = (x.length - fpFft) ~/ fpHop + 1;
  final window = hannSymmetric(fpFft);
  final fft = Fft(fpFft);
  final re = Float64List(fpFft), im = Float64List(fpFft);
  final out = Float32List(frames * _bins);
  for (var f = 0; f < frames; f++) {
    final start = f * fpHop;
    for (var i = 0; i < fpFft; i++) {
      re[i] = x[start + i] * window[i];
      im[i] = 0.0;
    }
    fft.forward(re, im);
    final base = f * _bins;
    for (var b = 0; b < _bins; b++) {
      out[base + b] = 20 * math.log(math.sqrt(re[b] * re[b] + im[b] * im[b]) + 1e-6) / math.ln10;
    }
  }
  return out;
}

/// (frame, bin) of the strongest local maxima, about [peaksPerSecond] of them, sorted by frame.
(Int32List, Int32List) findPeaks(Float32List spec) {
  final frames = spec.length ~/ _bins;
  if (frames == 0) return (Int32List(0), Int32List(0));
  const neg = double.negativeInfinity;
  // Flatten the average spectrum first, so a boomy room or a tinny speaker picks the same peaks.
  final flat = Float32List(spec.length);
  for (var b = 0; b < _bins; b++) {
    if (b < minBin || b == _bins - 1) {
      for (var f = 0; f < frames; f++) {
        flat[f * _bins + b] = neg;
      }
      continue;
    }
    var mean = 0.0;
    for (var f = 0; f < frames; f++) {
      mean += spec[f * _bins + b];
    }
    mean /= frames;
    for (var f = 0; f < frames; f++) {
      flat[f * _bins + b] = spec[f * _bins + b] - mean;
    }
  }
  // Largest value in the box around each cell: along frequency, then along time.
  final byBin = Float32List(spec.length);
  const halfBins = peakBins ~/ 2, halfFrames = peakFrames ~/ 2;
  for (var f = 0; f < frames; f++) {
    final base = f * _bins;
    for (var b = 0; b < _bins; b++) {
      var top = neg;
      final from = math.max(0, b - halfBins), to = math.min(_bins - 1, b + halfBins);
      for (var k = from; k <= to; k++) {
        final v = flat[base + k];
        if (v > top) top = v;
      }
      byBin[base + b] = top;
    }
  }

  // Peaks in bin-then-frame order, as numpy.nonzero lists them.
  final peakFrame = <int>[], peakBin = <int>[];
  final strength = <double>[];
  for (var b = minBin; b < _bins - 1; b++) {
    for (var f = 0; f < frames; f++) {
      final value = flat[f * _bins + b];
      if (value == neg) continue;
      var top = neg;
      final from = math.max(0, f - halfFrames), to = math.min(frames - 1, f + halfFrames);
      for (var k = from; k <= to; k++) {
        final v = byBin[k * _bins + b];
        if (v > top) top = v;
      }
      if (top == value) {
        peakFrame.add(f);
        peakBin.add(b);
        strength.add(value);
      }
    }
  }

  // Keep the strongest peaks of every second, so quiet passages are covered too.
  final block = roundHalfEven(1 / fpFrame);
  final order = List<int>.generate(peakFrame.length, (i) => i);
  order.sort((a, b) {
    final byBlock = (peakFrame[a] ~/ block).compareTo(peakFrame[b] ~/ block);
    if (byBlock != 0) return byBlock;
    final byStrength = strength[b].compareTo(strength[a]);
    return byStrength != 0 ? byStrength : a.compareTo(b);
  });
  final kept = <int>[];
  var rank = 0;
  for (var i = 0; i < order.length; i++) {
    if (i > 0 && peakFrame[order[i]] ~/ block != peakFrame[order[i - 1]] ~/ block) rank = 0;
    if (rank < peaksPerSecond) kept.add(order[i]);
    rank++;
  }
  kept.sort((a, b) {
    final byFrame = peakFrame[a].compareTo(peakFrame[b]);
    return byFrame != 0 ? byFrame : peakBin[a].compareTo(peakBin[b]);
  });
  return (
    Int32List.fromList([for (final i in kept) peakFrame[i]]),
    Int32List.fromList([for (final i in kept) peakBin[i]]),
  );
}

int _lowerBound(Int32List sorted, int value) {
  var lo = 0, hi = sorted.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] < value) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

int _upperBound(Int32List sorted, int value) {
  var lo = 0, hi = sorted.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] <= value) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// (hash, anchor frame) for pairs of nearby peaks.
(Int32List, Int32List) landmarks(Int32List frames, Int32List bins) {
  final hashes = <int>[], anchors = <int>[];
  for (var i = 0; i < frames.length; i++) {
    final lo = _lowerBound(frames, frames[i] + dtMin);
    final hi = _upperBound(frames, frames[i] + dtMax);
    var made = 0;
    for (var j = lo; j < hi && made < fanout; j++) {
      final df = bins[j] - bins[i];
      if (df.abs() > dfMax) continue;
      hashes.add((bins[i] << 14) | ((df + 64) << 7) | (frames[j] - frames[i]));
      anchors.add(frames[i]);
      made++;
    }
  }
  return (Int32List.fromList(hashes), Int32List.fromList(anchors));
}

(Int32List, Int32List) fingerprint(Float32List samples, int sampleRate) {
  final (frames, bins) = findPeaks(spectrogram(toFpRate(samples, sampleRate)));
  return landmarks(frames, bins);
}

/// Something that can say where a few seconds of audio sit in a recording.
abstract interface class Locator {
  Match? locate(Float32List samples, int sampleRate, {double? near});
}

/// The landmarks of one recording, ready to be searched.
class ReferenceIndex implements Locator {
  ReferenceIndex._(this.duration, this.hashes, this.anchors);

  factory ReferenceIndex(Float32List samples, int sampleRate) {
    final x = toFpRate(samples, sampleRate);
    final (hashes, anchors) = fingerprint(x, fpRate);
    final order = List<int>.generate(hashes.length, (i) => i)
      ..sort((a, b) {
        final byHash = hashes[a].compareTo(hashes[b]);
        return byHash != 0 ? byHash : a.compareTo(b);
      });
    return ReferenceIndex._(
      x.length / fpRate,
      Int32List.fromList([for (final i in order) hashes[i]]),
      Int32List.fromList([for (final i in order) anchors[i]]),
    );
  }

  final double duration;
  final Int32List hashes; // sorted
  final Int32List anchors; // frame of each hash's first peak

  /// Where the query starts in the recording, or null when nothing lines up.
  ///
  /// [near] is where the caller expects the answer. When that position has a fair share of the
  /// top votes it wins: identical audio repeated in a song (a looped chorus) would otherwise be
  /// a coin toss between the copies.
  @override
  Match? locate(Float32List samples, int sampleRate, {double? near}) {
    final (queryHashes, queryAnchors) = fingerprint(samples, sampleRate);
    if (queryHashes.isEmpty || hashes.isEmpty) return null;
    final shifts = <int>[];
    for (var i = 0; i < queryHashes.length; i++) {
      final lo = _lowerBound(hashes, queryHashes[i]);
      final hi = _upperBound(hashes, queryHashes[i]);
      for (var j = lo; j < hi; j++) {
        shifts.add(anchors[j] - queryAnchors[i]);
      }
    }
    final total = shifts.length;
    if (total == 0) return null;

    var base = shifts[0], top = shifts[0];
    for (final s in shifts) {
      if (s < base) base = s;
      if (s > top) top = s;
    }
    final size = top - base + 1;
    final histogram = Int32List(size);
    for (final s in shifts) {
      histogram[s - base]++;
    }
    final votes = Int32List(size); // a match may straddle two frames
    for (var i = 0; i < size; i++) {
      votes[i] = histogram[i] + (i > 0 ? histogram[i - 1] : 0) + (i + 1 < size ? histogram[i + 1] : 0);
    }
    var peak = 0;
    for (var i = 1; i < size; i++) {
      if (votes[i] > votes[peak]) peak = i;
    }

    if (near != null) {
      final a = math.max(0, roundHalfEven((near - nearWindow) / fpFrame) - base);
      final b = math.min(size, roundHalfEven((near + nearWindow) / fpFrame) - base + 1);
      if (b > a) {
        var local = a;
        for (var i = a + 1; i < b; i++) {
          if (votes[i] > votes[local]) local = i;
        }
        if (votes[local] >= minVotes && votes[local] >= nearRatio * votes[peak]) peak = local;
      }
    }

    final guard = roundHalfEven(0.5 / fpFrame); // shifts this close belong to the same match
    var runnerUp = 0;
    for (var i = 0; i < size; i++) {
      if (i >= peak - guard && i <= peak + guard) continue;
      if (votes[i] > runnerUp) runnerUp = votes[i];
    }

    final a = math.max(0, peak - 1), b = math.min(size, peak + 2);
    var weight = 0, weighted = 0;
    for (var i = a; i < b; i++) {
      weight += histogram[i];
      weighted += histogram[i] * i;
    }
    final centre = weight > 0 ? weighted / weight : peak.toDouble();
    final offset = (centre + base) * fpFrame;
    final expected = near != null && (offset - near).abs() <= nearWindow;
    return Match(offset, votes[peak], runnerUp, total, expected: expected);
  }
}
