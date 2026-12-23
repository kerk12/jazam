// Go/no-go probe: can the reference recording be fetched from YouTube in pure Dart?
//
//   dart run tool/spike_youtube.dart [video-id] [out-dir]
//
// Tries each client on its own, then reports which streams actually download.
import 'dart:io';

import 'package:youtube_explode_dart/youtube_explode_dart.dart';

Future<void> main(List<String> args) async {
  final id = args.isNotEmpty ? args[0] : 'hwZNL7QVJjE';
  final outDir = Directory(args.length > 1 ? args[1] : Directory.systemTemp.path);
  final clients = <String, YoutubeApiClient>{
    'androidVr': YoutubeApiClient.androidVr,
    'androidSdkless': YoutubeApiClient.androidSdkless,
    'ios': YoutubeApiClient.ios,
    'tv': YoutubeApiClient.tv,
    'safari': YoutubeApiClient.safari,
  };
  final yt = YoutubeExplode();
  try {
    final video = await yt.videos.get(id);
    stdout.writeln('video: ${video.title} (${video.duration})');
  } catch (e) {
    stdout.writeln('video metadata failed: $e');
  }
  for (final entry in clients.entries) {
    final watch = Stopwatch()..start();
    try {
      final manifest = await yt.videos.streams.getManifest(id, ytClients: [entry.value]);
      final audio = manifest.audioOnly.toList();
      final muxed = manifest.muxed.toList();
      stdout.writeln('[${entry.key}] manifest in ${watch.elapsedMilliseconds} ms: '
          '${audio.length} audio-only, ${muxed.length} muxed');
      final candidates = <StreamInfo>[
        ...audio.where((s) => s.container.name == 'mp4'),
        ...audio.where((s) => s.container.name != 'mp4'),
        ...muxed,
      ];
      for (final info in candidates.take(3)) {
        watch.reset();
        final file = File('${outDir.path}/spike_${entry.key}_${info.tag}.${info.container.name}');
        try {
          final sink = file.openWrite();
          await yt.videos.streams.get(info).pipe(sink);
          final size = await file.length();
          stdout.writeln('  OK   tag ${info.tag} ${info.container.name} ${info.codec.subtype} '
              '${info.bitrate} -> $size bytes in ${watch.elapsedMilliseconds} ms (${file.path})');
        } catch (e) {
          stdout.writeln('  FAIL tag ${info.tag} ${info.container.name}: ${e.toString().split('\n').first}');
        }
      }
    } catch (e) {
      stdout.writeln('[${entry.key}] manifest failed after ${watch.elapsedMilliseconds} ms: '
          '${e.toString().split('\n').first}');
    }
  }
  yt.close();
}
