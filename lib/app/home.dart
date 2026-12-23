import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/chord_provider.dart';
import '../core/song_provider.dart';
import 'live_view.dart';
import 'screens/listening.dart';
import 'screens/preparing.dart';
import 'screens/start.dart';
import 'session.dart';
import 'theme.dart';

/// Shows the screen for where the session is. Going back does what the button on the screen does.
class Home extends StatefulWidget {
  const Home({super.key, this.session, this.chordProviders = const [], this.songProviders = const []});

  final Session? session; // for tests; otherwise made here, with the providers below
  final List<ChordProvider> chordProviders;
  final List<SongProvider> songProviders;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late final Session session = widget.session ??
      Session(chordProviders: widget.chordProviders, songProviders: widget.songProviders);

  @override
  void dispose() {
    if (widget.session == null) session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: session,
        builder: (context, _) => PopScope(
          canPop: session.phase == Phase.idle,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) session.stop();
          },
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: barsOn(darkIcons: false),
            child: Scaffold(body: _screen()),
          ),
        ),
      );

  Widget _screen() {
    final live = session.live;
    return switch (session.phase) {
      Phase.idle => StartScreen(onListen: session.listen, error: session.error),
      Phase.listening => ListeningScreen(
          progress: session.hearing,
          heard: () => session.heard,
          levels: session.roomLevels,
          onStop: session.stop,
        ),
      Phase.live when live != null => SafeArea(
          child: LiveView(
            model: live,
            title: session.title,
            syncText: () => session.syncText,
            onBack: session.stop,
            log: session.log,
          ),
        ),
      _ => PreparingScreen(
          title: session.match?.title ?? '',
          artist: session.match?.artist ?? '',
          foundAfter: session.foundAfter,
          status: session.preparing,
          position: () => session.songPosition,
          onCancel: session.stop,
        ),
    };
  }
}
