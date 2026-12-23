/// Chords from outside the app. See docs/EXTERNAL_PROVIDERS.md for how a build gets a provider.
library;

import 'sheet.dart';

/// An outside source of chord sheets, given to the app at build time.
abstract interface class ChordProvider {
  /// Settings and cache key: lower-case letters, digits and '-'.
  String get id;

  /// The name shown in the app.
  String get name;

  /// One line under the name in Chord settings.
  String get description;

  /// A warning shown under the description, or null.
  String? get notice;

  /// Whether [link] is a sheet this provider can read.
  bool accepts(Uri link);

  /// The best sheet for a song, or the one at [SheetRequest.link].
  /// Null when there is none. Throws when the lookup failed.
  Future<Sheet?> find(SheetRequest request);
}

class SheetRequest {
  const SheetRequest({required this.artist, required this.title, this.link});
  final String artist, title;
  final Uri? link;
}

/// The chord source that needs no provider: chords worked out from the recording.
const recordingSource = 'recording';

/// The provider the chord source [saved] stands for, or null to use the recording. Nothing
/// saved yet means the first provider; one that is not in this build means the recording.
ChordProvider? chordProviderFor(List<ChordProvider> providers, String? saved) {
  if (saved == null) return providers.firstOrNull;
  if (saved == recordingSource) return null;
  return providers.where((provider) => provider.id == saved).firstOrNull;
}
