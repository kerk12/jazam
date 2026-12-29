import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/chord_provider.dart';
import '../core/song_provider.dart';
import 'launch.dart';
import 'screens/chart.dart';
import 'screens/chord_settings.dart';
import 'screens/failures.dart';
import 'screens/listening.dart';
import 'screens/pick_recording.dart';
import 'screens/play_along.dart';
import 'screens/preparing.dart';
import 'screens/start.dart';
import 'screens/storage.dart';
import 'session.dart';
import 'theme.dart';

/// Shows the screen for where the session is. Going back does what the button on the screen does.
class Home extends StatefulWidget {
  const Home({super.key, this.session, this.chordProviders = const [], this.songProviders = const [], this.listenRequests});

  final Session? session; // for tests; otherwise made here, with the providers below
  final List<ChordProvider> chordProviders;
  final List<SongProvider> songProviders;
  final Stream<void>? listenRequests; // for tests; otherwise the tile and the shortcut

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  late final Session session = widget.session ??
      Session(chordProviders: widget.chordProviders, songProviders: widget.songProviders);

  final ValueNotifier<bool> _fixing = ValueNotifier(false); // Fix the timing is open
  late Phase _phase = session.phase;
  StreamSubscription<void>? _requests;

  @override
  void initState() {
    super.initState();
    session.addListener(_followPhase);
    WidgetsBinding.instance.addObserver(this);
    if (widget.session == null) session.open();
    _requests = (widget.listenRequests ?? (widget.session == null ? listenRequests() : null))?.listen((_) => _listenNow());
  }

  /// A tap on the tile or the shortcut means the song playing now, so a song being prepared or
  /// played is left for it.
  void _listenNow() {
    if (session.phase == Phase.listening) return;
    _fixing.value = false;
    session.listen();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) session.resumed();
  }

  /// The screens opened from here belong to the phase they were opened in.
  void _followPhase() {
    if (session.phase == _phase) return;
    _phase = session.phase;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Opens a screen on top of this one. It is built anew whenever the session changes.
  void _open(Widget Function(BuildContext context) screen) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: barsOn(darkIcons: false),
          child: Scaffold(body: ListenableBuilder(listenable: session, builder: (context, _) => screen(context))),
        ),
      ));

  void _openChart() => _open((context) {
        final live = session.live;
        if (live == null) return const SizedBox(); // on its way out
        return ChartScreen(
          model: live,
          title: session.song?.title ?? '',
          onBack: () => Navigator.of(context).pop(),
          onSettings: _openChordSettings,
        );
      });

  void _openChordSettings() => _open((context) {
        final live = session.live;
        if (live == null) return const SizedBox();
        return ChordSettings(
          session: session,
          live: live,
          onBack: () => Navigator.of(context).pop(),
          onOtherSheet: () => _openPick(
            artist: session.song?.artist ?? '',
            title: session.song?.title ?? '',
            link: session.song?.track.source?.link,
            current: true,
          ),
        );
      });

  void _openStorage() => _open((context) => StorageScreen(
        use: session.storage,
        retention: session.settings.retention,
        onRetention: session.useRetention,
        onDelete: session.deleteRecordings,
        onListen: session.listen, // which closes this screen
        onBack: () => Navigator.of(context).pop(),
      ));

  /// "Pick the recording", with the names of a song when there is one already. For the
  /// [current] song a new sheet is enough.
  void _openPick({String artist = '', String title = '', Uri? link, bool current = false}) => _open((context) => PickRecording(
        songProviders: session.songProviders,
        chordProviders: session.chordProviders,
        pickFile: session.pickFile,
        artist: artist,
        title: title,
        link: link,
        current: current,
        onBack: () => Navigator.of(context).pop(),
        onPicked: (pick) {
          if (current) {
            Navigator.of(context).pop();
            session.change(pick);
          } else {
            session.start(pick); // which closes this screen
          }
        },
      ));

  @override
  void dispose() {
    session.removeListener(_followPhase);
    WidgetsBinding.instance.removeObserver(this);
    _requests?.cancel();
    _fixing.dispose();
    if (widget.session == null) session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: session,
        builder: (context, _) => PopScope(
          canPop: session.phase == Phase.idle && session.failure == null,
          onPopInvokedWithResult: (popped, _) {
            if (popped) return;
            if (session.phase == Phase.live && _fixing.value) {
              _fixing.value = false;
            } else {
              _leave();
            }
          },
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: barsOn(darkIcons: false),
            child: Scaffold(body: _screen()),
          ),
        ),
      );

  void _leave() {
    _fixing.value = false;
    session.stop();
  }

  Widget _screen() {
    final live = session.live, failure = session.failure;
    final title = session.match?.title ?? session.preparing.title, artist = session.match?.artist ?? session.preparing.artist;
    return switch (session.phase) {
      Phase.idle when failure != null => FailureScreen(
          failure: failure,
          links: session.songProviders.isNotEmpty,
          title: title,
          artist: artist,
          foundAfter: session.foundAfter,
          status: session.preparing,
          onMicrophone: session.turnOnMicrophone,
          onAgain: session.tryAgain,
          onAnother: () => session.tryAgain(another: true),
          onPick: () => _openPick(artist: artist, title: title),
        ),
      Phase.idle => StartScreen(
          onListen: session.listen,
          onPick: _openPick,
          onStorage: _openStorage,
          links: session.songProviders.isNotEmpty,
        ),
      Phase.listening => ListeningScreen(
          progress: session.hearing,
          heard: () => session.heard,
          levels: session.roomLevels,
          onStop: session.stop,
        ),
      Phase.live when live != null => PlayAlong(
          model: live,
          title: session.song?.title ?? '',
          artist: session.song?.artist ?? '',
          fixing: _fixing,
          hearing: session.microphoneOn,
          strongMatch: () => session.strongMatch,
          onBack: _leave,
          onChart: _openChart,
          onSounding: session.showSounding,
          onChooseSheet: session.lacksSheet ? _openChordSettings : null,
          instrument: session.settings.diagrams,
          diagrams: session.settings.diagramsShown,
          onDiagrams: session.showDiagrams,
        ),
      _ => PreparingScreen(
          title: title,
          artist: artist,
          foundAfter: session.foundAfter,
          retention: session.settings.retention,
          status: session.preparing,
          position: () => session.songPosition,
          onCancel: session.stop,
        ),
    };
  }
}
