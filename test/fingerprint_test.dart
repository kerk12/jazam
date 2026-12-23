// Fingerprint matching on synthetic audio: a random melody of short notes.
// Port of the PoC's tests/test_fingerprint.py.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/dsp/fft.dart';
import 'package:jazam/core/fingerprint.dart';

const sr = 16000;

/// Overlapping notes at random pitches: plenty of distinct spectral peaks, never repeating.
Float32List melody(double seconds, int seed, [int rate = sr]) {
  final rng = math.Random(seed);
  final out = Float32List((seconds * rate).toInt());
  final note = (0.25 * rate).toInt();
  final envelope = hannSymmetric(note);
  for (var start = 0; start < out.length - note; start += (0.08 * rate).toInt()) {
    final freq = 200 + 3300 * rng.nextDouble();
    for (var i = 0; i < note; i++) {
      out[start + i] += 0.3 * envelope[i] * math.sin(2 * math.pi * freq * i / rate);
    }
  }
  return out;
}

Float32List cut(Float32List audio, double start, {double seconds = 8.0, int rate = sr}) =>
    audio.sublist((start * rate).toInt(), ((start + seconds) * rate).toInt());

void main() {
  late Float32List audio;
  late ReferenceIndex index;
  setUpAll(() {
    audio = melody(60, 1);
    index = ReferenceIndex(audio, sr);
  });

  test('peaks are spread over time', () {
    final (frames, bins) = findPeaks(spectrogram(melody(10, 3, fpRate)));
    final perSecond = List<int>.filled(11, 0);
    for (final f in frames) {
      perSecond[f * 128 ~/ fpRate]++;
    }
    expect(perSecond.sublist(0, 9).reduce(math.min), greaterThanOrEqualTo(10));
    expect(bins.reduce(math.min), greaterThanOrEqualTo(8));
  });

  for (final start in [0.0, 3.21, 17.5, 41.337, 51.9]) {
    test('locates clean cut at $start', () {
      final match = index.locate(cut(audio, start), sr);
      expect(match, isNotNull);
      expect(match!.confident, isTrue);
      expect((match.offset - start).abs(), lessThan(0.02));
    });
  }

  test('locates noisy quiet cut', () {
    final rng = math.Random(5);
    final query = cut(audio, 22.4);
    final noise = Float32List(query.length);
    var signalPower = 0.0, noisePower = 0.0;
    for (var i = 0; i < query.length; i++) {
      // Box-Muller
      noise[i] = math.sqrt(-2 * math.log(1 - rng.nextDouble())) * math.cos(2 * math.pi * rng.nextDouble());
      signalPower += query[i] * query[i];
      noisePower += noise[i] * noise[i];
    }
    final gain = math.sqrt(signalPower / noisePower); // 0 dB SNR
    final mixed = Float32List.fromList([for (var i = 0; i < query.length; i++) 0.1 * (query[i] + gain * noise[i])]);
    final match = index.locate(mixed, sr);
    expect(match, isNotNull);
    expect(match!.confident, isTrue);
    expect((match.offset - 22.4).abs(), lessThan(0.03));
  });

  test('locates at other sample rates', () {
    final query = cut(audio, 30.0);
    final count = (query.length * 44100 / sr).ceil();
    final upsampled = Float32List(count);
    for (var i = 0; i < count; i++) {
      final x = i * sr / 44100;
      final at = x.floor();
      final next = math.min(at + 1, query.length - 1);
      upsampled[i] = at >= query.length - 1 ? query.last : query[at] + (x - at) * (query[next] - query[at]);
    }
    final match = index.locate(upsampled, 44100);
    expect(match, isNotNull);
    expect(match!.confident, isTrue);
    expect((match.offset - 30.0).abs(), lessThan(0.03));
  });

  test('other audio is not a confident match', () {
    final match = index.locate(melody(8, 99), sr);
    expect(match == null || !match.confident, isTrue);
  });

  test('silence gives nothing', () {
    final match = index.locate(Float32List(8 * sr), sr);
    expect(match == null || !match.confident, isTrue);
  });

  test('near picks the expected copy of repeated audio', () {
    final block = melody(10, 7);
    final repeated = Float32List.fromList([...block, ...block, ...block]); // the same 10 s three times
    final threeTimes = ReferenceIndex(repeated, sr);
    final query = cut(block, 2.0, seconds: 6.0);
    for (final expected in [2.0, 12.0, 22.0]) {
      final match = threeTimes.locate(query, sr, near: expected + 0.3);
      expect(match, isNotNull);
      expect((match!.offset - expected).abs(), lessThan(0.03));
    }
    expect(threeTimes.locate(query, sr)!.confident, isFalse); // without a hint the copies tie
  });
}
