/// From "this is the song" to chords placed in time: the orchestration of the PoC's poc.py.
///
/// Finds and downloads the reference recording through a [SongProvider], analyses it, places a
/// [ChordProvider]'s sheet on it (or uses the chords decoded from the audio), and builds the
/// fingerprint index that live sync needs. The files both kinds of provider give are cached here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'align.dart';
import 'chord_provider.dart';
import 'chords.dart';
import 'dsp/resample.dart';
import 'fingerprint.dart';
import 'identify.dart';
import 'prepare_status.dart';
import 'sheet.dart';
import 'song_provider.dart';
import 'timeline.dart';
import 'titles.dart';
import 'util.dart';
import 'wav.dart';

const minCoverage = 0.6; // a sheet has to give this share of the beats a chord ...
const minFit = -0.08; // ... and fit the audio this well, or the chords decoded from the audio are used
const sheetTimeout = Duration(seconds: 40); // a provider slower than this counts as failed

/// The audio of one song, on this device.
class Track {
  Track({required this.id, required this.path, required this.title, this.providerId, this.source});
  final String id; // recording id: '<provider id>-<source id>', or 'file-<hash>' for a file of the user's
  final String path;
  String title;
  final String? providerId; // null for a file of the user's
  final SongSource? source;
}

/// No provider has a recording of the song.
class SongNotFound extends SongUnavailable {
  const SongNotFound(super.message);
}

/// Looking for the recording or fetching it did not get through to [who].
class LookupFailed implements Exception {
  const LookupFailed(this.who, this.cause);
  final String who;
  final Object cause;
  @override
  String toString() => '$who could not be reached: $cause';
}

/// The phone cannot decode the recording.
class UnreadableAudio implements Exception {
  const UnreadableAudio(this.cause);
  final Object cause;
  @override
  String toString() => 'The audio cannot be read: $cause';
}

/// A sheet the user asked for cannot be used. [message] says why, for the screen.
class SheetRejected implements Exception {
  const SheetRejected(this.message);
  final String message;
  @override
  String toString() => message;
}

/// [SongPipeline.prepare] was told to stop.
class PrepareCancelled implements Exception {
  const PrepareCancelled();
  @override
  String toString() => 'Cancelled';
}

/// Shazam track id -> the recording used for it last time (the PoC's songs.json).
class SongStore {
  SongStore(String cacheDir) : _file = File('$cacheDir/songs.json');

  final File _file;

  Map<String, dynamic> _read() {
    try {
      return jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  /// (provider id, recording), or null when the song is new.
  (String, SongSource)? remembered(String key) {
    final entry = _read()[key];
    if (entry is! Map) return null; // never heard, or written by an older version
    final {'provider': provider, 'id': id, 'title': title, 'link': link} = entry;
    if (provider is! String || id is! String || title is! String) return null;
    return (provider, SongSource(id: id, title: title, link: link is String ? Uri.tryParse(link) : null));
  }

  void remember(String key, String providerId, SongSource source) {
    final songs = _read()
      ..[key] = {'provider': providerId, 'id': source.id, 'title': source.title, 'link': source.link?.toString()};
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(songs));
  }
}

/// (sheet or null, reason there is none). Never throws: a missing sheet is a normal outcome.
Future<(Sheet?, String?)> fetchSheet(ChordProvider provider, SheetRequest request, {Duration timeout = sheetTimeout}) async {
  final link = request.link;
  try {
    if (link != null && !provider.accepts(link)) return (null, '${provider.name} cannot read $link');
    final sheet = await provider.find(request).timeout(timeout);
    if (sheet == null || sheet.tokens.isEmpty) return (null, '${provider.name} has no chord sheet for this song');
    return (sheet, null);
  } on TimeoutException {
    return (null, '${provider.name} took too long to answer');
  } catch (error) {
    return (null, '${provider.name} lookup failed: $error');
  }
}

class ChordChoice {
  ChordChoice(this.analysis, this.notes, this.message, {this.alignment, this.beatsPerBar = 4});

  final Analysis analysis;
  final (String, String) notes; // names of its two chord sets, for the header
  final String message; // what was chosen and why, one line
  final Alignment? alignment; // set when the sheet was used
  final int beatsPerBar;

