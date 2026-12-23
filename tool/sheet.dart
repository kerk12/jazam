// The PoC's "poc.py --source URL --sheet", in Dart on this computer: no microphone, no app.
// Downloads the recording, analyses it, places the chords on it and prints the timed chord
// sheet. Needs ffmpeg on the PATH to decode (the app uses the phone's own decoder instead).
//
//   dart run tool/sheet.dart <link | YouTube video id | audio file | words to search for>
//       [--artist A] [--title T] [--sheet-link URL] [--no-sheet] [--sounding]
//       [--beats-per-bar N] [--no-cache] [--json FILE]
//
// The sheet options need a chord provider. A provider's own tool calls [run] with it.
import 'dart:convert';
import 'dart:io';

import 'package:jazam/core/chord_provider.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/pipeline.dart';
import 'package:jazam/core/song_provider.dart';
import 'package:jazam/core/youtube.dart';

Future<void> ffmpegToWav(String input, String wav) async {
  final result = await Process.run('ffmpeg', ['-y', '-v', 'error', '-i', input, '-vn', '-c:a', 'pcm_s16le', wav]);
  if (result.exitCode != 0) throw StateError('ffmpeg failed: ${result.stderr}');
}

String sheetText(Analysis analysis, int beatsPerBar, int barsPerRow, bool extended) {
  final labels = beatLabels(analysis, extended);
  var cell = 4;
  for (final label in labels) {
    if (label.length + 1 > cell) cell = label.length + 1;
  }
  final out = StringBuffer();
  final perRow = beatsPerBar * barsPerRow;
  for (var start = 0; start < labels.length; start += perRow) {
    out.write('${fmtTime(analysis.beats[start]).padLeft(6)}  ');
    for (var i = start; i < start + perRow && i < labels.length; i++) {
      if ((i - start) % beatsPerBar == 0) out.write('| ');
      final show = i == start || labels[i] != labels[i - 1];
      out.write((show ? labels[i] : '.').padRight(cell));
    }
    out.writeln('|');
  }
  return out.toString();
}

Future<void> main(List<String> arguments) => run(arguments);

Future<void> run(List<String> arguments, {ChordProvider? chordProvider}) async {
  final args = [...arguments];
  String? option(String name) {
    final at = args.indexOf(name);
    if (at < 0) return null;
    final value = args[at + 1];
    args.removeRange(at, at + 2);
    return value;
  }

  bool flag(String name) => args.remove(name);

  final artist = option('--artist') ?? '', title = option('--title') ?? '';
  final sheetLink = option('--sheet-link'), jsonPath = option('--json');
  final beatsPerBarOption = option('--beats-per-bar');
  final noSheet = flag('--no-sheet'), sounding = flag('--sounding'), noCache = flag('--no-cache');
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/sheet.dart <link | video id | audio file | search words> [options]');
    exit(2);
  }

  final source = args.single;
  final isFile = File(source).existsSync();
  final id = videoId(source);
  final link = source.contains('://') ? Uri.parse(source) : (id == null ? null : Uri.parse('https://youtu.be/$id'));
  final songs = YoutubeProvider();
  final pipeline = SongPipeline(
    cacheDir: 'build/host_cache',
    decodeToWav: ffmpegToWav,
    songProviders: [songs],
    chordProvider: chordProvider,
  );
  final clock = Stopwatch()..start();
  final PreparedSong song;
  try {
    song = await pipeline.prepare(
      isFile || link != null
          ? SongRequest(artist: artist, title: title, link: isFile ? null : link)
          : SongRequest(artist: artist, title: title.isEmpty ? source : title),
      file: isFile ? source : null,
      sheetLink: sheetLink == null ? null : Uri.parse(sheetLink),
      useSheet: !noSheet,
      wantIndex: true,
      useCache: !noCache,
      onStage: (stage) {
        if (!stage.endsWith('%)') || stage.endsWith('(100%)')) stderr.writeln('  $stage');
      },
    );
  } finally {
    songs.close();
  }
  final analysis = song.analysis;
  final beatsPerBar = int.tryParse(beatsPerBarOption ?? '') ?? song.chords.alignment?.beatsPerBar ?? 4;
  final extended = sounding && (analysis.extendedSegments?.isNotEmpty ?? false);

  stdout.writeln('Title     ${song.track.title}');
  stdout.writeln('Source    ${song.track.source?.link ?? song.track.path}');
  stdout.writeln('Duration  ${fmtTime(analysis.duration)}');
  stdout.writeln('Tempo     ${analysis.tempo.toStringAsFixed(0)} BPM');
  stdout.writeln('Key       ${analysis.key}');
  stdout.writeln('Engine    ${analysis.engine}');
  stdout.writeln('Chords    ${extended ? song.chords.notes.$2 : song.chords.notes.$1}');
  stdout.writeln(song.chords.message);
  stdout.writeln();
  stdout.write(sheetText(analysis, beatsPerBar, 4, extended));
  stdout.writeln();
  final totals = <String, double>{};
  for (final segment in analysis.chords(extended)) {
    totals[segment.label] = (totals[segment.label] ?? 0) + segment.end - segment.start;
  }
  final byTime = totals.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  for (final entry in byTime) {
    final share = entry.value / analysis.duration;
    stdout.writeln('${entry.key.padRight(8)} ${fmtTime(entry.value).padLeft(5)} ${(share * 100).toStringAsFixed(1).padLeft(5)}%');
  }
  stdout.writeln();
  stdout.writeln('Fingerprint index: ${song.index?.hashes.length} hashes');
  stdout.writeln('Timings (ms): ${song.milliseconds}; total ${clock.elapsedMilliseconds}');

  if (jsonPath != null) {
    final alignment = song.chords.alignment;
    await File(jsonPath).writeAsString(jsonEncode({
      'title': song.track.title,
      'key': analysis.key,
      'tempo': analysis.tempo,
      'duration': analysis.duration,
      'engine': analysis.engine,
      'transpose': alignment?.transpose,
      'beats_per_bar': alignment?.beatsPerBar,
      'fit': alignment?.fit,
      'coverage': alignment?.coverage,
      'beats': analysis.beats,
      'segments': [for (final s in analysis.segments) [s.start, s.end, s.label]],
      'milliseconds': song.milliseconds,
    }));
  }
}
