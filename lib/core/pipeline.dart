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
import 'recordings.dart';
import 'sheet.dart';
import 'song_provider.dart';
import 'timeline.dart';
import 'titles.dart';
import 'util.dart';
import 'wav.dart';

const minCoverage = 0.6; // a sheet has to give this share of the beats a chord ...
const minFit = -0.08; // ... and fit the audio this well, or the chords decoded from the audio are used
const sheetTimeout = Duration(seconds: 40); // a provider slower than this counts as failed
const maxUploads = 3; // recordings tried until the room is heard in one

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

ReferenceIndex Function() _indexJob(String wavPath) => () {
      final audio = decodeWavMono(File(wavPath).readAsBytesSync());
      return ReferenceIndex(audio.samples, audio.sampleRate);
    };

/// Only the fingerprint index of a WAV file: enough to tell whether the room plays it.
Future<ReferenceIndex> indexWavInIsolate(String wavPath) => Isolate.run(_indexJob(wavPath));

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
    this.heard,
  });

  final Track track;
  final String artist;
  final String title;
  final Timeline timeline;
  final ReferenceIndex? index;
  final Sheet? sheet;
  final ChordChoice chords;
  final Map<String, int> milliseconds;

  /// Whether the room was heard in the recording before it was used. False: no upload was, and
  /// this is the first one found. Null: nobody checked, or the room was too quiet to tell.
  final bool? heard;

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
        heard: heard,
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
    DateTime Function()? now, // for tests
  }) : recordings = RecordingStore(cacheDir, now: now) {
    try {
      _workDir.deleteSync(recursive: true); // what a run that was killed left behind
    } catch (_) {}
  }

  final String cacheDir;
  final WavDecoder decodeToWav;
  final List<SongProvider> songProviders; // in order of preference
  ChordProvider? chordProvider; // null: always the chords decoded from the audio
  int? Function(String recordingId)? beatsPerBar; // what the user set for a recording
  final RecordingStore recordings;

  /// Recordings being prepared at the moment, which must not be deleted.
  final List<String> working = [];

  /// Recordings that could not be had, by [SongSource.id], since the app started.
  final Set<String> refused = {};

  final Map<String, String> _taken = {}; // where the user's files went, for another try

  Directory get _workDir => Directory('$cacheDir/work');

  /// [prepare] for a song Shazam named, without the recordings in [skip].
  Future<PreparedSong> prepareMatch(
    SongMatch match, {
    Set<String> skip = const {},
    bool? Function(Locator index)? inRoom,
    void Function(PrepareStatus status)? onProgress,
    void Function(String stage)? onStage,
    void Function(String line)? onNote,
    bool Function()? cancelled,
  }) =>
      prepare(
        SongRequest(artist: match.artist, title: match.title, skip: skip),
        songKey: match.key,
        hint: match.link,
        inRoom: inRoom,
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
  /// (Shazam's track id), then what a search finds, then the one at [hint] (a link Shazam
  /// lists). When it cannot be had, another is searched for once. A link in the request is what
  /// the user asked for, and is never swapped for another recording.
  ///
  /// [inRoom] says whether the room plays a recording, or null when it cannot tell. With it, a
  /// recording that was searched for is checked before it is analysed, and one the room does not
  /// play is replaced, up to [maxUploads] in all. When none fits, the first is used.
  ///
  /// [onProgress] is for a screen; [onStage] and [onNote] are for a log.
  Future<PreparedSong> prepare(
    SongRequest request, {
    String? file,
    bool takeFile = false,
    String? songKey,
    Uri? hint,
    bool? Function(Locator index)? inRoom,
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

    final mine = <String>[];
    void hold(String recordingId) {
      mine.add(recordingId);
      working.add(recordingId);
    }

    await _workDir.create(recursive: true);
    final work = await _workDir.createTemp('song');
    try {
      final Track track;
      var artist = request.artist, title = request.title;
      Future<(Sheet?, String?, bool)>? sheetFuture;
      String? sheetFor; // the recording that sheet is for
      Future<(Sheet?, String?)>? asked;
      final checked = inRoom != null && file == null && request.link == null;
      String? wavPath; // set once the audio is decoded
      ReferenceIndex? index; // made early, to check the recording against the room
      bool? heard; // what that check said

      Future<String> decode(Track of, String name) async {
        if (of.path.toLowerCase().endsWith('.wav')) return of.path;
        stage('Decoding audio');
        final wav = '${work.path}/$name.wav'; // large, and quick to make again
        try {
          await decodeToWav(of.path, wav);
        } catch (problem) {
          check();
          throw UnreadableAudio(problem);
        }
        return wav;
      }

      // The sheet is usually a small web request; it runs while the recording downloads and is analysed.
      void startSheet(String recordingId, String recordingTitle) {
        final (byArtist, called) = splitTitle(recordingTitle);
        if (artist.isEmpty) artist = byArtist;
        if (title.isEmpty) title = called;
        progress(status.copyWith(artist: artist, title: title));
        final provider = chordProvider;
        if (provider == null || sheetFor == recordingId) return;
        final sheetClock = Stopwatch()..start();
        if (useSheet && sheetFor == null) progress(status.copyWith(sheetStep: Progress.running));
        sheetFor = recordingId;
        // A sheet may be saved with a recording, so each one tried looks at its own. The
        // provider is still asked only once.
        final sheetRequest = SheetRequest(artist: artist, title: title, link: sheetLink);
        sheetFuture = _sheet(provider, recordingId, sheetRequest,
                useSheet: useSheet, useCache: useCache, lookup: () => asked ??= fetchSheet(provider, sheetRequest))
            .then((result) {
          if (sheetFor != recordingId) return result; // of a recording that was dropped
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
        hold(id);
        track = Track(id: id, path: takeFile ? _taken[file] = await _takeFile(path, id) : path, title: stem);
        startSheet(track.id, track.title);
      } else {
        stage('Finding the recording');
        progress(status.copyWith(recording: Progress.running));
        var (provider, source) = await _findSong(request, songKey: songKey, hint: hint);
        lap('find');
        final tried = <String>{}; // uploads the room does not play, by source id

        // Downloads the recording found, or once another when that one cannot be had. Also
        // says whether the download was needed: what was here before is not this song's to delete.
        Future<(Track, bool)> fetch() async {
          for (var retried = false;; retried = true) {
            check();
            final id = '${provider.id}-${source.id}';
            hold(id);
            startSheet(id, source.title);
            stage('Downloading the recording');
            progress(status.copyWith(recordingFrom: provider.name));
            final fresh = recordings.audioOf(id) == null;
            var shown = -1;
            try {
              final got = await _download(provider, source, work, cancelled: cancelled, onProgress: (received, total) {
                final percent = total > 0 ? 100 * received ~/ total : 0;
                if (percent != shown && !(cancelled?.call() ?? false)) {
                  onStage?.call('Downloading the recording (${shown = percent}%)');
                  if (total > 0) progress(status.copyWith(downloaded: received / total));
                }
              });
              return (got, fresh);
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
                  skip: {...request.skip, ...tried, source.id},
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
        }

        Future<void> drop(Track upload, bool fresh, String wav) async {
          mine.remove(upload.id);
          working.remove(upload.id);
          if (fresh) recordings.remove({upload.id});
          try {
            if (wav != upload.path) await File(wav).delete();
          } catch (_) {
            // Goes with the work folder.
          }
        }

        ({Track track, bool fresh, String wav, ReferenceIndex index})? first; // should none fit
        Track? got;
        while (got == null) {
          final Track upload;
          final bool fresh;
          try {
            (upload, fresh) = await fetch();
          } catch (problem) {
            if (first == null || problem is PrepareCancelled) rethrow;
            onNote?.call('No other upload could be had: $problem');
            break;
          }
          lap('download');
          if (!checked) {
            got = upload;
            break;
          }
          final wav = await decode(upload, 'decoded${tried.length}');
          lap('decode');
          stage('Checking the recording against the room');
          final made = await indexWavInIsolate(wav);
          lap('fingerprint');
          check();
          final verdict = inRoom(made);
          if (verdict != false) {
            (got, wavPath, index, heard) = (upload, wav, made, verdict);
            break;
          }
          onNote?.call('The room does not play "${source.title}"; looking for another upload');
          tried.add(source.id);
          if (songKey != null && recordings.usedFor(songKey)?.$2.id == source.id) recordings.forget(songKey);
          if (first == null) {
            first = (track: upload, fresh: fresh, wav: wav, index: made);
          } else {
            await drop(upload, fresh, wav);
          }
          if (tried.length >= maxUploads) break;
          try {
            (provider, source) = await _search(
                SongRequest(artist: request.artist, title: request.title, skip: {...request.skip, ...tried}));
          } catch (_) {
            break; // nothing else to try
          }
          progress(status.copyWith(downloaded: 0));
        }
        if (got == null) {
          // None was heard in the room. The first is what a search alone would have given.
          final kept = first!;
          (got, wavPath, index, heard) = (kept.track, kept.wav, kept.index, false);
          onNote?.call('No upload was heard in the room; using "${got.title}"');
          startSheet(got.id, got.title);
        } else if (first != null) {
          await drop(first.track, first.fresh, first.wav);
        }
        track = got;
      }
      check();
      progress(status.copyWith(recording: Progress.done, beats: Progress.running));

      wavPath ??= await decode(track, 'decoded');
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
        wantIndex: wantIndex && index == null,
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
      // Only a recording the room was heard in is taken again next time without a search.
      if (songKey != null && source != null && (!checked || heard == true)) recordings.use(songKey, track.id);
      if (title.isNotEmpty) track.title = artist.isNotEmpty ? '$artist - $title' : title;
      return PreparedSong(
        track: track,
        artist: artist,
        title: title,
        timeline: recording.timeline,
        index: index ?? recording.index,
        sheet: sheet,
        chords: chords,
        milliseconds: ms,
        heard: heard,
      );
    } finally {
      over = true;
      mine.forEach(working.remove);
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

    final last = songKey == null ? null : recordings.usedFor(songKey);
    if (last != null && !request.skip.contains(last.$2.id)) {
      final provider = songProviders.where((provider) => provider.id == last.$1).firstOrNull;
      if (provider != null) return (provider, last.$2);
    }

    // The link Shazam lists is what its own search found for the song, which is often a live take
    // or a cover. So it only helps when ours finds nothing.
    try {
      return await _search(request);
    } catch (_) {
      final hinted = hint == null ? null : _accepting(hint);
      if (hinted == null) rethrow;
      try {
        final source = await hinted.find(
            SongRequest(artist: request.artist, title: request.title, link: hint, skip: request.skip));
        if (source != null) return (hinted, source);
      } catch (_) {
        // Only a hint.
      }
      rethrow;
    }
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
    final had = recordings.audioOf(id);
    if (had != null) {
      if (!recordings.has(id)) recordings.add(id, title: source.title, provider: provider.id, source: source);
      return track(had);
    }
    final path = await provider.download(source, work.path, onProgress: onProgress, cancelled: cancelled);
    if (cancelled?.call() ?? false) throw const PrepareCancelled();
    recordings.add(id, title: source.title, provider: provider.id, source: source);
    return track(await _keep(path, id));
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
    final had = recordings.audioOf(id);
    if (had == path) return path;
    if (had == null || !recordings.has(id)) recordings.add(id, title: path.split(RegExp(r'[\\/]')).last);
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
      {required bool useSheet, required bool useCache, Future<(Sheet?, String?)> Function()? lookup}) async {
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
    final (sheet, problem) = await (lookup?.call() ?? fetchSheet(provider, request));
    return (sheet, problem, sheet != null);
  }

  Future<void> _saveSheet(ChordProvider provider, Sheet sheet, String recordingId, {required bool overwrite}) async {
    final target = _sheetFile(provider, recordingId);
    if (!overwrite && target.existsSync()) return;
    await target.parent.create(recursive: true);
    await target.writeAsString(jsonEncode(sheet.toJson()));
  }
}