  bool get fromSheet => alignment != null;
}

String _signed(double value, int digits) => '${value >= 0 ? '+' : ''}${value.toStringAsFixed(digits)}';

/// The sheet's chords when it fits the recording, else the chords decoded from the audio.
/// [source] names where the sheet came from; [problem] says why there is none. Without
/// [beatsPerBar] the sheet decides how long a bar is, or it is 4.
ChordChoice chooseChords(Sheet? sheet, String? problem, Timeline timeline, {String source = 'the sheet', int? beatsPerBar}) {
  if (sheet != null) {
    final result = align(sheet, timeline);
    if (result.coverage >= minCoverage && result.fit >= minFit) {
      final capo = sheet.capo != 0 ? 'capo ${sheet.capo}' : 'no capo';
      var written = '$source \u{b7} as written ($capo)';
      if (result.transpose != 0 && result.transpose != sheet.capo % 12) {
        written = '$source \u{b7} as written (sounds ${result.transpose} semitones higher)';
      }
      final about = [if (sheet.credit.isNotEmpty) sheet.credit, capo].join(', ');
      final per = beatsPerBar ?? result.beatsPerBar;
      return ChordChoice(
        per == result.beatsPerBar ? result.analysis : result.analysis.withBeats(barAlignedBeats(timeline, result.path, per)),
        (written, '$source \u{b7} sounding pitch'),
        'Chords from $source ($about), placed on ${timeline.intervals} beats '
        '(fit ${_signed(result.fit, 3)}, ${result.jumps} jumps, transposed +${result.transpose})',
        alignment: result,
        beatsPerBar: per,
      );
    }
    problem = 'the sheet does not fit this recording '
        '(covers ${(result.coverage * 100).toStringAsFixed(0)}%, fit ${_signed(result.fit, 3)})';
  }
  return ChordChoice(
    timeline.fallbackAnalysis(beatsPerBar: beatsPerBar ?? 4),
    ('decoded from the audio', 'decoded from the audio'),
    'Using chords decoded from the audio${problem == null ? '' : ': $problem'}',
    beatsPerBar: beatsPerBar ?? 4,
  );
}

/// What the analysis of one recording gives.
class Recording {
  Recording(this.timeline, this.index, this.milliseconds);
  final Timeline timeline;
  final ReferenceIndex? index;
  final Map<String, int> milliseconds; // how long each stage took
}

/// Analyse a WAV file. Give [cached] to skip the analysis and only build the fingerprint index.
///
/// [onDuration] and [onTimeline] are called as soon as each is known, while the rest goes on.
Recording analyseWav(
  String wavPath, {
  Timeline? cached,
  bool wantIndex = true,
  void Function(String stage)? onStage,
  void Function(double seconds)? onDuration,
  void Function(Timeline timeline)? onTimeline,
}) {
  final stage = onStage ?? (_) {};
  final ms = <String, int>{};
  final clock = Stopwatch()..start();
  void lap(String name) {
    ms[name] = clock.elapsedMilliseconds;
    clock.reset();
  }

  stage('Decoding audio');
  final audio = decodeWavMono(File(wavPath).readAsBytesSync());
  lap('read');
  onDuration?.call(audio.samples.length / audio.sampleRate);
  var timeline = cached;
  if (timeline == null) {
    final y = resampleTo(audio.samples, audio.sampleRate, analysisRate);
    lap('resample');
    final trace = TimelineTrace();
    timeline = buildTimeline(y, onStage: stage, trace: trace);
    ms.addAll(trace.milliseconds);
    clock.reset();
  }
  onTimeline?.call(timeline);
  ReferenceIndex? index;
  if (wantIndex) {
    stage('Fingerprinting the recording');
    index = ReferenceIndex(audio.samples, audio.sampleRate);
    lap('fingerprint');
  }
  return Recording(timeline, index, ms);
}

// Built here, away from any caller's variables, so that only these values travel to the isolate.
Recording Function() _analysisJob(String wavPath, Timeline? cached, bool wantIndex, SendPort news) => () => analyseWav(
      wavPath,
      cached: cached,
      wantIndex: wantIndex,
      onStage: news.send,
      onDuration: news.send,
      onTimeline: news.send,
    );

ChordChoice Function() _chordsJob(Sheet? sheet, String? problem, Timeline timeline, String source, int? beatsPerBar) =>
    () => chooseChords(sheet, problem, timeline, source: source, beatsPerBar: beatsPerBar);

String Function() _hashJob(String path) => () => contentHash(File(path));

/// [analyseWav] off the calling isolate, so a UI stays alive.
Future<Recording> analyseWavInIsolate(
  String wavPath, {
  Timeline? cached,
  bool wantIndex = true,
  void Function(String stage)? onStage,
  void Function(double seconds)? onDuration,
  void Function(Timeline timeline)? onTimeline,
}) async {
  final port = ReceivePort();
  final subscription = port.listen((message) => switch (message) {
        final String stage => onStage?.call(stage),
        final double seconds => onDuration?.call(seconds),
        final Timeline timeline => onTimeline?.call(timeline),
        _ => null,
      });
  try {
    return await Isolate.run(_analysisJob(wavPath, cached, wantIndex, port.sendPort));
  } finally {
    await subscription.cancel();
    port.close();
  }
}

/// Turns a compressed audio file into a WAV file (any rate, any channel count).
typedef WavDecoder = Future<void> Function(String inputPath, String wavPath);

class PreparedSong {
  PreparedSong({
    required this.track,
    required this.artist,
    required this.title,
    required this.timeline,
    required this.index,
    required this.sheet,
    required this.chords,
    required this.milliseconds,
  });

