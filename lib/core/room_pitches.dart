/// How strongly each of the twelve notes sounds in the room, for the wheel on the listening
/// screen. A rough picture that moves with the music; the chords are worked out elsewhere.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'dsp/fft.dart';

const roomWindow = 0.512; // seconds of audio per look: 8192 samples at 16 kHz
const _low = 130.0, _high = 2100.0; // C3 to C7: below, neighbouring notes share a bin
const _quietDb = -60.0, _loudDb = -40.0; // the level goes from nothing to full between these

final _ffts = <int, (Fft, Float64List)>{};

/// Twelve levels in 0..1 by pitch class, the strongest note at 1 in a loud room.
Float64List roomPitches(Float32List samples, int sampleRate) {
  final levels = Float64List(12);
  if (samples.length < 512) return levels;
  var size = 512;
  while (size * 2 <= samples.length) {
    size *= 2;
  }
  final (fft, window) = _ffts.putIfAbsent(size, () => (Fft(size), hannPeriodic(size)));
  final re = Float64List(size), im = Float64List(size);
  final from = samples.length - size;
  var power = 0.0;
  for (var i = 0; i < size; i++) {
    final v = samples[from + i];
    power += v * v;
    re[i] = v * window[i];
  }
  final loudness = ((10 * math.log(power / size + 1e-12) / math.ln10 - _quietDb) / (_loudDb - _quietDb)).clamp(0.0, 1.0);
  if (loudness == 0) return levels;

  fft.forward(re, im);
  final hz = sampleRate / size;
  for (var k = (_low / hz).ceil(); k <= math.min(_high / hz, size / 2 - 1); k++) {
    final note = 69 + 12 * math.log(k * hz / 440) / math.ln2; // as a MIDI number
    levels[note.round() % 12] += re[k] * re[k] + im[k] * im[k];
  }
  final top = levels.reduce(math.max);
  if (top <= 0) return levels;
  for (var p = 0; p < 12; p++) {
    levels[p] = math.sqrt(levels[p] / top) * loudness;
  }
  return levels;
}
