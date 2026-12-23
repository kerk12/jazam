import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/pipeline.dart';
import 'package:jazam/core/wav.dart';

import 'align_test.dart' as synthetic;
import 'fingerprint_test.dart' show melody;

void main() {
  test('a fitting sheet is used, with both chord sets named', () {
    final (timeline, _) = synthetic.makeTimeline(synthetic.song, 2);
    final sheet = synthetic.makeSheet(capo: 2, credit: 'by hand');
    final choice = chooseChords(sheet, null, timeline, source: 'My sheets');
    expect(choice.fromSheet, isTrue);
    expect(choice.analysis.engine, 'sheet');
    expect(choice.notes, ('My sheets \u{b7} as written (capo 2)', 'My sheets \u{b7} sounding pitch'));
    expect(choice.message, startsWith('Chords from My sheets (by hand, capo 2), placed on'));
    expect(choice.message, contains('transposed +2'));
    expect(choice.analysis.extendedSegments, isNotNull);
  });

  test('a sheet that does not fit falls back to the decoded chords', () {
    final (timeline, _) = synthetic.makeTimeline(synthetic.song, 0);
    final choice = chooseChords(synthetic.wrongSheet(), null, timeline);
    expect(choice.fromSheet, isFalse);
    expect(choice.analysis.engine, 'librosa');
    expect(choice.message, contains('does not fit'));
    expect(chooseChords(null, 'none was found', timeline).message, endsWith('from the audio: none was found'));
    expect(chooseChords(null, null, timeline).message, 'Using chords decoded from the audio');
  });

  test('a recording is analysed and indexed in another isolate', () async {
    final dir = Directory.systemTemp.createTempSync('jazam_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final audio = melody(20, 4, 44100);
    final wav = File('${dir.path}/melody.wav')..writeAsBytesSync(encodeWavMono16(toPcm16(audio), 44100));
    final stages = <String>[];
    final recording = await analyseWavInIsolate(wav.path, onStage: stages.add);
    expect(recording.timeline.duration, closeTo(20.0, 0.01));
    expect(recording.index, isNotNull);
    expect(stages, containsAll(['Decoding audio', 'Tracking beats', 'Computing chroma', 'Fingerprinting the recording']));
    final cut = Float32List.sublistView(audio, 5 * 44100, 11 * 44100);
    final match = recording.index!.locate(cut, 44100);
    expect(match!.confident, isTrue);
    expect(match.offset, closeTo(5.0, 0.03));
    // With a cached timeline only the index is built.
    final again = await analyseWavInIsolate(wav.path, cached: recording.timeline);
    expect(again.milliseconds.containsKey('separate'), isFalse);
    expect(again.index!.hashes.length, recording.index!.hashes.length);
  });
}
