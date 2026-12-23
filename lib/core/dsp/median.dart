import 'dart:typed_data';

/// scipy.ndimage.median_filter along one axis with mode='reflect', by a sliding sorted window.
class SlidingMedian {
  SlidingMedian(this.size)
      : assert(size.isOdd),
        _half = size ~/ 2,
        _window = Float64List(size);

  final int size;
  final int _half;
  final Float64List _window;

  /// out[i] = median of x[i - size/2 .. i + size/2], edges mirrored (d c b a | a b c d | d c b a).
  void filter(Float64List x, int n, Float64List out) {
    if (n == 0) return;
    final w = _window;
    final size = this.size, half = _half;
    final period = 2 * n;
    int reflect(int i) {
      i %= period;
      return i < n ? i : period - 1 - i;
    }

    for (var j = 0; j < size; j++) {
      final v = x[reflect(j - half)];
      var q = j;
      while (q > 0 && w[q - 1] > v) {
        w[q] = w[q - 1];
        q--;
      }
      w[q] = v;
    }
    for (var i = 0; i < n; i++) {
      out[i] = w[half];
      if (i + 1 == n) break;
      final old = x[reflect(i - half)];
      final next = x[reflect(i + 1 + half)];
      if (old == next) continue;
      // Find the outgoing value, then slide its neighbours over it until the new one fits.
      var lo = 0, hi = size - 1;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (w[mid] < old) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      var q = lo;
      if (next > old) {
        while (q + 1 < size && w[q + 1] < next) {
          w[q] = w[q + 1];
          q++;
        }
      } else {
        while (q > 0 && w[q - 1] > next) {
          w[q] = w[q - 1];
          q--;
        }
      }
      w[q] = next;
    }
  }
}

/// Median of a list (the mean of the two middle values when the count is even). Sorts [values].
double medianInPlace(Float64List values, [int? count]) {
  final n = count ?? values.length;
  if (n == 0) return double.nan;
  final view = count == null ? values : Float64List.sublistView(values, 0, n);
  view.sort();
  return n.isOdd ? view[n ~/ 2] : 0.5 * (view[n ~/ 2 - 1] + view[n ~/ 2]);
}