  final Track track;
  final String artist;
  final String title;
  final Timeline timeline;
  final ReferenceIndex? index;
  final Sheet? sheet;
  final ChordChoice chords;
  final Map<String, int> milliseconds;

  Analysis get analysis => chords.analysis;

  PreparedSong _with(Sheet? sheet, ChordChoice chords, {String? artist, String? title}) => PreparedSong(
        track: track,
        artist: artist ?? this.artist,
        title: title ?? this.title,
        timeline: timeline,
        index: index,
        sheet: sheet,
        chords: chords,
        milliseconds: milliseconds,
      );
}

class SongPipeline {
  /// The providers stay the caller's to close.
  SongPipeline({
    required this.cacheDir,
    required this.decodeToWav,
    this.songProviders = const [],
    this.chordProvider,
    this.beatsPerBar,
  }) : songs = SongStore(cacheDir) {
    try {
      _workDir.deleteSync(recursive: true); // what a run that was killed left behind
    } catch (_) {}
  }

  final String cacheDir;
  final WavDecoder decodeToWav;
  final List<SongProvider> songProviders; // in order of preference
  ChordProvider? chordProvider; // null: always the chords decoded from the audio
  int? Function(String recordingId)? beatsPerBar; // what the user set for a recording
  final SongStore songs;

  /// Recordings that could not be had, by [SongSource.id], since the app started.
  final Set<String> refused = {};

  final Map<String, String> _taken = {}; // where the user's files went, for another try

  Directory get _workDir => Directory('$cacheDir/work');

  /// [prepare] for a song Shazam named, without the recordings in [skip].
  Future<PreparedSong> prepareMatch(
    SongMatch match, {
    Set<String> skip = const {},
    void Function(PrepareStatus status)? onProgress,
    void Function(String stage)? onStage,
    void Function(String line)? onNote,
    bool Function()? cancelled,
  }) =>
      prepare(
        SongRequest(artist: match.artist, title: match.title, skip: skip),
        songKey: match.key,
        hint: match.link,
        onProgress: onProgress,
        onStage: onStage,
        onNote: onNote,
        cancelled: cancelled,
      );

