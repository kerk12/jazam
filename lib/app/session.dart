import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/capture.dart';
import '../core/chord_provider.dart';
import '../core/chords.dart';
import '../core/identify.dart';
import '../core/live.dart';
import '../core/pipeline.dart';
import '../core/prepare_status.dart';
import '../core/room_pitches.dart';
import '../core/settings.dart';
import '../core/shapes.dart';
import '../core/song_provider.dart';
import '../core/tracker.dart';
import 'decode.dart';
import 'mic.dart';

enum Phase { idle, listening, preparing, live }

/// One run of the main loop: listen, identify, fetch and analyse, then follow the song.
class Session extends ChangeNotifier {
  /// Closes [songProviders] when it is disposed. [pipeline] is for tests.
  Session({
    Microphone? microphone,
    this.chordProviders = const [],
    this.songProviders = const [],
    Settings? settings,
    this._pipeline,
  })  : mic = microphone ?? Microphone(),
        settings = settings ?? Settings();

  final Microphone mic;
  final List<ChordProvider> chordProviders;
  final List<SongProvider> songProviders;

  Settings settings;
  Future<void>? _opening;

  /// Reads what earlier runs of the app saved. A song started before that waits for it.
  Future<void> open() => _opening ??= () async {
        try {
          settings = Settings(File('${(await getApplicationSupportDirectory()).path}/settings.json'));
          notifyListeners();
        } catch (problem) {
          debugPrint('[jazam] No saved settings: $problem');
        }
      }();

  Phase phase = Phase.idle;
  String status = '';
  String? error;

  /// What happened and how long it took: the feasibility numbers.
  final List<String> log = [];

  /// What naming the song is up to.
  IdentifyProgress hearing = const IdentifyProgress(Hearing.listening, 1);
  MicCapture? _capture;

  /// Seconds of audio heard in this run.
  double get heard {
    final capture = _capture;
    return capture == null ? 0 : capture.totalFrames / capture.sampleRate;
  }

  /// How strongly each note sounds in the room now, 0..1 by pitch class.
  List<double> roomLevels() {
    final capture = _capture;
    return capture == null ? List.filled(12, 0) : roomPitches(capture.readLast(roomWindow).$1, capture.sampleRate);
  }

  SongMatch? match;
  int? foundAfter; // seconds from listen() to the match

  /// How far getting the song ready has come.
  PrepareStatus preparing = const PrepareStatus();

  /// Where the song in the room is by Shazam's answer, before the recording takes over.
  double get songPosition => match?.position(monotonicClock()) ?? 0;

  PreparedSong? song;
  LiveModel? live;
  SyncTracker? tracker;
  SyncLoop? loop;

  SongPipeline? _pipeline;

  Future<SongPipeline> _openPipeline() async {
    await _opening;
    final pipeline = _pipeline ??= SongPipeline(
      cacheDir: '${(await getApplicationCacheDirectory()).path}/jazam',
      decodeToWav: decodeToWav,
      songProviders: songProviders,
    );
    return pipeline
      ..chordProvider = chordProvider
      ..beatsPerBar = (recordingId) => settings.beatsPerBar[recordingId];
  }
  int _run = 0; // a newer run, or stop(), makes the results of an older one void

  String get title => song?.track.title ?? (match == null ? '' : '${match!.artist} - ${match!.title}');

  /// Where the position comes from, what the last match attempt did, and its votes.
  String get syncText {
    final loop = this.loop;
    if (loop == null) return '';
    final took = loop.lastStepMicros ~/ 1000;
    return '${tracker?.source ?? 'no lock'} \u{b7} ${loop.lastResult.isEmpty ? 'waiting' : loop.lastResult} \u{b7} '
        '${loop.lastMatch?.votes ?? 0} votes \u{b7} $took ms';
  }

  /// Whether the latest match was a strong one; null before the first.
  bool? get strongMatch => loop?.lastHeard?.strong;

  void _status(String text) {
    status = text;
    notifyListeners();
  }

  void _note(String line) {
    log.add(line);
    debugPrint('[jazam] $line');
    notifyListeners();
  }

  String _seconds(Stopwatch watch) => '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';

