import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/live_view.dart';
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
  registerFontLicence();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]); // until there is a layout for a phone on its side
  runApp(JazamApp(chordProviders: chordProviders, songProviders: songProviders ?? [YoutubeProvider()]));
}

class JazamApp extends StatelessWidget {
  const JazamApp({super.key, this.session, this.chordProviders = const [], this.songProviders = const []});

  /// For tests; the app makes its own, with the providers below.
  final Session? session;
  final List<ChordProvider> chordProviders;
  final List<SongProvider> songProviders;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jazam',
      debugShowCheckedModeBanner: false,
      theme: jazamTheme(),
      home: HomePage(session: session, chordProviders: chordProviders, songProviders: songProviders),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.session, this.chordProviders = const [], this.songProviders = const []});

  final Session? session;
  final List<ChordProvider> chordProviders;
  final List<SongProvider> songProviders;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final Session session = widget.session ??
      Session(chordProviders: widget.chordProviders, songProviders: widget.songProviders);

  @override
  void dispose() {
    if (widget.session == null) session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) {
            final live = session.live;
            if (session.phase == Phase.live && live != null) {
              return LiveView(
                model: live,
                title: session.title,
                syncText: () => session.syncText,
                onBack: session.stop,
                log: session.log,
              );
            }
            return _listen(context);
          },
        ),
      ),
    );
  }

  /// The start: one button, one status line, and what the last run reported.
  Widget _listen(BuildContext context) {
    final theme = Theme.of(context);
    final busy = session.phase != Phase.idle;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Jazam', textAlign: TextAlign.center, style: theme.textTheme.headlineMedium),
          const SizedBox(height: 8),
          Text('Play a song near the phone.', textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 32),
          Center(
            child: busy
                ? OutlinedButton(onPressed: session.stop, child: const Text('Cancel'))
                : FilledButton(
                    onPressed: session.listen,
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 20)),
                    child: const Text('Listen', style: TextStyle(fontSize: 20)),
                  ),
          ),
          const SizedBox(height: 24),
          if (busy) const Center(child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3))),
          const SizedBox(height: 12),
          Text(session.status, key: const Key('status'), textAlign: TextAlign.center),
          if (session.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SelectableText(session.error!,
                  key: const Key('error'), textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.error)),
            ),
          if (session.log.isNotEmpty)
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 16),
                child: SelectableText(session.log.join('\n'), style: const TextStyle(fontSize: 12, color: Color(0xFF7C8594))),
              ),
            ),
        ],
      ),
    );
  }
}