  /// Everything the display needs for the song in [request], or in the audio file [file]. With
  /// [takeFile] that file is a copy made for the app, and moves into its cache.
  ///
  /// A name missing from the request comes from the recording's title.
  ///
  /// Without a link in the request, the recording is the one used last time for [songKey]
  /// (Shazam's track id), then the one at [hint] (a link Shazam lists), then what a search
  /// finds. When it cannot be had, another is searched for once. A link in the request is what
  /// the user asked for, and is never swapped for another recording.
  ///
  /// [onProgress] is for a screen; [onStage] and [onNote] are for a log.
  Future<PreparedSong> prepare(
    SongRequest request, {
    String? file,
    bool takeFile = false,
    String? songKey,
    Uri? hint,
    Uri? sheetLink,
    bool useSheet = true,
    bool wantIndex = true,
    bool useCache = true,
    void Function(PrepareStatus status)? onProgress,
    void Function(String stage)? onStage,
    void Function(String line)? onNote,
    bool Function()? cancelled,
  }) async {
    void check() {
      if (cancelled?.call() ?? false) throw const PrepareCancelled();
    }

    void stage(String text) {
      check();
      onStage?.call(text);
    }

    final chordProvider = this.chordProvider; // a change of source in the meantime is for later
    var status = PrepareStatus(
        artist: request.artist,
        title: request.title,
        sheetStep: chordProvider == null || !useSheet ? null : Progress.waiting, sheetFrom: chordProvider?.name);
    var over = false; // a sheet that comes in after the song failed is no news
    void progress(PrepareStatus next) {
      status = next;
      if (!over && !(cancelled?.call() ?? false)) onProgress?.call(next);
    }

    final ms = <String, int>{};
    final clock = Stopwatch()..start();
    void lap(String name) {
      ms[name] = (ms[name] ?? 0) + clock.elapsedMilliseconds;
      clock.reset();
    }

    await _workDir.create(recursive: true);
    final work = await _workDir.createTemp('song');
    try {
      final Track track;
      var artist = request.artist, title = request.title;
      Future<(Sheet?, String?, bool)>? sheetFuture;

      // The sheet is usually a small web request; it runs while the recording downloads and is analysed.
      void startSheet(String recordingId, String recordingTitle) {
        final (byArtist, called) = splitTitle(recordingTitle);
        if (artist.isEmpty) artist = byArtist;
        if (title.isEmpty) title = called;
        progress(status.copyWith(artist: artist, title: title));
        final provider = chordProvider;
        if (provider == null || sheetFuture != null) return;
        final sheetClock = Stopwatch()..start();
        if (useSheet) progress(status.copyWith(sheetStep: Progress.running));
        sheetFuture = _sheet(provider, recordingId, SheetRequest(artist: artist, title: title, link: sheetLink),
                useSheet: useSheet, useCache: useCache)
            .then((result) {
          ms['sheet'] = sheetClock.elapsedMilliseconds;
          final sheet = result.$1;
          if (useSheet) progress(status.copyWith(sheetStep: sheet == null ? Progress.skipped : Progress.done, sheet: sheet));
          return result;
        });
      }

      if (file != null) {
        final name = file.split(RegExp(r'[\\/]')).last;
        final stem = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
        progress(status.copyWith(recording: Progress.running));
        final path = _taken[file] ?? file;
        final id = 'file-${await Isolate.run(_hashJob(path))}';
        check();
        track = Track(id: id, path: takeFile ? _taken[file] = await _takeFile(path, id) : path, title: stem);
        startSheet(track.id, track.title);
      } else {
        stage('Finding the recording');
        progress(status.copyWith(recording: Progress.running));
        var (provider, source) = await _findSong(request, songKey: songKey, hint: hint);
        lap('find');
        Track? got;
        for (var retried = false; got == null; retried = true) {
          check();
          startSheet('${provider.id}-${source.id}', source.title);
          stage('Downloading the recording');
          progress(status.copyWith(recordingFrom: provider.name));
          var shown = -1;
          try {
            got = await _download(provider, source, work, cancelled: cancelled, onProgress: (received, total) {
              final percent = total > 0 ? 100 * received ~/ total : 0;
              if (percent != shown && !(cancelled?.call() ?? false)) {
                onStage?.call('Downloading the recording (${shown = percent}%)');
                if (total > 0) progress(status.copyWith(downloaded: received / total));
              }
            });
          } on SongUnavailable catch (problem) {
            check(); // stopping a download may look like a failure
            refused.add(source.id);
            if (retried || request.link != null) rethrow;
            onNote?.call('${provider.name} cannot give "${source.title}" ($problem); looking for another');
            final (SongProvider, SongSource) next;
            try {
              next = await _search(SongRequest(
                artist: request.artist,
                title: request.title,
                skip: {...request.skip, source.id},
              ));
            } catch (_) {
              throw problem; // says more than "nothing else was found"
            }
            (provider, source) = next;
          } catch (problem) {
            check();
            throw LookupFailed(provider.name, problem);
          }
        }
        track = got;
        lap('download');
      }
      check();
      progress(status.copyWith(recording: Progress.done, beats: Progress.running));

      var wavPath = track.path;
      if (!track.path.toLowerCase().endsWith('.wav')) {
        stage('Decoding audio');
        wavPath = '${work.path}/decoded.wav'; // large, and quick to make again
        try {
          await decodeToWav(track.path, wavPath);
        } catch (problem) {
          check();
          throw UnreadableAudio(problem);
        }
      }
      lap('decode');

      final timelineFile = File('$cacheDir/timeline/${track.id}.json');
      final cached = useCache && timelineFile.existsSync() ? await Timeline.load(timelineFile.path) : null;
      stage(cached != null ? 'Loading cached analysis' : 'Analysing the recording');
      void timelineIn(Timeline timeline) => progress(status.copyWith(
            beats: Progress.done,
            duration: timeline.duration,
            timeline: timeline,
            segments: timeline.decodedSegments(),
            chords: Progress.running,
          ));
      if (cached != null) timelineIn(cached);
      final recording = await analyseWavInIsolate(
        wavPath,
        cached: cached,
        wantIndex: wantIndex,
        onStage: (text) {
          if (!(cancelled?.call() ?? false)) onStage?.call(text);
        },
        onDuration: (seconds) => progress(status.copyWith(duration: seconds)),
        onTimeline: cached == null ? timelineIn : null,
      );
      if (cached == null) await recording.timeline.save(timelineFile.path);
      ms.addAll(recording.milliseconds);

      final (sheet, problem, fresh) = await (sheetFuture ?? Future.value((null, null, false)));
      check();
      if (sheet != null) await _saveSheet(chordProvider!, sheet, track.id, overwrite: fresh);
      stage('Placing the chords');
      clock.reset();
      final chords = await _chords(chordProvider, sheet, problem, recording.timeline, track.id);
      lap('align');
      check();
      progress(status.copyWith(chords: Progress.done, segments: chords.analysis.chords()));

      final source = track.source;
      if (songKey != null && source != null) songs.remember(songKey, track.providerId!, source);
      if (title.isNotEmpty) track.title = artist.isNotEmpty ? '$artist - $title' : title;
      return PreparedSong(
        track: track,
        artist: artist,
        title: title,
        timeline: recording.timeline,
        index: recording.index,
        sheet: sheet,
        chords: chords,
        milliseconds: ms,
      );
    } finally {
      over = true;
      try {
        await work.delete(recursive: true);
      } catch (_) {
        // Swept when the next pipeline is made.
      }
    }
  }

