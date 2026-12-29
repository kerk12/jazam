// A song from a link or a file, played as the room. Shazam names it, the pipeline finds a
// recording and checks it against that room, and the sync loop follows it to the end. Shows
// which uploads were tried and how well the place was kept, without a phone. Needs ffmpeg on
// the PATH, and asks Shazam and YouTube for real.
//
//   dart run tool/room.dart <link | YouTube video id | audio file> [--start S] [--noise DB] [--fresh]
//
//   --start S    where in the song Listen is pressed, in seconds (40)
//   --noise DB   a small speaker, echoes, and noise this many dB below the music (0: as loud)
//   --fresh      forget which recording the song had last time
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:jazam/core/capture.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/dsp/resample.dart';
import 'package:jazam/core/identify.dart';
import 'package:jazam/core/pipeline.dart';
import 'package:jazam/core/shazam.dart';
import 'package:jazam/core/song_provider.dart';
import 'package:jazam/core/tracker.dart';
import 'package:jazam/core/wav.dart';
import 'package:jazam/core/youtube.dart';

import 'sheet.dart' show ffmpegToWav;

const rate = 16000; // of the made-up microphone
const prepareSeconds = 20.0; // the room plays on while a phone gets the first recording ...
const anotherSeconds = 10.0; // ... and each one after it

/// What a phone hears of [music]: a small speaker, a room with echoes, and noise [db] below it.
Float32List inRoom(Float32List music, double db) {
  final thin = Float32List(music.length); // no bass, below 300 Hz
  final alpha = 1 / (1 + 2 * math.pi * 300 / rate);
  var before = 0.0, out = 0.0;
  for (var i = 0; i < music.length; i++) {
    out = alpha * (out + music[i] - before);
    before = music[i];
    thin[i] = out;
  }
  const echoes = [(0.023, 0.5), (0.061, 0.35), (0.117, 0.25), (0.211, 0.15)]; // seconds late, share
  final heard = Float32List(music.length);
  var power = 0.0;
  for (var i = 0; i < music.length; i++) {
    var value = thin[i].toDouble();
    for (final (late, share) in echoes) {
      final from = i - (late * rate).round();
      if (from >= 0) value += share * thin[from];
    }
    heard[i] = value;
    power += value * value;
  }
  final noise = math.sqrt(power / math.max(1, music.length)) / math.pow(10, db / 20);
  final random = math.Random(1);
  for (var i = 0; i < heard.length; i++) {
    // Three throws are close enough to a bell curve, with a deviation of a half.
    heard[i] += noise * 2 * (random.nextDouble() + random.nextDouble() + random.nextDouble() - 1.5);
  }
  return heard;
}

