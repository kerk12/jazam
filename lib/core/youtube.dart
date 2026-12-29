/// The reference recording: the audio of a YouTube video, fetched without yt-dlp.
library;

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'song_provider.dart';
import 'titles.dart';

final _idRe = RegExp(r'(?:[?&]v=|youtu\.be/|shorts/|embed/|live/)([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])');
final _bareIdRe = RegExp(r'^[A-Za-z0-9_-]{11}$');
final _hostRe = RegExp(r'^(?:.+\.)?(?:youtube\.com|youtube-nocookie\.com|youtu\.be)$');

/// The video id in a YouTube URL (or a bare id), else null.
String? videoId(String source) =>
    _idRe.firstMatch(source)?.group(1) ?? (_bareIdRe.hasMatch(source) ? source : null);

/// YouTube could not be asked, which says nothing about the recording.
class YoutubeError implements Exception {
  const YoutubeError(this.message);
  final String message;
  @override
  String toString() => message;
}

String _firstLine(Object error) => error.toString().split('\n').first;

bool _isOffline(Object error) => error is SocketException || error is TimeoutException || error is http.ClientException;

/// No network or a busy server, rather than a video that cannot be had.
bool _isLookupFailure(Object error) =>
    _isOffline(error) ||
    error is RequestLimitExceededException ||
    error is TransientFailureException;

class YoutubeProvider implements SongProvider {
  YoutubeProvider({YoutubeExplode? client}) : _yt = client ?? YoutubeExplode();

  final YoutubeExplode _yt;

  // The client YouTube still serves plain audio URLs to; the library's defaults answer 403.
  static final _clients = [YoutubeApiClient.androidVr];

  @override
  String get id => 'youtube';

  @override
  String get name => 'YouTube';

  @override
  void close() => _yt.close();

  static const _refused = 'YouTube refused this video';

  @override
  bool accepts(Uri link) => _hostRe.hasMatch(link.host.toLowerCase()) && videoId('$link') != null;

  static SongSource _source(String id, String title) =>
      SongSource(id: id, title: title, link: Uri.parse('https://youtu.be/$id'));

  @override
  Future<SongSource?> find(SongRequest request) async {
    final link = request.link;
    if (link != null) {
      final id = accepts(link) ? videoId('$link') : null;
      if (id == null || request.skip.contains(id)) return null;
      var title = id;
      try {
        title = (await _yt.videos.get(id)).title;
      } catch (error) {
        // Without a network the download cannot work either. Otherwise the title is only for display
        // and for finding a sheet when the song has no name yet.
        if (_isOffline(error)) throw YoutubeError('YouTube could not be reached: ${_firstLine(error)}');
      }
      return _source(id, title);
    }
    final query = '${request.artist} ${request.title}'.trim();
    if (query.isEmpty) return null;
    try {
      SongSource? other; // a live take or a cover: better than nothing
      for (final video in await _yt.search.search('$query audio')) {
        if (request.skip.contains(video.id.value)) continue;
        final source = _source(video.id.value, video.title);
        if (!isOtherVersion(video.title, query)) return source;
        other ??= source;
      }
      return other;
    } catch (error) {
      throw YoutubeError('YouTube search failed: ${_firstLine(error)}');
    }
  }

  @override
  Future<String> download(
    SongSource source,
    String folder, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final id = source.id;
    final StreamManifest manifest;
    try {
      manifest = await _yt.videos.streams.getManifest(id, ytClients: _clients);
    } catch (error) {
      final message = 'YouTube gave no streams for $id: ${_firstLine(error)}';
      throw _isLookupFailure(error) ? YoutubeError(message) : SongUnavailable(_refused, detail: message);
    }
    // AAC in mp4 first (every phone decodes it), best bitrate first; then anything with audio.
    int byBitrate(StreamInfo a, StreamInfo b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
    final audio = manifest.audioOnly.toList()..sort(byBitrate);
    final candidates = <StreamInfo>[
      ...audio.where((s) => s.container.name == 'mp4'),
      ...audio.where((s) => s.container.name != 'mp4'),
      ...manifest.muxed.toList()..sort(byBitrate),
    ];
    if (candidates.isEmpty) throw SongUnavailable(_refused, detail: 'YouTube lists no audio for $id');
    final failures = <String>[];
    var offline = false;
    for (final info in candidates) {
      final audioOnly = info is AudioOnlyStreamInfo;
      final extension = info.container.name == 'mp4' ? (audioOnly ? 'm4a' : 'mp4') : info.container.name;
      final file = File('$folder/$id.$extension');
      try {
        final total = info.size.totalBytes;
        var received = 0;
        final sink = file.openWrite();
        try {
          await for (final chunk in _yt.videos.streams.get(info)) {
            if (cancelled?.call() ?? false) break;
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(received, total);
          }
        } finally {
          await sink.close();
        }
        if (!(cancelled?.call() ?? false)) return file.path;
      } catch (error) {
        failures.add('stream ${info.tag}: ${_firstLine(error)}');
        offline = _isLookupFailure(error);
      }
      if (file.existsSync()) await file.delete();
      if (cancelled?.call() ?? false) throw const YoutubeError('The download was cancelled');
    }
    throw offline ? YoutubeError(failures.join('; ')) : SongUnavailable(_refused, detail: failures.join('; '));
  }
}