  Future<ChordChoice> _chords(ChordProvider? provider, Sheet? sheet, String? problem, Timeline timeline, String recordingId) =>
      Isolate.run(_chordsJob(sheet, problem, timeline, provider?.name ?? 'the sheet', beatsPerBar?.call(recordingId)));

  /// [song] with the sheet [provider] has for [request], which the user asked for by its link or
  /// by the names of the song. Throws [SheetRejected] when that cannot be had or does not fit.
  Future<PreparedSong> placeSheet(PreparedSong song, ChordProvider provider, SheetRequest request) async {
    final id = song.track.id;
    final (sheet, problem) = await fetchSheet(provider, request);
    if (sheet == null) {
      throw SheetRejected(request.link == null ? 'There is no sheet under this name.' : 'Jazam could not read that sheet.');
    }
    final chords = await _chords(provider, sheet, problem, song.timeline, id);
    if (!chords.fromSheet) throw const SheetRejected('That sheet does not fit this recording.');
    await _saveSheet(provider, sheet, id, overwrite: true);
    return song._with(sheet, chords, artist: request.artist, title: request.title);
  }

  /// [song] with its chords from the present [chordProvider], and with the present beats in a
  /// bar. Nothing is downloaded or analysed again.
  Future<PreparedSong> place(PreparedSong song) async {
    final provider = chordProvider, id = song.track.id;
    Sheet? sheet;
    String? problem;
    if (provider != null) {
      final request = SheetRequest(artist: song.artist, title: song.title);
      final bool fresh;
      (sheet, problem, fresh) = await _sheet(provider, id, request, useSheet: true, useCache: true);
      if (sheet != null) await _saveSheet(provider, sheet, id, overwrite: fresh);
    }
    return song._with(sheet, await _chords(provider, sheet, problem, song.timeline, id));
  }

  // ---------------------------------------------------------------------- recordings

  Future<(SongProvider, SongSource)> _findSong(SongRequest request, {String? songKey, Uri? hint}) async {
    if (songProviders.isEmpty) throw const SongNotFound('This version of the app only uses audio files');
    final link = request.link;
    if (link != null) {
      final provider = _accepting(link);
      if (provider == null) throw const SongNotFound('This is not a link to a recording');
      final SongSource? source;
      try {
        source = await provider.find(request);
      } catch (problem) {
        throw LookupFailed(provider.name, problem);
      }
      if (source == null) throw SongNotFound('There is no recording at this link');
      return (provider, source);
    }

    final last = songKey == null ? null : songs.remembered(songKey);
    if (last != null && !request.skip.contains(last.$2.id)) {
      final provider = songProviders.where((provider) => provider.id == last.$1).firstOrNull;
      if (provider != null) return (provider, last.$2);
    }

    final hinted = hint == null ? null : _accepting(hint);
    if (hinted != null) {
      try {
        final source = await hinted.find(
            SongRequest(artist: request.artist, title: request.title, link: hint, skip: request.skip));
        if (source != null) return (hinted, source);
      } catch (_) {
        // Only a hint: the search below decides.
      }
    }
    return _search(request);
  }

