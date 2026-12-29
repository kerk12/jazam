// The pipeline between made-up providers: what is asked, in which order, and what is kept.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/chord_provider.dart';
import 'package:jazam/core/fingerprint.dart';
import 'package:jazam/core/pipeline.dart';
import 'package:jazam/core/recordings.dart';
import 'package:jazam/core/prepare_status.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/song_provider.dart';

import 'fakes.dart';

const heard = SongRequest(artist: 'Artist', title: 'Song');

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jazam_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  SongPipeline pipeline(List<SongProvider> songs, [ChordProvider? chords]) => SongPipeline(
        cacheDir: dir.path,
        decodeToWav: (input, wav) => File(input).copy(wav),
        songProviders: songs,
        chordProvider: chords,
      );
  List<String> files(String folder) {
    final d = Directory('${dir.path}/$folder');
    return d.existsSync() ? [for (final e in d.listSync(recursive: true)) e.uri.pathSegments.lastWhere((s) => s.isNotEmpty)] : [];
  }

  group('songs', () {
    test('a search result is downloaded, named after its provider, and leaves nothing behind', () async {
      final songs = FakeSongs('one', ['a1']);
      final stages = <String>[];
      final song = await pipeline([songs]).prepare(heard, onStage: stages.add);
      expect(songs.calls, ['search', 'download a1']);
      expect(song.track.id, 'one-a1');
      expect(song.track.title, 'Artist - Song');
      expect(song.chords.message, 'Using chords decoded from the audio');
      expect(files('audio'), ['one-a1.m4a']);
      expect(files('timeline'), ['one-a1.json']);
      expect(files('work'), isEmpty);
      expect(stages, containsAllInOrder(['Finding the recording', 'Downloading the recording', 'Decoding audio']));
    });

    test('nothing found', () async {
      final songs = FakeSongs('one', []);
      await expectLater(pipeline([songs]).prepare(heard),
          throwsA(isA<SongNotFound>().having((e) => e.message, 'message', 'Not on Fake one')));
      expect(files('work'), isEmpty);
    });

    test('an unavailable recording is replaced once', () async {
      final songs = FakeSongs('one', ['a1', 'a2', 'a3'], unavailable: {'a1'});
      final notes = <String>[];
      final song = await pipeline([songs]).prepare(heard, songKey: 'k', onNote: notes.add);
      expect(songs.calls, ['search', 'download a1', 'search', 'download a2']);
      expect(song.track.id, 'one-a2');
      expect(notes.single, contains('a1 is gone'));
      expect(RecordingStore(dir.path).usedFor('k')!.$2.id, 'a2');

      final worse = FakeSongs('two', ['b1', 'b2', 'b3'], unavailable: {'b1', 'b2'});
      await expectLater(pipeline([worse]).prepare(heard), throwsA(isA<SongUnavailable>()));
      expect(worse.calls, ['search', 'download b1', 'search', 'download b2']);

      final only = FakeSongs('three', ['c1'], unavailable: {'c1'});
      await expectLater(pipeline([only]).prepare(heard),
          throwsA(isA<SongUnavailable>().having((e) => e.message, 'message', 'c1 is gone')));
    });

    test('providers are asked in order, and one that fails does not stop the next', () async {
      final one = FakeSongs('one', ['a1']), two = FakeSongs('two', ['b1']);
      expect((await pipeline([one, two]).prepare(heard)).track.id, 'one-a1');
      expect(two.calls, isEmpty);
      final empty = FakeSongs('empty', []), broken = FakeSongs('broken', [], searchError: const SocketException('offline'));
      expect((await pipeline([empty, broken, two]).prepare(heard)).track.id, 'two-b1');
      await expectLater(pipeline([broken, empty]).prepare(heard),
          throwsA(isA<LookupFailed>().having((e) => e.who, 'who', 'Fake broken').having((e) => e.cause, 'cause', isA<SocketException>())));
    });

    test('a link from the user goes to the provider that accepts it and is never swapped', () async {
      final one = FakeSongs('one', ['a1']), two = FakeSongs('two', ['b1'], unavailable: {'bad'});
      final pipe = pipeline([one, two]);
      final song = await pipe.prepare(SongRequest(link: Uri.parse('https://two.example/x9')));
      expect((song.track.id, song.artist, song.title), ('two-x9', 'Linked', 'Song'));
      expect(one.calls, isEmpty);
      await expectLater(
          pipe.prepare(SongRequest(link: Uri.parse('https://two.example/bad'))), throwsA(isA<SongUnavailable>()));
      expect(two.calls, isNot(contains('search')));
      await expectLater(
          pipe.prepare(SongRequest(link: Uri.parse('https://other.example/x'))), throwsA(isA<SongUnavailable>()));
    });

    test("a search comes before Shazam's link, which is for when nothing is found", () async {
      final hint = Uri.parse('https://one.example/h1');
      final songs = FakeSongs('one', ['a1']);
      expect((await pipeline([songs]).prepare(heard, hint: hint)).track.id, 'one-a1');
      expect(songs.calls, ['search', 'download a1']);
      expect((await pipeline([FakeSongs('one', [])]).prepare(heard, hint: hint)).track.id, 'one-h1');
      final offline = FakeSongs('one', [], searchError: const SocketException('offline'));
      expect((await pipeline([offline]).prepare(heard, hint: hint)).track.id, 'one-h1');
      await expectLater(pipeline([FakeSongs('one', [])]).prepare(heard, hint: Uri.parse('https://nobody.example/h1')),
          throwsA(isA<SongNotFound>()));
    });

    test('cancelling stops the download and keeps nothing', () async {
      var stop = false;
      final songs = FakeSongs('one', ['a1', 'a2'], onChunk: () => stop = true);
      await expectLater(
          pipeline([songs]).prepare(heard, songKey: 'k', cancelled: () => stop), throwsA(isA<PrepareCancelled>()));
      expect(songs.calls, ['search', 'download a1']); // it does not look for another
      expect(files('audio') + files('work'), isEmpty);
      expect(RecordingStore(dir.path).usedFor('k'), isNull);
    });

    test('a second play needs no provider call', () async {
      final songs = FakeSongs('one', ['a1']);
      await pipeline([songs]).prepare(heard, songKey: 'k');
      songs.calls.clear();
      final again = await pipeline([songs]).prepare(heard, songKey: 'k', hint: Uri.parse('https://one.example/h1'));
      expect(again.track.id, 'one-a1');
      expect(again.milliseconds.containsKey('separate'), isFalse); // the timeline was cached too
      expect(songs.calls, isEmpty);
    });

    group('checked against the room', () {
      /// Prepares the song in a room that plays the upload tried as number [plays], or none of
      /// them, or where nothing can be told.
      Future<(PreparedSong, List<String>)> listen(FakeSongs songs, {int? plays, bool quiet = false}) async {
        final notes = <String>[];
        var tried = 0;
        final song = await pipeline([songs]).prepare(heard, songKey: 'k', onNote: notes.add, inRoom: (index) {
          expect(index, isA<ReferenceIndex>());
          return quiet ? null : ++tried == plays;
        });
        return (song, notes);
      }

      test('an upload the room does not play is replaced, and leaves nothing behind', () async {
        final songs = FakeSongs('one', ['a1', 'a2', 'a3']);
        final (song, notes) = await listen(songs, plays: 2);
        expect(songs.calls, ['search', 'download a1', 'search', 'download a2']);
        expect((song.track.id, song.heard, song.index != null), ('one-a2', true, true));
        expect(notes.single, 'The room does not play "Title of a1"; looking for another upload');
        expect(files('audio'), ['one-a2.m4a']);
        expect(files('timeline'), ['one-a2.json']);
        expect(files('work'), isEmpty);
        final store = RecordingStore(dir.path);
        expect((store.usedFor('k')!.$2.id, store.has('one-a1')), ('a2', false));
      });

      test('after three, the first is used and not remembered', () async {
        final songs = FakeSongs('one', ['a1', 'a2', 'a3', 'a4']);
        final (song, notes) = await listen(songs);
        expect(songs.calls, ['search', 'download a1', 'search', 'download a2', 'search', 'download a3']);
        expect((song.track.id, song.heard, song.index != null), ('one-a1', false, true));
        expect(notes.last, 'No upload was heard in the room; using "Title of a1"');
        expect(files('audio'), ['one-a1.m4a']);
        expect(files('work'), isEmpty);
        expect(RecordingStore(dir.path).usedFor('k'), isNull);

        final few = FakeSongs('two', ['b1']);
        expect((await listen(few)).$1.track.id, 'two-b1');
        expect(few.calls, ['search', 'download b1', 'search']);
      });

      test('a room too quiet to tell takes the first, and does not remember it', () async {
        final songs = FakeSongs('one', ['a1', 'a2']);
        final (song, notes) = await listen(songs, quiet: true);
        expect(songs.calls, ['search', 'download a1']);
        expect((song.track.id, song.heard), ('one-a1', null));
        expect(notes, isEmpty);
        expect(RecordingStore(dir.path).usedFor('k'), isNull);
      });

      test('a remembered recording that the room does not play is forgotten, but kept', () async {
        final songs = FakeSongs('one', ['a1', 'a2']);
        await pipeline([songs]).prepare(heard, songKey: 'k'); // before recordings were checked
        songs.calls.clear();
        final (song, _) = await listen(songs, plays: 2);
        expect(songs.calls, ['search', 'download a2']); // a1 was here, and the search leaves it out
        expect(song.track.id, 'one-a2');
        expect(RecordingStore(dir.path).usedFor('k')!.$2.id, 'a2');
        expect(files('audio'), unorderedEquals(['one-a1.m4a', 'one-a2.m4a'])); // it was there before, so it goes by its age

        songs.calls.clear();
        expect((await listen(songs, plays: 1)).$1.track.id, 'one-a2');
        expect(songs.calls, isEmpty);
      });

      test('an upload that cannot be had does not lose the first', () async {
        final songs = FakeSongs('one', ['a1', 'a2', 'a3'], unavailable: {'a2', 'a3'});
        final (song, notes) = await listen(songs);
        expect((song.track.id, song.heard), ('one-a1', false));
        expect(notes, contains(startsWith('No other upload could be had')));
      });

      test('a link from the user is not checked', () async {
        var asked = false;
        final song = await pipeline([FakeSongs('one', ['a1'])]).prepare(
            SongRequest(link: Uri.parse('https://one.example/x9')),
            inRoom: (_) => !(asked = true));
        expect((song.track.id, song.heard, asked), ('one-x9', null, false));
      });

      test('one sheet is asked for, and saved with the upload that is used', () async {
        final chords = FakeChords((_) async => sheet);
        final songs = FakeSongs('one', ['a1', 'a2']);
        final song = await pipeline([songs], chords).prepare(heard, inRoom: (_) => songs.calls.last == 'download a2');
        expect((song.track.id, song.sheet != null, chords.requests.length), ('one-a2', true, 1));
        expect(files('sheets'), ['fake-chords', 'one-a2.json']);
      });
    });

    test('a remembered recording from a provider this build lacks is searched again', () async {
      RecordingStore(dir.path)
        ..add('gone-z', title: 't', provider: 'gone', source: const SongSource(id: 'z', title: 't'))
        ..use('k', 'gone-z');
      expect((await pipeline([FakeSongs('one', ['a1'])]).prepare(heard, songKey: 'k')).track.id, 'one-a1');
    });

    test('without a provider only files work', () async {
      await expectLater(pipeline([]).prepare(heard), throwsA(isA<SongUnavailable>()));
      final file = File('${dir.path}/My band - My song.wav')..writeAsBytesSync(recording);
      final song = await pipeline([]).prepare(const SongRequest(), file: file.path);
      expect(song.track.id, matches(RegExp(r'^file-[0-9a-f]{16}$')));
      expect((song.artist, song.title), ('My band', 'My song'));
      expect(file.existsSync(), isTrue);
      final copy = file.copySync('${dir.path}/other name.wav');
      expect((await pipeline([]).prepare(const SongRequest(), file: copy.path)).track.id, song.track.id);
    });
  });

  group('chords', () {
    FakeSongs songs() => FakeSongs('one', ['a1']);

    test('a sheet is looked up once and kept with the recording', () async {
      final chords = FakeChords((_) async => sheet);
      final song = await pipeline([songs()], chords).prepare(heard);
      expect(song.sheet!.labels, sheet.labels);
      expect((chords.requests.single.artist, chords.requests.single.title), ('Artist', 'Song'));
      expect(files('sheets'), containsAll(['fake-chords', 'one-a1.json']));
      final again = await pipeline([songs()], chords).prepare(heard);
      expect(again.sheet!.credit, 'by hand');
      expect(chords.requests, hasLength(1));
      await pipeline([songs()], chords).prepare(heard, useCache: false);
      expect(chords.requests, hasLength(2));
    });

    test('a chosen sheet replaces the kept one', () async {
      final other = Sheet.fromSections([
        ('', [
          ['Dm', 'A'],
        ]),
      ]);
      final chords = FakeChords((request) async => request.link == null ? sheet : other);
      await pipeline([songs()], chords).prepare(heard);
      await pipeline([songs()], chords).prepare(heard, sheetLink: Uri.parse('https://chords.example/2'));
      expect((await pipeline([songs()], chords).prepare(heard)).sheet!.labels, ['Dm', 'A']);
      final refused = await pipeline([songs()], chords).prepare(heard, sheetLink: Uri.parse('https://no.example/2'));
      expect(refused.chords.message, contains('Fake chords cannot read https://no.example/2'));
    });

    test('the steps are reported in order, with a sheet, without one and with a failed lookup', () async {
      Future<List<String>> steps(ChordProvider? chords) async {
        final seen = <String>[];
        await pipeline([songs()], chords).prepare(heard, useCache: false, onProgress: (s) {
          final look = [s.recording, s.sheetStep, s.beats, s.chords].map((p) => p?.name ?? '-').join(' ');
          if (seen.isEmpty || seen.last != look) seen.add(look);
        });
        return seen;
      }

      expect(await steps(null), [
        'running - waiting waiting',
        'done - running waiting',
        'done - done running',
        'done - done done',
      ]);
      // The sheet and the recording race, so only their own order is certain.
      Future<List<String>> sheetSteps(ChordProvider chords) async => {for (final look in await steps(chords)) look.split(' ')[1]}.toList();
      expect(await sheetSteps(FakeChords((_) async => sheet)), ['waiting', 'running', 'done']);
      expect(await sheetSteps(FakeChords((_) async => null)), ['waiting', 'running', 'skipped']);
      expect(await sheetSteps(FakeChords((_) async => throw const SocketException('offline'))), ['waiting', 'running', 'skipped']);
      expect((await steps(FakeChords((_) async => sheet))).last, 'done done done done');
    });

    test('the status carries what the screen shows', () async {
      final looks = <PrepareStatus>[];
      final song = await pipeline([songs()], FakeChords((_) async => sheet)).prepare(heard, onProgress: looks.add);
      expect(looks.last.recordingFrom, 'Fake one');
      expect(looks.map((s) => s.downloaded).nonNulls.first, closeTo(1000 / recording.length, 1e-9));
      final timelineAt = looks.indexWhere((s) => s.timeline != null);
      expect(looks[timelineAt - 1].duration, closeTo(12, 0.1)); // before the beats are found
      expect(looks[timelineAt].segments, isNotEmpty);
      expect(looks.last.sheet!.credit, 'by hand');
      expect(looks.last.segments, song.analysis.chords());
      looks.clear(); // from the cache: the chords are there before the fingerprints
      await pipeline([songs()]).prepare(heard, onProgress: looks.add);
      expect(looks.last.chords, Progress.done);
      expect(looks.last.sheetStep, isNull);
    });

    test('no sheet, a failed lookup and a switched-off sheet use the recording', () async {
      Future<PreparedSong> run(FakeChords chords, {bool useSheet = true}) =>
          pipeline([songs()], chords).prepare(heard, useSheet: useSheet);
      final none = await run(FakeChords((_) async => null));
      expect(none.chords.fromSheet, isFalse);
      expect(none.chords.message, endsWith('Fake chords has no chord sheet for this song'));
      final failed = await run(FakeChords((_) async => throw const SocketException('offline')));
      expect(failed.chords.message, contains('Fake chords lookup failed'));
      final off = FakeChords((_) async => sheet);
      expect((await run(off, useSheet: false)).chords.fromSheet, isFalse);
      expect(off.requests, isEmpty);
      expect(files('sheets'), isEmpty);
    });

    test('a slow sheet is waited for, but not forever', () async {
      final slow = FakeChords((_) => Future.delayed(const Duration(seconds: 1), () => sheet));
      expect((await pipeline([songs()], slow).prepare(heard)).sheet, isNotNull);
      final stuck = FakeChords((_) => Completer<Sheet?>().future);
      final (found, problem) = await fetchSheet(stuck, const SheetRequest(artist: '', title: 'Song'),
          timeout: const Duration(milliseconds: 20));
      expect(found, isNull);
      expect(problem, contains('too long'));
    });

    test('the saved source decides, and a missing one means the recording', () {
      final a = FakeChords((_) async => null, id: 'a'), b = FakeChords((_) async => null, id: 'b');
      expect(chordProviderFor([a, b], null), a);
      expect(chordProviderFor([a, b], 'b'), b);
      expect(chordProviderFor([a, b], recordingSource), isNull);
      expect(chordProviderFor([a, b], 'not in this build'), isNull);
      expect(chordProviderFor([], null), isNull);
    });
  });
}