  Future<void> listen() async {
    final run = ++_run;
    bool stale() => run != _run;
    phase = Phase.listening;
    error = null;
    match = null;
    foundAfter = null;
    preparing = const PrepareStatus();
    song = null;
    live = null;
    hearing = const IdentifyProgress(Hearing.listening, 1);
    _capture = null;
    log.clear();
    _status('Starting the microphone');
    final total = Stopwatch()..start();
    try {
      final capture = await mic.start();
      if (stale()) return;
      _capture = capture;
      await WakelockPlus.enable();

      final found = await identify(capture, onProgress: (progress) {
        if (stale()) return;
        hearing = progress;
        if (progress.problem != null) _note('Shazam lookup failed: ${progress.problem}');
        _status('$progress');
      }, cancelled: stale);
      if (stale()) return;
      if (found == null) {
        await _fail('Shazam did not recognise what is playing.');
        return;
      }
      match = found;
      foundAfter = total.elapsed.inSeconds;
      _note('Identified after ${_seconds(total)}: ${found.artist} - ${found.title} '
          '(attempt ${found.attempts}, ${found.window.toStringAsFixed(0)} s of audio, lookup ${found.lookupMs} ms, '
          'at ${fmtTime(found.offset)} in the song)');

      phase = Phase.preparing;
      final pipeline = await _openPipeline();
      if (stale()) return;
      final watch = Stopwatch()..start();
      final prepared = await pipeline.prepareMatch(found, onStage: _status, onNote: _note, cancelled: stale, onProgress: (status) {
        preparing = status;
        notifyListeners();
      });
      if (stale()) return;
      song = prepared;
      _note('Recording ready after ${_seconds(watch)} (${prepared.track.id}, '
          '${fmtTime(prepared.timeline.duration)}); stages in ms: ${prepared.milliseconds}');
      _note(prepared.chords.message);

      final tracker = SyncTracker()
        ..setAnchor(found.offset, at: found.at, source: 'shazam', heardAt: found.at + found.window);
      final loop = SyncLoop(capture, prepared.index!, tracker);
      loop.prime();
      _note('First sync: ${loop.lastResult}, ${loop.lastMatch?.votes ?? 0} votes, '
          'match took ${loop.lastStepMicros ~/ 1000} ms');
      loop.start();
      this.tracker = tracker;
      this.loop = loop;
      live = _model(prepared, LivePlayer(tracker, prepared.analysis.duration));
      _note('Chords on screen ${_seconds(total)} after pressing Listen');
      phase = Phase.live;
      notifyListeners();
    } catch (problem) {
      if (!stale()) await _fail('$problem');
    }
  }

  LiveModel _model(PreparedSong song, LivePlayer player) => LiveModel(
        song.analysis,
        player,
        beatsPerBar: song.chords.beatsPerBar,
        capo: song.chords.fromSheet ? song.sheet!.capo : 0,
        sections: song.chords.alignment?.sections ?? const [],
        extended: _sounding && (song.analysis.extendedSegments?.isNotEmpty ?? false),
      );

  // --------------------------------------------------- what the user chose, for the song being played too

  /// Where chords come from: null for the recording itself.
  ChordProvider? get chordProvider => chordProviderFor(chordProviders, settings.chordSource);

  /// The chords of the song are being placed anew.
  bool placing = false;
  int _placed = 0;

  /// [source] is a chord provider's id or [recordingSource].
  Future<void> useSource(String source) {
    settings
      ..chordSource = source
      ..save();
    return _placeAgain();
  }

  Future<void> useBeatsPerBar(int beats) async {
    final song = this.song;
    if (song == null) return;
    settings
      ..beatsPerBar[song.track.id] = beats
      ..save();
    await _placeAgain();
  }

  /// A bass has no capo, so its chords are always the sounding ones.
  bool get _sounding => settings.sounding || settings.diagrams == Instrument.bass;

  void showSounding(bool sounding) {
    settings.sounding = sounding;
    _showChanged();
  }

  /// Diagrams for [instrument], or none.
  void useDiagrams(Instrument? instrument) {
    settings
      ..diagrams = instrument
      ..diagramsShown = true;
    _showChanged();
  }

  void showDiagrams(bool shown) {
    settings.diagramsShown = shown;
    _showChanged();
  }

  void _showChanged() {
    settings.save();
    if (live case final live? when live.hasSecondSet) live.showExtended(_sounding);
    notifyListeners();
  }

  /// Places the chords of the song being played by the present settings. The song goes on under
  /// it: only the chords change, not the position.
  Future<void> _placeAgain() async {
    final song = this.song, run = _run, turn = ++_placed;
    if (song == null || live == null) return notifyListeners();
    bool stale() => run != _run || turn != _placed;
    placing = true;
    notifyListeners();
    try {
      final next = await (await _openPipeline()).place(song);
      final live = this.live;
      if (stale() || live == null) return;
      this.song = next;
      this.live = _model(next, live.player);
      _note(next.chords.message);
    } catch (problem) {
      if (!stale()) _note('The chords stay as they are: $problem');
    } finally {
      if (turn == _placed) {
        placing = false;
        notifyListeners();
      }
    }
  }

  Future<void> _fail(String message) async {
    await _release();
    error = message;
    phase = Phase.idle;
    status = '';
    notifyListeners();
  }

  Future<void> _release() async {
    loop?.stop();
    loop = null;
    tracker = null;
    _capture = null;
    try {
      await mic.stop();
      await WakelockPlus.disable();
    } catch (_) {
      // Nothing to release when the microphone never started.
    }
  }

  /// Back to the start.
  Future<void> stop() async {
    _run++;
    await _release();
    live = null;
    phase = Phase.idle;
    status = '';
    notifyListeners();
  }

  @override
  void dispose() {
    _run++;
    _placed++;
    loop?.stop();
    for (final provider in songProviders) {
      provider.close();
    }
    mic.dispose();
    super.dispose();
  }
}