  SongProvider? _accepting(Uri link) => songProviders.where((provider) => provider.accepts(link)).firstOrNull;

  /// The first provider that finds the song. A provider that fails does not stop the next one.
  Future<(SongProvider, SongSource)> _search(SongRequest request) async {
    LookupFailed? failure;
    for (final provider in songProviders) {
      try {
        final source = await provider.find(request);
        if (source != null) return (provider, source);
      } catch (problem) {
        failure ??= LookupFailed(provider.name, problem);
      }
    }
    if (failure != null) throw failure;
    throw SongNotFound('Not on ${[for (final provider in songProviders) provider.name].join(' or ')}');
  }

  /// The audio of [source], from the cache when it was downloaded before. A file enters the
  /// cache only when it is complete.
  Future<Track> _download(
    SongProvider provider,
    SongSource source,
    Directory work, {
    required void Function(int received, int total) onProgress,
    bool Function()? cancelled,
  }) async {
    final id = '${provider.id}-${source.id}';
    Track track(String path) =>
        Track(id: id, path: path, title: source.title, providerId: provider.id, source: source);
    final had = _audioOf(id);
    if (had != null) return track(had);
    final path = await provider.download(source, work.path, onProgress: onProgress, cancelled: cancelled);
    if (cancelled?.call() ?? false) throw const PrepareCancelled();
    return track(await _keep(path, id));
  }

  /// The cached audio of a recording.
  String? _audioOf(String id) {
    final audio = Directory('$cacheDir/audio');
    if (!audio.existsSync()) return null;
    for (final entry in audio.listSync().whereType<File>()) {
      final name = entry.uri.pathSegments.last;
      final dot = name.lastIndexOf('.');
      if ((dot < 0 ? name : name.substring(0, dot)) == id) return entry.path;
    }
    return null;
  }

  /// Moves complete audio into the cache.
  Future<String> _keep(String path, String id) async {
    final name = path.split(RegExp(r'[\\/]')).last;
    final extension = name.contains('.') ? name.substring(name.lastIndexOf('.')) : '';
    final audio = await Directory('$cacheDir/audio').create(recursive: true);
    return (await File(path).rename('${audio.path}/$id$extension')).path;
  }

  /// Moves the app's copy of a file of the user's into the cache, and the folder it came in away.
  Future<String> _takeFile(String path, String id) async {
    final had = _audioOf(id);
    if (had == path) return path;
    final kept = had ?? await _keep(path, id);
    try {
      if (had != null) await File(path).delete();
      await File(path).parent.delete(); // only when empty
    } catch (_) {}
    return kept;
  }

  // -------------------------------------------------------------------------- sheets

  File _sheetFile(ChordProvider provider, String recordingId) => File('$cacheDir/sheets/${provider.id}/$recordingId.json');

  /// (sheet, reason there is none, whether it was just looked up). Never throws.
  Future<(Sheet?, String?, bool)> _sheet(ChordProvider provider, String recordingId, SheetRequest request,
      {required bool useSheet, required bool useCache}) async {
    if (!useSheet) return (null, 'the sheet was switched off', false);
    if (useCache && request.link == null) {
      try {
        final json = jsonDecode(await _sheetFile(provider, recordingId).readAsString()) as Map<String, dynamic>;
        final sheet = Sheet.fromJson(json);
        if (sheet.tokens.isNotEmpty) return (sheet, null, false);
      } catch (_) {
        // Not cached, or not readable: ask the provider.
      }
    }
    final (sheet, problem) = await fetchSheet(provider, request);
    return (sheet, problem, sheet != null);
  }

  Future<void> _saveSheet(ChordProvider provider, Sheet sheet, String recordingId, {required bool overwrite}) async {
    final target = _sheetFile(provider, recordingId);
    if (!overwrite && target.existsSync()) return;
    await target.parent.create(recursive: true);
    await target.writeAsString(jsonEncode(sheet.toJson()));
  }
}
