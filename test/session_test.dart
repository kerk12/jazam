// What the user chooses, and what it does to the song being played.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/session.dart';
import 'package:jazam/core/chord_provider.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/pipeline.dart';
import 'package:jazam/core/settings.dart';
import 'package:jazam/core/shapes.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/song_provider.dart';
import 'package:jazam/core/tracker.dart';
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
        ..diagrams = Instrument.bass
        ..diagramsShown = false
        ..beatsPerBar['one-a1'] = 3
        ..save();
      final second = Settings(file);
      expect((second.chordSource, second.sounding), ('b', true));
      expect((second.diagrams, second.diagramsShown), (Instrument.bass, false));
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
