/// Recordings of songs. See docs/EXTERNAL_PROVIDERS.md for how a build gets a provider.
library;

/// A source of song recordings.
abstract interface class SongProvider {
  /// Part of every recording id: lower-case letters, digits and '-'.
  String get id;

  /// The name shown in the app.
  String get name;

  /// Whether [link] points to a recording this provider can fetch.
  bool accepts(Uri link);

  /// The best recording for a request, without downloading it. Null when there is none.
  /// Throws when the lookup failed.
  Future<SongSource?> find(SongRequest request);

  /// Downloads [source] into [folder], which exists, and returns the path of the audio file.
  /// Throws [SongUnavailable] when this recording cannot be had. Once [cancelled] turns true
  /// it stops soon and may throw anything.
  Future<String> download(
    SongSource source,
    String folder, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  });

  void close();
}

class SongRequest {
  const SongRequest({this.artist = '', this.title = '', this.link, this.skip = const {}});
  final String artist, title;
  final Uri? link; // this recording, not a search
  final Set<String> skip; // SongSource ids that must not be returned
}

class SongSource {
  const SongSource({required this.id, required this.title, this.link});
  final String id; // stable, unique within the provider, safe as a file name
  final String title; // as the service writes it
  final Uri? link;
}

/// This recording cannot be had, but another one may work.
class SongUnavailable implements Exception {
  const SongUnavailable(this.message, {this.detail = ''});
  final String message; // shown to the user
  final String detail; // for the log
  @override
  String toString() => detail.isEmpty ? message : '$message ($detail)';
}
