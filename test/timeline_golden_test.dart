// The Dart analysis against librosa's, stage by stage, on whole songs.
// The reference arrays come from tool/export_goldens.py (run with the PoC's Python).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/timeline.dart';
import 'package:jazam/core/wav.dart';

const songs = ['hwZNL7QVJjE', 'Nuanwn3v-2I', 'wn_-vS_ybdg'];

Float32List floats(dynamic base64Text) => base64Decode(base64Text as String).buffer.asFloat32List();

double cosine(List<double> a, List<double> b) {
  var ab = 0.0, aa = 0.0, bb = 0.0;
  for (var i = 0; i < a.length; i++) {
    ab += a[i] * b[i];
    aa += a[i] * a[i];
    bb += b[i] * b[i];
  }
  return aa == 0 || bb == 0 ? (aa == bb ? 1.0 : 0.0) : ab / math.sqrt(aa * bb);
}

double maxAbsDiff(List<double> a, List<double> b) {
  var worst = 0.0;
  for (var i = 0; i < a.length; i++) {
    worst = math.max(worst, (a[i] - b[i]).abs());
  }
  return worst;
}

void main() {
  for (final song in songs) {
    final audio = File('test/goldens/local/$song.wav');
    final golden = File('test/goldens/timeline_$song.json');
    test('timeline of $song matches librosa', skip: audio.existsSync() && golden.existsSync() ? false : 'run tool/export_goldens.py', () async {
      final g = jsonDecode(await golden.readAsString()) as Map<String, dynamic>;
      final wav = await readWavMono(audio.path);
      expect(wav.sampleRate, analysisRate);
      expect(wav.samples.length, g['samples']);

      final trace = TimelineTrace()..keepCqt = true;
      final clock = Stopwatch()..start();
      final timeline = buildTimeline(wav.samples, trace: trace);
      final elapsed = clock.elapsedMilliseconds;
      final frames = g['frames'] as int;
      final report = StringBuffer('$song (${timeline.duration.toStringAsFixed(0)} s) in $elapsed ms ${trace.milliseconds}\n');

      // Harmonic part (HPSS).
      final harmonicAt = g['harmonic_at'] as int;
      final harmonic = floats(g['harmonic']);
      final harmonicDiff = maxAbsDiff(harmonic, trace.harmonic.sublist(harmonicAt, harmonicAt + harmonic.length));
      final rms = floats(g['rms']);
      final rmsDiff = maxAbsDiff(rms, trace.frameRms);
      report.writeln('  harmonic excerpt max diff ${harmonicDiff.toStringAsExponential(2)}, frame rms max diff ${rmsDiff.toStringAsExponential(2)}');
      expect(harmonicDiff, lessThan(1e-4));
      expect(rmsDiff, lessThan(1e-4));

      // Onset strength of the percussive part.
      final onset = floats(g['onset']);
      expect(trace.onsetEnvelope.length, onset.length);
      final onsetDiff = maxAbsDiff(onset, trace.onsetEnvelope);
      report.writeln('  onset envelope max diff ${onsetDiff.toStringAsExponential(2)} (peak ${onset.reduce(math.max).toStringAsFixed(2)})');
      expect(onsetDiff, lessThan(0.05));

      // Tempo and beats.
      final beatFrames = [for (final f in g['beat_frames'] as List) f as int];
      var near = 0;
      for (final f in beatFrames) {
        if (trace.beatFrames.any((mine) => (mine - f).abs() <= 1)) near++;
      }
      report.writeln('  tempo ${timeline.tempo.toStringAsFixed(3)} vs ${(g['tempo'] as num).toStringAsFixed(3)}; beats ${trace.beatFrames.length} vs ${beatFrames.length}, $near within one frame, identical: ${trace.beatFrames.join(',') == beatFrames.join(',')}');
      expect(timeline.tempo, closeTo(g['tempo'] as num, 1e-6));
      expect(near / beatFrames.length, greaterThanOrEqualTo(0.95));
      expect((trace.beatFrames.length - beatFrames.length).abs(), lessThanOrEqualTo(beatFrames.length ~/ 20));

      // Tuning, the transform itself and the frame chroma.
      report.writeln('  tuning ${trace.tuning} vs ${g['tuning']}');
      expect(trace.tuning, closeTo(g['tuning'] as num, 1e-9));
      final cqt = floats(g['cqt']);
      final cqtFrames = [for (final f in g['cqt_frames'] as List) f as int];
      for (var i = 0; i < cqtFrames.length; i++) {
        final theirs = cqt.sublist(i * 252, (i + 1) * 252);
        final mine = [for (var b = 0; b < 252; b++) trace.cqt![b][cqtFrames[i]].toDouble()];
        final peak = theirs.reduce(math.max);
        report.writeln('  cqt frame ${cqtFrames[i]}: cosine ${cosine(theirs, mine).toStringAsFixed(6)}, max diff ${(maxAbsDiff(theirs, mine) / peak).toStringAsExponential(2)} of peak');
        expect(cosine(theirs, mine), greaterThan(0.999));
      }
      expect(trace.frameChroma[0].length, frames);
      final chroma = floats(g['chroma']);
      var worstFrame = 1.0, meanFrame = 0.0;
      for (var t = 0; t < frames; t++) {
        final c = cosine([for (var p = 0; p < 12; p++) chroma[p * frames + t]], [for (var p = 0; p < 12; p++) trace.frameChroma[p][t]]);
        worstFrame = math.min(worstFrame, c);
        meanFrame += c / frames;
      }
      report.writeln('  frame chroma cosine: mean ${meanFrame.toStringAsFixed(6)}, worst ${worstFrame.toStringAsFixed(6)}');
      expect(meanFrame, greaterThan(0.999));

      // Key, and the per-beat values the alignment uses.
      expect(timeline.key, g['key']);
      final bounds = [for (final b in g['bounds'] as List) b as int];
      if (trace.bounds.join(',') == bounds.join(',')) {
        final beatChroma = floats(g['beat_chroma']);
        final n = bounds.length - 1;
        var worst = 1.0;
        for (var i = 0; i < n; i++) {
          worst = math.min(worst, cosine([for (var p = 0; p < 12; p++) beatChroma[p * n + i]], [for (var p = 0; p < 12; p++) timeline.chroma[p][i]]));
        }
        final decoded = [for (final v in g['decoded'] as List) v as String];
        var same = 0;
        for (var i = 0; i < n; i++) {
          if (decoded[i] == timeline.decoded[i]) same++;
        }
        report.writeln('  beat chroma worst cosine ${worst.toStringAsFixed(6)}; decoded chords equal on $same of $n beats; beat rms max diff ${maxAbsDiff(floats(g['beat_rms']), timeline.rms).toStringAsExponential(2)}');
        expect(worst, greaterThanOrEqualTo(0.98));
        expect(same / n, greaterThanOrEqualTo(0.95));
      } else {
        report.writeln('  beat grids differ: per-beat comparison skipped');
      }
      printOnFailure(report.toString());
      // ignore: avoid_print
      print(report);
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
