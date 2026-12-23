// The PoC's spike S4 (--offline): 8 s cuts degraded like a room (small speaker, echo, noise as
// loud as the music) must be found in the recording within 50 ms, 95% of the time. The cuts
// come from tool/export_goldens.py, with where the Python fingerprint put each one.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/fingerprint.dart';
import 'package:jazam/core/wav.dart';

void main() {
  const song = 'hwZNL7QVJjE';
  final golden = File('test/goldens/sync_$song.json');
  final audio = File('test/goldens/local/$song.wav');
  test('degraded cuts are located like the PoC locates them', skip: golden.existsSync() && audio.existsSync() ? false : 'run tool/export_goldens.py', () async {
    final g = jsonDecode(await golden.readAsString()) as Map<String, dynamic>;
    final reference = await readWavMono(audio.path);
    final clock = Stopwatch()..start();
    final index = ReferenceIndex(reference.samples, reference.sampleRate);
    final indexMs = clock.elapsedMilliseconds;
    var hashSum = 0, anchorSum = 0;
    for (var i = 0; i < index.hashes.length; i++) {
      hashSum += index.hashes[i];
      anchorSum += index.anchors[i];
    }

    final cuts = g['cuts'] as List;
    var within = 0, likePython = 0, confident = 0, pythonWithin = 0, matchMicros = 0;
    for (final cut in cuts) {
      final query = await readWavMono('test/goldens/local/${cut['file']}');
      final start = (cut['start'] as num).toDouble();
      clock.reset();
      final match = index.locate(query.samples, query.sampleRate);
      matchMicros += clock.elapsedMicroseconds;
      final theirs = (cut['offset'] as num?)?.toDouble();
      if (theirs != null && (theirs - start).abs() <= 0.05) pythonWithin++;
      if (match == null) continue;
      if ((match.offset - start).abs() <= 0.05) within++;
      if (match.confident) confident++;
      if (theirs != null && (match.offset - theirs).abs() <= 0.016) likePython++;
    }
    // ignore: avoid_print
    print('index: ${index.hashes.length} landmarks (PoC ${g['landmarks']}) in $indexMs ms; '
        '$within of ${cuts.length} room cuts within 50 ms (PoC $pythonWithin), $confident confident, '
        '$likePython within one frame of the PoC; ${matchMicros ~/ cuts.length ~/ 1000} ms per match');
    expect(index.hashes.length, g['landmarks']);
    expect(hashSum, g['hash_sum']);
    expect(anchorSum, g['anchor_sum']);
    expect(within / cuts.length, greaterThanOrEqualTo(0.95));
    expect(likePython / cuts.length, greaterThanOrEqualTo(0.95));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