Future<void> main(List<String> arguments) async {
  final args = [...arguments];
  String? option(String name) {
    final at = args.indexOf(name);
    if (at < 0) return null;
    final value = args[at + 1];
    args.removeRange(at, at + 2);
    return value;
  }

  final start = double.parse(option('--start') ?? '40');
  final noise = double.tryParse(option('--noise') ?? '');
  final fresh = args.remove('--fresh');
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/room.dart <link | video id | audio file> [--start S] [--noise DB] [--fresh]');
    exit(2);
  }

  final songs = YoutubeProvider();
  final shazam = ShazamClient();
  final pipeline = SongPipeline(cacheDir: 'build/host_cache', decodeToWav: ffmpegToWav, songProviders: [songs]);
  try {
    // The room.
    final source = args.single;
    var playing = source, input = source;
    if (!File(source).existsSync()) {
      final id = videoId(source);
      if (id == null) throw StateError('"$source" is neither a file nor a link to a video');
      final found = await songs.find(SongRequest(link: Uri.parse('https://youtu.be/$id')));
      if (found == null) throw StateError('There is no video at $source');
      playing = found.title;
      final kept = File('build/room/$id.wav');
      if (!kept.existsSync()) {
        stderr.writeln('  Downloading what the room plays');
        final folder = await Directory('build/room/$id').create(recursive: true);
        await ffmpegToWav(await songs.download(found, folder.path), kept.path);
        await folder.delete(recursive: true);
      }
      input = kept.path;
    } else if (!source.toLowerCase().endsWith('.wav')) {
      input = '${(await Directory('build/room').create(recursive: true)).path}/file.wav';
      await ffmpegToWav(source, input);
    }
    final audio = await readWavMono(input);
    var room = audio.sampleRate == rate ? audio.samples : resampleTo(audio.samples, audio.sampleRate, rate);
    if (noise != null) room = inRoom(room, noise);
    final length = room.length / rate;
    stdout.writeln('Room       $playing (${fmtTime(length)}), from ${fmtTime(start)}${noise == null ? '' : ', noise ${noise.toStringAsFixed(0)} dB below the music'}');

    // The clock of this run is the place in what the room plays.
    var now = start;
    final capture = MicCapture(sampleRate: rate, clock: () => now);
    var played = (start * rate).round();
    void play(double until) {
      final end = math.min(room.length, (until * rate).round());
      while (played < end) {
        final block = math.min(rate ~/ 10, end - played);
        now = (played + block) / rate;
        capture.add(Float32List.sublistView(room, played, played + block));
        played += block;
      }
      now = until;
    }

    // Shazam, on clips as long as the app's last ones.
    SongMatch? match;
    for (var attempt = 1; attempt <= 3 && match == null; attempt++) {
      play(now + (attempt == 1 ? maxWindow : retryEvery));
      if (attempt > 1) await Future<void>.delayed(const Duration(seconds: 4)); // Shazam refuses a hurry
      final (clip, first) = capture.readLast(maxWindow);
      final track = await shazam.recognize(toPcm16(clip));
      final skew = track == null ? '' : '${(track.timeSkew * 100).toStringAsFixed(2)}%';
      if (track == null) {
        stdout.writeln('Shazam     no match at ${fmtTime(now - maxWindow)}');
      } else if (track.timeSkew.abs() > maxSkew) {
        stdout.writeln('Shazam     ${track.artist} - ${track.title} at another speed ($skew): not believed');
      } else {
        final link = await shazam.link(track);
        match = SongMatch(
            title: track.title,
            artist: track.artist,
            key: track.key,
            offset: track.offset,
            at: capture.frameTime(first),
            timeSkew: track.timeSkew,
            window: maxWindow,
            attempts: attempt,
            link: link);
        stdout.writeln('Shazam     ${track.artist} - ${track.title}, at ${fmtTime(track.offset)} in the song (speed off by $skew)');
        stdout.writeln('           lists ${link ?? 'no recording'}');
      }
    }
    if (match == null) {
      stdout.writeln('Not named: there is nothing to follow.');
      return;
    }

    // The recording.
    if (fresh) pipeline.recordings.forget(match.key);
    final remembered = pipeline.recordings.usedFor(match.key)?.$2;
    if (remembered != null) stdout.writeln('Remembered ${remembered.title} (${remembered.link})');
    play(now + prepareSeconds);
    final song = await pipeline.prepareMatch(
      match,
      inRoom: (index) {
        final verdict = roomHas(capture, index);
        if (verdict == false) play(now + anotherSeconds);
        return verdict;
      },
      onNote: (line) => stdout.writeln('           $line'),
      onStage: (stage) {
        if (!stage.endsWith('%)')) stderr.writeln('  $stage');
      },
    );
    final heard = switch (song.heard) { true => 'heard in the room', false => 'NOT heard in the room', null => 'not checked' };
    stdout.writeln('Recording  ${song.track.source?.title ?? song.track.title} (${song.track.source?.link}): $heard');

    // Following, as the app does: a match every two seconds.
    final tracker = SyncTracker(clock: () => now)
      ..setAnchor(match.offset, at: match.at, source: 'shazam', heardAt: match.at + match.window);
    final loop = SyncLoop(capture, song.index!, tracker)..prime();
    final results = <String, int>{loop.lastResult: 1};
    final ahead = <double>[]; // the recording's place minus the room's, whenever it was heard
    var steps = 1, lost = 0.0, was = '';
    void report() {
      final place = tracker.position(now)! - now;
      final state = '${loop.lastResult}${tracker.locked ? '' : ', lost'}';
      if (loop.lastResult != 'no match') ahead.add(place);
      if (state != was) {
        final votes = loop.lastMatch == null ? '' : ', ${loop.lastMatch!.votes} votes';
        final by = place.abs() < 0.005 ? 'level with the room' : '${place.abs().toStringAsFixed(2)} s ${place < 0 ? 'behind' : 'ahead of'} the room';
        stdout.writeln('  ${fmtTime(now).padLeft(5)}  $state$votes, recording $by');
      }
      was = state;
    }

    stdout.writeln('Sync');
    report();
    while (now + loop.interval < length) {
      play(now + loop.interval);
      loop.step();
      steps++;
      results[loop.lastResult] = (results[loop.lastResult] ?? 0) + 1;
      if (!tracker.locked) lost += loop.interval;
      report();
    }
    ahead.sort();
    final usual = ahead.isEmpty ? 0.0 : ahead[ahead.length ~/ 2];
    final off = ahead.where((place) => (place - usual).abs() > 0.1).length;
    stdout.writeln('Summary    $steps steps: ${[for (final entry in results.entries) '${entry.value} ${entry.key}'].join(', ')}; '
        'lost for ${lost.toStringAsFixed(0)} s; ${tracker.jumps} jumps; '
        '$off of ${ahead.length} matches more than 0.1 s from the usual place');
  } finally {
    songs.close();
    shazam.close();
  }
}
