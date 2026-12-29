import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/capture.dart';
import '../core/chord_provider.dart';
import '../core/chords.dart';
import '../core/failure.dart';
import '../core/identify.dart';
import '../core/live.dart';
import '../core/pipeline.dart';
import '../core/prepare_status.dart';
import '../core/recordings.dart';
import '../core/room_pitches.dart';
import '../core/settings.dart';
import '../core/shapes.dart';
import '../core/shazam.dart';
import '../core/song_provider.dart';
import '../core/tracker.dart';
import 'decode.dart';
import 'mic.dart';
import 'pick_file.dart';

/// What the user gave on "Pick the recording". Names may be empty.
typedef Pick = ({String artist, String title, Uri? link, String? file, Uri? sheetLink});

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
    this.pickFile = pickAudioFile,
    this.shazam,
  })  : mic = microphone ?? Microphone(),
        settings = settings ?? Settings();

  final Microphone mic;
  final List<ChordProvider> chordProviders;
  final List<SongProvider> songProviders;

  /// Lets the user choose an audio file, and gives the path of a copy of it.
  final Future<String?> Function() pickFile;

  final ShazamClient? shazam; // for tests

  Settings settings;
  Future<void>? _opening;

  /// Reads what earlier runs of the app saved, and deletes the recordings that are due. A song
  /// started before that waits for it.
  Future<void> open() => _opening ??= () async {
        try {
          settings = Settings(File('${(await getApplicationSupportDirectory()).path}/settings.json'));
        } catch (problem) {
          debugPrint('[jazam] No saved settings: $problem');
        }
        try {
          final pipeline = await _makePipeline();
          pipeline.recordings.sweep();
          deleteLeftCopies(await getApplicationCacheDirectory());
          _tidy();
        } catch (problem) {
          debugPrint('[jazam] Recordings: $problem');
        }
        notifyListeners();
      }();

  Phase phase = Phase.idle;
  String status = '';
  Failure? failure; // why the last run ended; set only while idle
  Pick? _pick; // what the last run was started from; null for one that listened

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

  /// Where the song in the room is by Shazam's answer, before the recording takes over. Null when the song was started from a link or a file.
  double? get songPosition => match?.position(monotonicClock());

  PreparedSong? song;
  LiveModel? live;
  SyncTracker? tracker;
  SyncLoop? loop;

  /// False when the song was started without a microphone: only the user can say where it is.
  bool microphoneOn = true;

  SongPipeline? _pipeline;

  Future<SongPipeline> _makePipeline() async {
    final cache = _pipeline == null ? await getApplicationCacheDirectory() : null;
    return _pipeline ??= SongPipeline(cacheDir: '${cache!.path}/jazam', decodeToWav: decodeToWav, songProviders: songProviders);
  }

  Future<SongPipeline> _openPipeline() async {
    await _opening;
    return (await _makePipeline())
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

  /// Forgets the song before, for a run that starts with [first].
  void _begin(Phase first) {
    phase = first;
    failure = null;
    _pick = null;
    match = null;
    foundAfter = null;
    preparing = const PrepareStatus();
    song = null;
    live = null;
    sheetProblem = null;
    microphoneOn = true;
    hearing = const IdentifyProgress(Hearing.listening, 1);
    _capture = null;
    log.clear();
  }

  /// Listens for the song in the room. A song being prepared or played is left for it.
  Future<void> listen() async {
    final run = ++_run;
    bool stale() => run != _run;
    final busy = phase != Phase.idle; // from the tile
    _begin(Phase.listening);
    _status('Starting the microphone');
    final total = Stopwatch()..start();
    try {
      if (busy) {
        await _release(); // of the song before
        if (stale()) return;
        _tidy();
      }
      final capture = await mic.start();
      if (stale()) return;
      _capture = capture;
      await _keepAwake(true);

      final seen = <Hearing>{};
      final found = await identify(capture, onProgress: (progress) {
        if (stale()) return;
        seen.add(progress.hearing);
        hearing = progress;
        final problem = progress.problem;
        if (problem != null) _note(progress.hearing == Hearing.failed ? 'Shazam lookup failed: $problem' : 'Shazam: $problem');
        _status('$progress');
      }, client: shazam, cancelled: stale);
      if (stale()) return;
      if (found == null) return await _fail(Failure.notNamed(seen, heard.round()));
      match = found;
      foundAfter = total.elapsed.inSeconds;
      _note('Identified after ${_seconds(total)}: ${found.artist} - ${found.title} '
          '(attempt ${found.attempts}, ${found.window.toStringAsFixed(0)} s of audio, lookup ${found.lookupMs} ms, '
          'at ${fmtTime(found.offset)} in the song)');
      phase = Phase.preparing;
      await _join(found, capture, stale);
      if (!stale()) _note('Chords on screen ${_seconds(total)} after pressing Listen');
    } catch (problem) {
      if (!stale()) await _failBy(problem);
    }
  }

  /// Gets the song Shazam named, without the recordings in [skip], and joins it where it is.
  Future<void> _join(SongMatch found, MicCapture? capture, bool Function() stale, {Set<String> skip = const {}}) async {
    // A search can bring a live take or a cover, so the recording has to be what the room plays.
    final prepared = await _prepare(stale, (pipeline) => pipeline.prepareMatch(found,
        skip: skip,
        inRoom: capture == null ? null : (index) => roomHas(capture, index),
        onStage: _status,
        onNote: _note,
        cancelled: stale,
        onProgress: _progress));
    if (prepared == null) return;
    if (prepared.heard == true) _note('The room plays this recording');
    final tracker = SyncTracker()
      ..setAnchor(found.offset, at: found.at, source: 'shazam', heardAt: found.at + found.window);
    final loop = capture == null ? null : SyncLoop(capture, prepared.index!, tracker);
    if (loop != null) {
      loop.prime();
      _note('First sync: ${loop.lastResult}, ${loop.lastMatch?.votes ?? 0} votes, '
          'match took ${loop.lastStepMicros ~/ 1000} ms');
    }
    _follow(prepared, tracker, loop);
  }

  /// Gets the chords of a recording the user chose. The song in the room has not been heard, so
  /// Play along waits for it, or for the user to set the timing by hand.
  Future<void> start(Pick pick, {Set<String> skip = const {}}) async {
    final run = ++_run;
    bool stale() => run != _run;
    _begin(Phase.preparing);
    _pick = pick;
    preparing = PrepareStatus(artist: pick.artist, title: pick.title);
    _status('Getting the recording');
    try {
      await _release(); // of the song before
      if (stale()) return;
      _tidy();
      await _keepAwake(true);
      await _opening;
      if (stale()) return;
      final sheetLink = pick.sheetLink;
      if (sheetLink != null) _useSourceOf(sheetLink);
      final prepared = await _prepare(stale, (pipeline) => pipeline.prepare(
            SongRequest(artist: pick.artist, title: pick.title, link: pick.link, skip: skip),
            file: pick.file,
            takeFile: true,
            sheetLink: sheetLink,
            onStage: _status,
            onNote: _note,
            cancelled: stale,
            onProgress: _progress,
          ));
      if (prepared == null) return;
      final capture = await _openMicrophone(stale);
      if (stale()) return;
      final tracker = SyncTracker();
      _follow(prepared, tracker, capture == null ? null : SyncLoop(capture, prepared.index!, tracker));
    } catch (problem) {
      if (!stale()) await _failBy(problem);
    }
  }

  /// The microphone, or null when it cannot be used: the chords are there all the same.
  Future<MicCapture?> _openMicrophone(bool Function() stale) async {
    try {
      final capture = await mic.start();
      if (!stale()) _capture = capture;
      return capture;
    } catch (problem) {
      if (stale()) return null;
      microphoneOn = false;
      _note('No microphone: $problem');
      return null;
    }
  }

  // ------------------------------------------------------------------ after a failure

  /// Does again what failed. With [another], without the recordings that could not be had. The
  /// song keeps the place Shazam gave it.
  Future<void> tryAgain({bool another = false}) async {
    final match = this.match, pick = _pick, after = foundAfter;
    final skip = another ? {...?_pipeline?.refused} : const <String>{};
    if (match == null && pick == null) return listen();
    if (match == null) {
      final names = preparing;
      return start(another ? (artist: names.artist, title: names.title, link: null, file: null, sheetLink: pick!.sheetLink) : pick!,
          skip: skip);
    }
    final run = ++_run;
    bool stale() => run != _run;
    _begin(Phase.preparing);
    this.match = match;
    foundAfter = after;
    _status('Trying again');
    try {
      await _keepAwake(true);
      final capture = await _openMicrophone(stale);
      if (!stale()) await _join(match, capture, stale, skip: skip);
    } catch (problem) {
      if (!stale()) await _failBy(problem);
    }
  }

  // ------------------------------------------------------------------ storage

  /// Recordings that are in use: the song being played, and one being prepared.
  Set<String> get _inUse => {...?_pipeline?.working, if (live != null) ?song?.track.id};

  /// What the recordings on this phone take up.
  StorageUse get storage => _pipeline?.recordings.usage(settings.retention) ?? (count: 0, bytes: 0, next: null);

  void useRetention(Retention retention) {
    settings
      ..retention = retention
      ..save();
    _tidy();
    notifyListeners();
  }

  void deleteRecordings() {
    _forget(_pipeline?.recordings.clear(keep: _inUse));
    notifyListeners();
  }

  /// Deletes the recordings that are due. Android has no say in this: it happens while the app
  /// runs, at its start, when it comes back to the front, and when a song is left.
  void _tidy() {
    try {
      _forget(_pipeline?.recordings.tidy(settings.retention, keep: _inUse));
    } catch (problem) {
      debugPrint('[jazam] Recordings: $problem');
    }
  }

  /// What was set for a recording goes with it.
  void _forget(Set<String>? gone) {
    if (gone == null || gone.isEmpty) return;
    final before = settings.beatsPerBar.length;
    settings.beatsPerBar.removeWhere((id, _) => gone.contains(id));
    if (settings.beatsPerBar.length != before) settings.save();
  }

  bool _inSettings = false; // the user was sent there for the microphone

  /// Asks for the microphone, or opens Android's settings once Android no longer asks.
  Future<void> turnOnMicrophone() async {
    final asked = await mic.asks();
    if (await mic.ask()) return listen();
    if (asked || await mic.asks()) return; // the user has just said no
    _inSettings = true;
    await mic.openSettings();
  }

  /// The app is in front again.
  Future<void> resumed() async {
    _tidy();
    notifyListeners();
    if (!_inSettings) return;
    _inSettings = false;
    if (failure?.trouble == Trouble.microphone && await mic.allowed()) await listen();
  }

  void _progress(PrepareStatus status) {
    preparing = status;
    notifyListeners();
  }

  /// The song [job] prepares; null when the run is over by then.
  Future<PreparedSong?> _prepare(bool Function() stale, Future<PreparedSong> Function(SongPipeline pipeline) job) async {
    final pipeline = await _openPipeline();
    if (stale()) return null;
    final watch = Stopwatch()..start();
    final prepared = await job(pipeline);
    if (stale()) return null;
    _note('Recording ready after ${_seconds(watch)} (${prepared.track.id}, '
        '${fmtTime(prepared.timeline.duration)}); stages in ms: ${prepared.milliseconds}');
    _note(prepared.chords.message);
    return prepared;
  }

  void _follow(PreparedSong prepared, SyncTracker tracker, SyncLoop? loop) {
    loop?.start();
    song = prepared;
    this.tracker = tracker;
    this.loop = loop;
    live = _model(prepared, LivePlayer(tracker, prepared.analysis.duration));
    phase = Phase.live;
    notifyListeners();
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

  /// A provider was asked, and the song still has only the chords worked out from its sound.
  bool get lacksSheet => chordProvider != null && !(song?.chords.fromSheet ?? true);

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

  /// Why the sheet the user asked for last is not used; null when nothing went wrong.
  String? sheetProblem;

  ChordProvider? _readerOf(Uri sheetLink) => chordProviders.where((provider) => provider.accepts(sheetLink)).firstOrNull;

  void _useSourceOf(Uri sheetLink) {
    final provider = _readerOf(sheetLink);
    if (provider == null) return;
    settings
      ..chordSource = provider.id
      ..save();
  }

  /// Uses what the user picked while a song plays: only another sheet for this recording, or
  /// another recording altogether.
  Future<void> change(Pick pick) async {
    final song = this.song;
    final same = song != null && live != null && pick.file == null && (pick.link == null || pick.link == song.track.source?.link);
    if (!same) return start(pick);
    final link = pick.sheetLink;
    final artist = pick.artist.isEmpty ? song.artist : pick.artist, title = pick.title.isEmpty ? song.title : pick.title;
    if (link == null && artist == song.artist && title == song.title) return;
    final provider = link != null ? _readerOf(link) : chordProvider ?? chordProviders.firstOrNull;
    if (provider == null) return;
    await _change((pipeline) async {
      final next = await pipeline.placeSheet(song, provider, SheetRequest(artist: artist, title: title, link: link));
      return (next, provider.id);
    });
  }

  /// Places the chords of the song being played by the present settings. The song goes on under
  /// it: only the chords change, not the position.
  Future<void> _placeAgain() {
    final song = this.song;
    if (song == null || live == null) {
      notifyListeners();
      return Future.value();
    }
    return _change((pipeline) async => (await pipeline.place(song), null));
  }

  /// Swaps in what [job] makes of the song, with the chord source it came from if that is new.
  Future<void> _change(Future<(PreparedSong, String?)> Function(SongPipeline pipeline) job) async {
    final run = _run, turn = ++_placed;
    bool stale() => run != _run || turn != _placed;
    placing = true;
    sheetProblem = null;
    notifyListeners();
    try {
      final (next, source) = await job(await _openPipeline());
      final live = this.live;
      if (stale() || live == null) return;
      if (source != null && source != chordProvider?.id) {
        settings
          ..chordSource = source
          ..save();
      }
      song = next;
      this.live = _model(next, live.player);
      _note(next.chords.message);
    } catch (problem) {
      if (stale()) return;
      if (problem is SheetRejected) sheetProblem = problem.message;
      _note('The chords stay as they are: $problem');
    } finally {
      if (turn == _placed) {
        placing = false;
        notifyListeners();
      }
    }
  }

  Future<void> _failBy(Object problem) {
    _note('Failed: $problem');
    return _fail(Failure.of(problem));
  }

  Future<void> _fail(Failure why) async {
    await _release();
    failure = why;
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
    } catch (_) {
      // Nothing to release when the microphone never started.
    }
    await _keepAwake(false);
  }

  /// Whether the screen stays on. Without that the app works as well.
  Future<void> _keepAwake(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } catch (problem) {
      debugPrint('[jazam] Screen lock: $problem');
    }
  }

  /// Back to the start.
  Future<void> stop() async {
    _run++;
    await _release();
    live = null;
    failure = null;
    phase = Phase.idle;
    status = '';
    _tidy();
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
