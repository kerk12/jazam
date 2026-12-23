import 'dart:math' as math;
import 'dart:typed_data';

/// Modified Bessel function of the first kind, order zero.
double besselI0(double x) {
  var sum = 1.0, term = 1.0;
  final half = x / 2;
  for (var k = 1; k < 200; k++) {
    term *= (half / k) * (half / k);
    sum += term;
    if (term < 1e-18 * sum) break;
  }
  return sum;
}

/// scipy.signal.firwin(numtaps, cutoff, window=('kaiser', beta)): a low-pass with unit gain at DC.
/// cutoff is a fraction of the Nyquist frequency.
Float64List firwinKaiser(int numtaps, double cutoff, double beta) {
  final h = Float64List(numtaps);
  final alpha = 0.5 * (numtaps - 1);
  final i0Beta = besselI0(beta);
  var sum = 0.0;
  for (var n = 0; n < numtaps; n++) {
    final m = n - alpha;
    final x = math.pi * cutoff * m;
    final sinc = x == 0 ? 1.0 : math.sin(x) / x;
    final r = alpha == 0 ? 0.0 : m / alpha;
    final window = besselI0(beta * math.sqrt(math.max(0.0, 1 - r * r))) / i0Beta;
    h[n] = cutoff * sinc * window;
    sum += h[n];
  }
  for (var n = 0; n < numtaps; n++) {
    h[n] /= sum;
  }
  return h;
}

/// scipy.signal.resample_poly(x, up, down) with its default Kaiser(5.0) filter and zero padding.
Float32List resamplePoly(Float32List x, int up, int down) {
  final g = up.gcd(down);
  up ~/= g;
  down ~/= g;
  if (up == 1 && down == 1) return Float32List.fromList(x);
  final nIn = x.length;
  final total = nIn * up;
  final nOut = total ~/ down + (total % down != 0 ? 1 : 0);
  final maxRate = math.max(up, down);
  final halfLen = 10 * maxRate;
  final h = firwinKaiser(2 * halfLen + 1, 1.0 / maxRate, 5.0);
  for (var i = 0; i < h.length; i++) {
    h[i] *= up;
  }
  final nPrePad = down - halfLen % down;
  final nPreRemove = (halfLen + nPrePad) ~/ down;
  final out = Float32List(nOut);
  final taps = h.length;
  for (var j = 0; j < nOut; j++) {
    // Position in the zero-stuffed input that filter tap 0 lines up with.
    final t = (j + nPreRemove) * down - nPrePad;
    if (t < 0) continue;
    var k = t % up; // first tap that falls on a real input sample
    var i = (t - k) ~/ up; // ... and that sample
    if (i >= nIn) {
      final skip = i - (nIn - 1);
      i -= skip;
      k += skip * up;
    }
    var acc = 0.0;
    while (k < taps && i >= 0) {
      acc += h[k] * x[i];
      k += up;
      i--;
    }
    out[j] = acc;
  }
  return out;
}

/// Mono audio at another sample rate.
Float32List resampleTo(Float32List x, int fromRate, int toRate) {
  if (fromRate == toRate) return x;
  final g = fromRate.gcd(toRate);
  return resamplePoly(x, toRate ~/ g, fromRate ~/ g);
}
