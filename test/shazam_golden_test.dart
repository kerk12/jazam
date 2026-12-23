// The Dart Shazam signature against the one shazamio's own generator makes of the same audio.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/shazam.dart';
import 'package:jazam/core/wav.dart';

void main() {
  final golden = File('test/goldens/shazam_signature.json');
  final cut = File('test/goldens/local/shazam_cut.wav');
  // Not peak for peak: shazamio's generator works in single precision and starts its first
  // frames differently, so a few borderline peaks fall on the other side. Shazam itself is the
  // judge of the signature (tool/spike_shazam.dart); this guards the algorithm against drift.
  test('signature peaks are shazamio_core\'s, within rounding', skip: golden.existsSync() && cut.existsSync() ? false : 'run tool/export_goldens.py', () async {
    final g = jsonDecode(await golden.readAsString()) as Map<String, dynamic>;
    final audio = await readWavMono(cut.path);
    expect(audio.sampleRate, shazamSampleRate);
    final mine = makeSignature(toPcm16(audio.samples));
    final theirs = ShazamSignature.decodeUri(g['uri'] as String);
    expect(mine.numberSamples, theirs.numberSamples);
    var shared = 0, total = 0;
    for (var band = 0; band < theirs.bands.length; band++) {
      // Same FFT pass and same frequency bin (the fraction of a bin is where rounding shows).
      final a = {for (final p in mine.bands[band]) '${p.fftPass} ${p.bin ~/ 64}'};
      final b = {for (final p in theirs.bands[band]) '${p.fftPass} ${p.bin ~/ 64}'};
      shared += a.intersection(b).length;
      total += b.length;
      // ignore: avoid_print
      print('band $band: mine ${a.length}, theirs ${b.length}, shared ${a.intersection(b).length}');
    }
    expect((mine.peakCount - theirs.peakCount).abs(), lessThanOrEqualTo(theirs.peakCount ~/ 20));
    expect(shared / total, greaterThanOrEqualTo(0.9));
    // The encoding round-trips, and Shazam's own header check accepts it.
    expect(ShazamSignature.decodeUri(mine.uri).peakCount, mine.peakCount);
  });
}
