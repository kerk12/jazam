// What the user chooses, and what it does to the song being played.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/session.dart';
import 'package:jazam/core/chord_provider.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/pipeline.dart';
import 'package:jazam/core/recordings.dart';
import 'package:jazam/core/settings.dart';
import 'package:jazam/core/shapes.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/song_provider.dart';
import 'package:jazam/core/tracker.dart';
import 'package:jazam/core/capture.dart';
import 'package:jazam/core/vocab.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jazam_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('settings', () {
    test('survive a restart', () {
      final file = File('${dir.path}/sub/settings.json');
      final first = Settings(file);
      expect((first.chordSource, first.sounding), (null, false));
      expect(first.beatsPerBar, isEmpty);
      first
        ..chordSource = 'b'
        ..sounding = true
        ..retention = Retention.month
        ..diagrams = Instrument.bass
        ..diagramsShown = false
        ..beatsPerBar['one-a1'] = 3
        ..save();
      final second = Settings(file);
      expect((second.chordSource, second.sounding), ('b', true));
      expect((second.diagrams, second.diagramsShown, second.retention), (Instrument.bass, false, Retention.month));
      expect(second.beatsPerBar, {'one-a1': 3});
    });

    test('that cannot be read give the defaults', () {
      final file = File('${dir.path}/settings.json');
      for (final text in ['', '[]', '{"chordSource": 3, "sounding": "yes", "diagrams": "harp", "beatsPerBar": {"x": "y"}}']) {
        file.writeAsStringSync(text);
        final settings = Settings(file);
        expect((settings.chordSource, settings.sounding), (null, false));
        expect(settings.beatsPerBar, isEmpty);
      }
    });
  });

  group('from a link or a file', () {
    Session session({List<ChordProvider> chords = const [], NoMicrophone? mic}) {
      final songs = [FakeSongs('one', ['a1'])];
      return Session(
        microphone: mic ?? NoMicrophone(),
        songProviders: songs,
        chordProviders: chords,
        pipeline: SongPipeline(cacheDir: '${dir.path}/jazam', decodeToWav: (input, wav) => File(input).copy(wav), songProviders: songs),
      );
    }

    test('the names come from the recording, and nothing counts before the song is heard', () async {
      final it = session(mic: SilentMicrophone());
      final names = <String>{};
      it.addListener(() => names.add('${it.preparing.artist}/${it.preparing.title}'));
      await it.start((artist: '', title: '', link: Uri.parse('https://one.example/a7'), file: null, sheetLink: null));
      expect((it.phase, it.failure, it.microphoneOn), (Phase.live, null, true));
      expect(names, {'/', 'Linked/Song'});
      expect((it.song!.artist, it.song!.title, it.song!.track.id), ('Linked', 'Song', 'one-a7'));
      expect((it.live!.state.known, it.live!.player.playing, it.tracker!.position()), (false, false, null));
      expect(it.songPosition, isNull);

      // The first match locks on at once.
      it.tracker!.observe(3, monotonicClock());
      expect((it.live!.state.known, it.live!.player.playing), (true, true));
      expect(it.live!.state.position, closeTo(3, 0.1));
      await it.stop();
      expect(it.phase, Phase.idle);
    });

    test('listening again leaves the song being played', () async {
      final it = session(mic: SilentMicrophone());
      await it.start((artist: '', title: '', link: Uri.parse('https://one.example/a7'), file: null, sheetLink: null));
      expect((it.phase, it.loop != null), (Phase.live, true));
      final listening = it.listen(); // the room is silent, so it listens until it is stopped
      await pumpEventQueue();
      expect((it.phase, it.live, it.loop, it.tracker, it.status), (Phase.listening, null, null, null, 'listening, attempt 1'));
      await it.stop();
      await listening;
      expect(it.phase, Phase.idle);
    });

    test('works without the microphone, by hand', () async {
      final it = session();
      await it.start((artist: 'Anna', title: 'Rain', link: null, file: null, sheetLink: null));
      expect((it.phase, it.microphoneOn, it.song!.title), (Phase.live, false, 'Rain'));
      it.live!.nextChord();
      expect(it.live!.state.known, isTrue);
      expect(it.live!.player.playing, isFalse, reason: 'nobody heard it');
    });

    test('a file moves into the cache, once', () async {
      String copy(String folder) => (File('${dir.path}/picked/$folder/Anna - Rain.wav')
            ..createSync(recursive: true)
            ..writeAsBytesSync(recording))
          .path;
      final it = session(), first = copy('1'), second = copy('2');
      await it.start((artist: '', title: '', link: null, file: first, sheetLink: null));
      expect((it.song!.artist, it.song!.title), ('Anna', 'Rain'));
      final id = it.song!.track.id;
      expect(id, startsWith('file-'));
      expect(File('${dir.path}/jazam/audio/$id.wav').existsSync(), isTrue);
      expect(Directory('${dir.path}/picked/1').existsSync(), isFalse);
      await it.start((artist: '', title: '', link: null, file: second, sheetLink: null));
      expect(it.song!.track.id, id);
      expect(Directory('${dir.path}/picked/2').existsSync(), isFalse);
      expect(Directory('${dir.path}/jazam/audio').listSync(), hasLength(1));
    });

    test('a sheet link chooses the provider that reads it', () async {
      final other = FakeChords((_) async => null, id: 'other'), chords = FakeChords((_) async => null);
      final it = session(chords: [chords, other])..settings.chordSource = recordingSource;
      final link = Uri.parse('https://chords.example/7');
      await it.start((artist: '', title: '', link: Uri.parse('https://one.example/a1'), file: null, sheetLink: link));
      expect((it.settings.chordSource, chords.requests.single.link), (chords.id, link));
      expect(it.song!.chords.fromSheet, isFalse);
    });
  });

  group('recordings', () {
    test('are deleted by the setting, but never the song being played', () async {
      final songs = [FakeSongs('one', ['a1'])];
      var now = DateTime(2026, 12, 1);
      final pipeline = SongPipeline(
          cacheDir: dir.path, decodeToWav: (input, wav) => File(input).copy(wav), songProviders: songs, now: () => now);
      final it = Session(microphone: SilentMicrophone(), songProviders: songs, pipeline: pipeline);
      Pick pick(String id) => (artist: '', title: '', link: Uri.parse('https://one.example/$id'), file: null, sheetLink: null);
      Set<String> saved() => {for (final file in Directory('${dir.path}/audio').listSync()) file.uri.pathSegments.last};

      await it.start(pick('a'));
      await it.useBeatsPerBar(3);
      expect(it.storage.count, 1);
      expect(it.settings.beatsPerBar, {'one-a': 3});
      now = now.add(const Duration(days: 2));
      await it.resumed(); // back in front, long after its time
      it.deleteRecordings();
      expect(saved(), {'one-a.m4a'});
      await it.stop();
      expect(saved(), isEmpty);
      expect(it.storage.count, 0);
      expect(it.settings.beatsPerBar, isEmpty);

      it.useRetention(Retention.song);
      await it.start(pick('a'));
      await it.start(pick('b')); // leaves the first
      expect(saved(), {'one-b.m4a'});
      it.useRetention(Retention.week);
      await it.stop();
      expect(it.storage.count, 1);
      it.useRetention(Retention.song); // a shorter time counts at once
      expect(it.storage.count, 0);
    });
  });

  group('a change while a song plays', () {
    /// A session in the middle of a song, whose sheet has the right chords for capo 2.
    Future<(Session, FakeChords, SyncTracker)> playing({Settings? settings}) async {
      late Sheet right;
      final chords = FakeChords((_) async => right);
      final session = Session(
        microphone: NoMicrophone(),
        chordProviders: [chords],
        settings: settings,
        pipeline: SongPipeline(
          cacheDir: dir.path,
          decodeToWav: (input, wav) => File(input).copy(wav),
          songProviders: [FakeSongs('one', ['a1'])],
        ),
      );
      final pipeline = SongPipeline(
        cacheDir: dir.path,
        decodeToWav: (input, wav) => File(input).copy(wav),
        songProviders: [FakeSongs('one', ['a1'])],
      );
      final song = await pipeline.prepare(const SongRequest(artist: 'Artist', title: 'Song'));
      final heard = [for (final s in song.timeline.decodedSegments()) if (s.label != noChord) transposeLabel(s.label, -2)];
      right = Sheet.fromSections([('Verse', [heard])], capo: 2);
      final tracker = SyncTracker(clock: () => 0)..setAnchor(5, heardAt: 0);
      session
        ..song = song
        ..live = LiveModel(song.analysis, LivePlayer(tracker, song.analysis.duration)..latencyOffset = 0.05)
        ..phase = Phase.live;
      return (session, chords, tracker);
    }

    test('of the source changes the chords, not the position', () async {
      final (session, chords, tracker) = await playing();
      final recorded = session.live!;
      final looks = <bool>[];
      session.addListener(() => looks.add(session.placing));
      await session.useSource(chords.id);
      expect(looks.first, isTrue);
      expect(looks.last, isFalse);
      expect(session.song!.chords.fromSheet, isTrue, reason: session.song!.chords.message);
      final placed = session.live!;
      expect((placed.capo, placed.hasSecondSet, placed.chart.first.name), (2, true, 'Verse'));
      expect(identical(placed.player, recorded.player), isTrue);
      expect((tracker.position(), placed.player.latencyOffset), (5.0, 0.05));

      session.showSounding(true);
      expect(placed.extended, isTrue);
      // A bass has no capo; the choice for guitar comes back after it.
      session
        ..showSounding(false)
        ..useDiagrams(Instrument.bass);
      expect((placed.extended, session.settings.sounding), (true, false));
      session.useDiagrams(Instrument.guitar);
      expect(placed.extended, isFalse);
      session.showSounding(true);
      await session.useSource(recordingSource);
      expect(session.live!.hasSecondSet, isFalse);
      await session.useSource(chords.id); // from the cache, and still as it sounds
      expect(session.live!.extended, isTrue);
      expect(chords.requests, hasLength(1));
    });

    test('to another sheet needs no new recording, and one that does not fit changes nothing', () async {
      final (session, chords, tracker) = await playing(settings: Settings()..chordSource = recordingSource);
      final link = session.song!.track.source!.link;
      Pick pick({String title = 'Song', String? sheet, Uri? recording}) => (
            artist: 'Artist',
            title: title,
            link: recording ?? link,
            file: null,
            sheetLink: sheet == null ? null : Uri.parse(sheet),
          );
      await session.change(pick());
      expect(chords.requests, isEmpty, reason: 'nothing was changed');

      final good = chords.answer;
      chords.answer = (_) async => null;
      await session.change(pick(sheet: 'https://chords.example/7'));
      expect(session.sheetProblem, 'Jazam could not read that sheet.');
      chords.answer = (_) async => Sheet.fromSections([('A', [['C#', 'Ebm', 'F#', 'Bbm', 'C#', 'F#']])]);
      await session.change(pick(sheet: 'https://chords.example/7'));
      expect(session.sheetProblem, 'That sheet does not fit this recording.');
      expect((session.settings.chordSource, session.song!.chords.fromSheet), (recordingSource, false));

      chords.answer = good;
      await session.change(pick(title: 'Other name'));
      expect((session.sheetProblem, session.song!.chords.fromSheet, session.song!.title), (null, true, 'Other name'));
      expect((session.settings.chordSource, chords.requests.last.link), (chords.id, null));
      expect((session.phase, tracker.position()), (Phase.live, 5.0));

      await session.change(pick(recording: Uri.parse('https://one.example/b2')));
      expect((session.song!.track.id, session.live!.state.known), ('one-b2', false));
    });

    test('of the beats in a bar is kept for this recording', () async {
      final file = File('${dir.path}/settings.json');
      final (session, _, _) = await playing(settings: Settings(file)..chordSource = recordingSource);
      expect(session.live!.beatsPerBar, 4);
      await session.useBeatsPerBar(3);
      expect(session.live!.beatsPerBar, 3);
      expect(Settings(file).beatsPerBar, {'one-a1': 3});
    });

    test('is dropped when the song is left, and the last of two wins', () async {
      final (session, chords, _) = await playing();
      final first = session.useSource(chords.id), second = session.useSource(recordingSource);
      await Future.wait([first, second]);
      expect(session.song!.chords.fromSheet, isFalse);
      expect(session.placing, isFalse);
      final late = session.useSource(chords.id);
      await session.stop();
      await late;
      expect(session.live, isNull);
    });
  });
}
