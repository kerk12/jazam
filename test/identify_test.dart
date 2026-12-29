// Naming the song against a made-up Shazam: what is reported, and when it gives up.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/listening.dart';
import 'package:jazam/core/capture.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/identify.dart';
import 'package:jazam/core/room_pitches.dart';
import 'package:jazam/core/shazam.dart';

class FakeShazam implements ShazamClient {
  FakeShazam(this.answers);
  final List<ShazamTrack? Function()> answers; // one per lookup
  final List<int> clips = []; // seconds of audio in each

  @override
  Future<ShazamTrack?> recognize(Int16List samples16k) async {
    clips.add(samples16k.length ~/ shazamSampleRate);
    return answers[clips.length - 1]();
  }

  @override
  Future<Uri?> link(ShazamTrack track) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ShazamTrack song() => ShazamTrack(key: '1', title: 'Song', artist: 'Artist', offset: 42, timeSkew: 0, raw: const {});

/// Notes at [frequencies], one second.
Float32List tone(List<double> frequencies, {double level = 0.1}) => Float32List.fromList([
      for (var i = 0; i < 16000; i++)
        level * frequencies.fold(0.0, (sum, hz) => sum + math.sin(2 * math.pi * hz * i / 16000)) / math.max(1, frequencies.length),
    ]);

/// Runs identify() on [sound], a second of audio every few milliseconds.
Future<(SongMatch?, List<String>)> run(FakeShazam shazam, {Float32List? sound, int attempts = maxAttempts}) async {
  final capture = MicCapture();
  final feed = Timer.periodic(const Duration(milliseconds: 5), (_) => capture.add(sound ?? tone([440])));
  final heard = <String>[];
  try {
    final match = await identify(capture, client: shazam, attempts: attempts, onProgress: (p) => heard.add('${p.hearing.name} ${p.attempt}'));
    return (match, heard);
  } finally {
    feed.cancel();
  }
}

void main() {
  test('reports every attempt until the song is named', () async {
    final shazam = FakeShazam([() => null, () => throw Exception('no network'), () => throw TimeoutException('slow'), song]);
    final (match, heard) = await run(shazam);
    expect(match!.title, 'Song');
    expect(match.attempts, 4);
    expect(heard, ['listening 1', 'asking 1', 'noMatch 1', 'asking 2', 'failed 2', 'asking 3', 'slow 3', 'asking 4']);
    expect(shazam.clips, [5, 8, 12, 12]);
  });

  test('a match at another speed is not believed', () async {
    ShazamTrack skewed(double skew) =>
        ShazamTrack(key: '2', title: 'Other', artist: 'Someone', offset: 7, timeSkew: skew, raw: const {});
    final problems = <String>[];
    final capture = MicCapture();
    final feed = Timer.periodic(const Duration(milliseconds: 5), (_) => capture.add(tone([440])));
    addTearDown(feed.cancel);
    final match = await identify(capture, client: FakeShazam([() => skewed(0.016), () => skewed(-0.02), () => skewed(0.005)]),
        onProgress: (p) {
      if (p.problem != null) problems.add('${p.hearing.name} ${p.attempt}: ${p.problem}');
    });
    expect((match!.title, match.attempts), ('Other', 3));
    expect(problems, ['noMatch 1: Someone - Other at another speed (1.6%) is not believed', 'noMatch 2: Someone - Other at another speed (-2.0%) is not believed']);
  });

  test('does not ask about silence, and gives up in the end', () async {
    final shazam = FakeShazam([]);
    final (match, heard) = await run(shazam, sound: Float32List(16000), attempts: 3);
    expect(match, isNull);
    expect(heard, ['listening 1', 'quiet 1', 'quiet 2', 'quiet 3']);
  });

  test('gives up early when no try gets through', () async {
    Never offline() => throw Exception('no network');
    final (match, heard) = await run(FakeShazam([offline, offline, offline]));
    expect(match, isNull);
    expect(heard.last, 'failed 3');
    final (later, _) = await run(FakeShazam([() => null, offline, offline, offline, song]));
    expect(later!.attempts, 5);
  });

  test('the status says what is going on', () {
    String status(Hearing hearing, int attempt) => listeningStatus(IdentifyProgress(hearing, attempt));
    expect(status(Hearing.listening, 1), 'Hearing the first few seconds');
    expect(status(Hearing.asking, 1), 'Asking Shazam');
    expect(status(Hearing.noMatch, 1), 'No match yet, still listening');
    expect(status(Hearing.asking, 2), 'Asking Shazam with a longer clip');
    expect(status(Hearing.noMatch, 3), 'Still listening');
    expect(status(Hearing.asking, 4), 'Still listening');
    expect(status(Hearing.quiet, 5), contains('Waiting for sound'));
    expect(status(Hearing.slow, 2), contains('slow'));
    expect(status(Hearing.failed, 4), contains('could not be reached'));
  });

  test('the three tries fill one after the other', () {
    expect(triesDone(0), [0, 0, 0]);
    expect(triesDone(6.5), [1, 0.5, 0]);
    expect(triesDone(40), [1, 1, 1]);
  });

  test('the notes in the room', () {
    final levels = roomPitches(tone([220, 277.18, 329.63]), 16000); // A major
    final loudest = [for (var p = 0; p < 12; p++) p]..sort((a, b) => levels[b].compareTo(levels[a]));
    expect({for (final p in loudest.take(3)) pitches[p]}, {'A', 'C#', 'E'});
    expect(levels[loudest[0]], closeTo(1, 1e-9));
    expect(levels[loudest[3]], lessThan(0.2));
    expect(roomPitches(tone([220], level: 1e-4), 16000).every((level) => level == 0), isTrue); // as good as silent
    expect(roomPitches(Float32List(0), 16000), hasLength(12));
  });
}
