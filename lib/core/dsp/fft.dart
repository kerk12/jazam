import 'dart:math' as math;
import 'dart:typed_data';

/// In-place radix-2 FFT of one fixed power-of-two size.
class Fft {
  Fft(this.n)
      : assert(n > 1 && (n & (n - 1)) == 0, 'size must be a power of two'),
        _cos = Float64List(n ~/ 2),
        _sin = Float64List(n ~/ 2),
        _rev = Int32List(n) {
    for (var i = 0; i < n ~/ 2; i++) {
      _cos[i] = math.cos(2 * math.pi * i / n);
      _sin[i] = math.sin(2 * math.pi * i / n);
    }
    var bits = 0;
    while ((1 << bits) < n) {
      bits++;
    }
    for (var i = 0; i < n; i++) {
      var r = 0;
      for (var b = 0; b < bits; b++) {
        if ((i & (1 << b)) != 0) r |= 1 << (bits - 1 - b);
      }
      _rev[i] = r;
    }
  }

  final int n;
  final Float64List _cos, _sin;
  final Int32List _rev;

  /// X[k] = sum x[n] e^(-2 pi i k n / N), in place.
  void forward(Float64List re, Float64List im) => _run(re, im, false);

  /// The inverse of [forward], including the 1/N scale.
  void inverse(Float64List re, Float64List im) {
    _run(re, im, true);
    final scale = 1.0 / n;
    for (var i = 0; i < n; i++) {
      re[i] *= scale;
      im[i] *= scale;
    }
  }

  void _run(Float64List re, Float64List im, bool inverse) {
    final n = this.n;
    final rev = _rev, cos = _cos, sin = _sin;
    for (var i = 0; i < n; i++) {
      final j = rev[i];
      if (j > i) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    for (var size = 2; size <= n; size <<= 1) {
      final half = size >> 1;
      final step = n ~/ size;
      for (var start = 0; start < n; start += size) {
        var k = 0;
        final end = start + half;
        for (var j = start; j < end; j++) {
          final wr = cos[k];
          final wi = inverse ? sin[k] : -sin[k];
          final xr = re[j + half], xi = im[j + half];
          final tr = xr * wr - xi * wi;
          final ti = xr * wi + xi * wr;
          final ar = re[j], ai = im[j];
          re[j + half] = ar - tr;
          im[j + half] = ai - ti;
          re[j] = ar + tr;
          im[j] = ai + ti;
          k += step;
        }
      }
    }
  }
}

/// Periodic Hann window, as scipy.signal.get_window('hann', n) gives it.
Float64List hannPeriodic(int n) {
  final w = Float64List(n);
  for (var i = 0; i < n; i++) {
    w[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  return w;
}

/// Symmetric Hann window, as numpy.hanning(n) gives it.
Float64List hannSymmetric(int n) {
  final w = Float64List(n);
  if (n == 1) {
    w[0] = 1;
    return w;
  }
  for (var i = 0; i < n; i++) {
    w[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1));
  }
  return w;
}
