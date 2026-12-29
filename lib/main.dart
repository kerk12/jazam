import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/home.dart';
import 'app/session.dart';
import 'app/theme.dart';
import 'core/chord_provider.dart';
import 'core/song_provider.dart';
import 'core/youtube.dart';

void main() => runJazam();

/// Starts the app. A build with its own providers calls this from its own main().
///
/// [chordProviders] and [songProviders] are in order of preference. Passing [songProviders]
/// replaces the default, YouTube; an empty list gives an app that cannot download songs.
void runJazam({List<ChordProvider> chordProviders = const [], List<SongProvider>? songProviders}) {
  WidgetsFlutterBinding.ensureInitialized();
  registerLicences();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setPreferredOrientations(upright);
  runApp(JazamApp(chordProviders: chordProviders, songProviders: songProviders ?? [YoutubeProvider()]));
}

class JazamApp extends StatelessWidget {
  const JazamApp({super.key, this.session, this.chordProviders = const [], this.songProviders = const [], this.listenRequests});

  /// For tests; the app makes its own, with the providers below.
  final Session? session;
  final List<ChordProvider> chordProviders;
  final List<SongProvider> songProviders;

  /// For tests; the app listens to the tile and the shortcut.
  final Stream<void>? listenRequests;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jazam',
      debugShowCheckedModeBanner: false,
      theme: jazamTheme(),
      home: Home(session: session, chordProviders: chordProviders, songProviders: songProviders, listenRequests: listenRequests),
    );
  }
}
