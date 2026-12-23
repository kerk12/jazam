/// What a module under external/ adds to a build. See docs/EXTERNAL_PROVIDERS.md.
library;

import 'chord_provider.dart';
import 'song_provider.dart';

/// Every module has a provider.dart with one of these, named `provider`.
class ExternalProviders {
  const ExternalProviders({this.chords = const [], this.songs = const []});
  final List<ChordProvider> chords;
  final List<SongProvider> songs;
}
