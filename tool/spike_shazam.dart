// Go/no-go probe: does Shazam accept a signature made in Dart?
//
//   dart run tool/spike_shazam.dart <wav> [start seconds] [window seconds]
//
// Sends a cut of a recording, no mic. The offset Shazam returns should be near the cut's start.
import 'dart:io';
import 'dart:typed_data';

import 'package:jazam/core/dsp/resample.dart';
import 'package:jazam/core/shazam.dart';
import 'package:jazam/core/wav.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/spike_shazam.dart <wav> [start] [window]');
    exit(2);
  }
  final start = args.length > 1 ? double.parse(args[1]) : 60.0;
  final window = args.length > 2 ? double.parse(args[2]) : 8.0;
  final audio = await readWavMono(args[0]);
  final from = (start * audio.sampleRate).round();
  final to = (from + window * audio.sampleRate).round().clamp(0, audio.samples.length);
  final cut = Float32List.sublistView(audio.samples, from, to);
  final watch = Stopwatch()..start();
  final pcm = toPcm16(resampleTo(cut, audio.sampleRate, shazamSampleRate));
  final signature = makeSignature(pcm);
  stdout.writeln('signature: ${signature.peakCount} peaks from ${signature.numberSamples} samples '
      'in ${watch.elapsedMilliseconds} ms (bands ${signature.bands.map((b) => b.length).join('/')})');
  final shazam = ShazamClient();
  watch.reset();
  final track = await shazam.recognize(pcm);
  if (track == null) {
    stdout.writeln('no match (${watch.elapsedMilliseconds} ms)');
    shazam.close();
    exit(1);
  }
  stdout.writeln('match in ${watch.elapsedMilliseconds} ms: ${track.artist} - ${track.title} (key ${track.key})');
  stdout.writeln('offset ${track.offset.toStringAsFixed(2)} s for a cut starting at ${start.toStringAsFixed(2)} s '
      '(difference ${(track.offset - start).toStringAsFixed(2)} s), time skew ${track.timeSkew}');
  watch.reset();
  final url = await shazam.link(track);
  stdout.writeln('link in ${watch.elapsedMilliseconds} ms: $url');
  shazam.close();
}
