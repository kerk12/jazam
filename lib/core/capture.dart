/// Microphone capture: a ring buffer of recent audio with a clock time for every frame.
///
/// Port of the PoC's livechords/capture.py, without the audio device: whoever owns the
/// microphone calls [add] with each block as it arrives.
///
/// Sync needs to know when each sample was heard, not when the app got round to reading it.
/// Each block gives one estimate of "frame 0 was captured at clock time X"; blocks can arrive
/// late but never early, so the earliest estimate is the truth and later ones only show
/// scheduling jitter.
library;

import 'dart:math' as math;
import 'dart:typed_data';

const driftLeak = 1e-3; // seconds per second the frame clock may slide later, to follow real clock drift

typedef Clock = double Function();

final Stopwatch _watch = Stopwatch()..start();

/// Seconds on a clock that never jumps.
double monotonicClock() => _watch.elapsedMicroseconds / 1e6;

class MicCapture {
  MicCapture({this.sampleRate = 16000, double seconds = 30.0, Clock? clock, this.latency = 0.0})
      : _clock = clock ?? monotonicClock,
        _buffer = Float32List((sampleRate * seconds).toInt());

  final int sampleRate;

  /// Delay between sound reaching the microphone and its block being handed over, beyond the
  /// block's own length. Used when a block comes without its own capture time.
  final double latency;

  final Clock _clock;
  final Float32List _buffer;
  int _total = 0; // frames received so far
  double? _origin; // clock time at which frame 0 was captured
  int overflows = 0;

  int get totalFrames => _total;

  /// Take the next block. [age] is how long ago its first frame was captured, when the audio
  /// system knows; [dropped] says frames were lost before it, which voids the old frame clock.
  void add(Float32List block, {double? age, bool dropped = false}) {
    final now = _clock();
    final frames = block.length;
    final origin = now - (age ?? frames / sampleRate + latency) - _total / sampleRate;
    final known = _origin;
    if (known == null || origin < known || dropped) {
      _origin = origin;
      if (dropped) overflows++;
    } else {
      _origin = known + math.min(origin - known, driftLeak * frames / sampleRate);
    }

    final size = _buffer.length;
    final from = math.max(0, frames - size); // only the newest fit
    final count = frames - from;
    final start = (_total + from) % size;
    final head = math.min(count, size - start);
    _buffer.setRange(start, start + head, block, from);
    _buffer.setRange(0, count - head, block, from + head);
    _total += frames;
  }

  /// (the most recent audio, index of its first frame)
  (Float32List, int) readLast(double seconds) {
    final size = _buffer.length;
    final count = math.min((seconds * sampleRate).toInt(), math.min(_total, size));
    final end = _total % size;
    final data = Float32List(count);
    for (var i = 0; i < count; i++) {
      data[i] = _buffer[(end - count + i) % size];
    }
    return (data, _total - count);
  }

  /// Clock time at which a frame was captured.
  double frameTime(int frame) {
    final origin = _origin;
    return origin == null ? _clock() : origin + frame / sampleRate;
  }

  /// RMS of the most recent audio in dBFS (-120 when silent or empty).
  double levelDb([double seconds = 0.5]) {
    final (data, _) = readLast(seconds);
    if (data.isEmpty) return -120.0;
    var sum = 0.0;
    for (final v in data) {
      sum += v * v;
    }
    return 20 * math.log(math.sqrt(sum / data.length) + 1e-6) / math.ln10;
  }
}
