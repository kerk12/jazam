// Each failure leads to its screen, and each button to the right place.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/failures.dart';
import 'package:jazam/app/session.dart';
import 'package:jazam/core/capture.dart';
import 'package:jazam/core/failure.dart';
import 'package:jazam/core/pipeline.dart';
import 'package:jazam/core/prepare_status.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/shazam.dart';

import 'fakes.dart';
import 'fingerprint_test.dart' show melody;
import 'identify_test.dart' as shazam;
import 'ui.dart';

/// Hears [sound] over and over, much faster than a room, once it is allowed to.
class RoomMicrophone extends NoMicrophone {
  RoomMicrophone(this.sound, {this.granted = true, this.asksAgain = false, this.grants = false});

  final Float32List sound;
  bool granted; // now
  bool asksAgain; // Android shows its dialog ...
  bool grants; // ... and the user says yes
  int settings = 0, starts = 0;
  Timer? _timer;

  @override
  Future<MicCapture> start() async {
    if (!await ask()) throw const MicError('no', denied: true);
    starts++;
    final capture = MicCapture();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 5), (_) => capture.add(sound));
    return capture;
  }

  @override
  Future<void> stop() async => _timer?.cancel();
  @override
  Future<bool> allowed() async => granted;
  @override
  Future<bool> ask() async => granted = granted || (asksAgain && grants);
  @override
  Future<bool> asks() async => asksAgain && !granted;
  @override
  Future<void> openSettings() async => settings++;
}

void main() {
  group('the screens', () {
    final asked = <String>[];
    setUp(asked.clear);
    final sheet = Sheet.fromSections([
      ('Verse', [
        ['G', 'Em', 'C', 'D'],
      ]),
    ], credit: 'transcribed by Anna');
    final withSheet = PrepareStatus(sheetStep: Progress.done, sheetFrom: 'My sheets', sheet: sheet);

    FailureScreen screen(Failure failure, {bool links = true, String title = 'Rain', PrepareStatus? status, int? foundAfter = 5}) =>
        FailureScreen(
          failure: failure,
          links: links,
          title: title,
          artist: title.isEmpty ? '' : 'Anna and the Umbrellas',
          status: status ?? withSheet,
          foundAfter: foundAfter,
          onMicrophone: () => asked.add('microphone'),
          onAgain: () => asked.add('again'),
          onAnother: () => asked.add('another'),
          onPick: () => asked.add('pick'),
        );

    Future<void> tapAll(WidgetTester tester, List<String> buttons) async {
      asked.clear();
      for (final button in buttons) {
        await tester.tap(find.text(button));
      }
    }

    testWidgets('microphone off', (tester) async {
      await show(tester, screen(const Failure(Trouble.microphone)));
      await looksLike('microphone_off');
      await tapAll(tester, ['Turn on the microphone', 'Start from a link instead']);
      expect(asked, ['microphone', 'pick']);
    });

    testWidgets('no match, and a silent room', (tester) async {
      await show(tester, screen(const Failure(Trouble.noMatch, seconds: 54)));
      expect(find.textContaining('Jazam listened for 54 seconds. Moving closer'), findsOneWidget);
      await looksLike('no_match');
      await tapAll(tester, ['Listen again', 'Start from a link or a file']);
      expect(asked, ['again', 'pick']);
      await show(tester, screen(const Failure(Trouble.noMatch, seconds: 54, silent: true)));
      expect(find.text('Nothing to hear'), findsOneWidget);
    });

    testWidgets('no connection and everything else', (tester) async {
      await show(tester, screen(const Failure(Trouble.offline, message: 'Shazam')));
      expect(find.text('Shazam could not be reached. Check that your phone is online.'), findsOneWidget);
      await looksLike('no_connection');
      await tapAll(tester, ['Try again', 'Start from a link or a file']);
      expect(asked, ['again', 'pick']);
      await show(tester, screen(const Failure(Trouble.other)));
      expect(find.text('Something went wrong'), findsOneWidget);
      await show(tester, screen(const Failure(Trouble.audio)));
      await tapAll(tester, ['Find another upload', 'Start from a link or a file']);
      expect(asked, ['another', 'pick']);
    });

    testWidgets('download failed', (tester) async {
      const refused = Failure(Trouble.recording, message: 'YouTube refused this video', another: true);
      await show(tester, screen(refused));
      expect(find.text('Song recognised'), findsOneWidget);
      expect(find.textContaining('time the sheet and follow the room. Another upload'), findsOneWidget);
      await looksLike('download_failed');
      await tapAll(tester, ['Find another upload', 'Use my own link or file']);
      expect(asked, ['another', 'pick']);

      await show(tester, screen(refused, title: '', status: const PrepareStatus(), foundAfter: null));
      expect(find.text('Find another upload'), findsNothing, reason: 'there is no name to search for');
      expect(find.textContaining('work out the chords'), findsOneWidget);
      await show(tester, screen(const Failure(Trouble.recording, message: 'Not on YouTube')));
      expect(find.text('No recording found'), findsOneWidget);
      expect(find.text('Find another upload'), findsNothing);
      await show(tester, screen(const Failure(Trouble.recording, message: 'Only files'), links: false));
      await tapAll(tester, ['Use my own file']);
      expect(asked, ['pick']);
    });

    testWidgets('fit small screens and large text', (tester) async {
      for (final trouble in Trouble.values) {
        await fitsSmallAndLarge(tester, () => screen(Failure(trouble, message: 'YouTube refused this video', another: true, seconds: 54)));
      }
    });
  });

  group('the session', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('jazam_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    Session session(RoomMicrophone mic, List<ShazamTrack? Function()> answers, {FakeSongs? songs, bool readable = true}) {
      final providers = [?songs];
      return Session(
        microphone: mic,
        shazam: shazam.FakeShazam(answers),
        songProviders: providers,
        pipeline: SongPipeline(
          cacheDir: dir.path,
          decodeToWav: (input, wav) => readable ? File(input).copy(wav) : throw StateError('no codec'),
          songProviders: providers,
        ),
      );
    }

    final music = shazam.tone([440]);
    Never offline() => throw const SocketException('offline');

    test('no name, silence and no connection are told apart', () async {
      final unknown = session(RoomMicrophone(music), List.filled(10, () => null));
      await unknown.listen();
      expect((unknown.phase, unknown.failure!.trouble, unknown.failure!.silent), (Phase.idle, Trouble.noMatch, false));
      expect(unknown.failure!.seconds, greaterThanOrEqualTo(54));
      final silent = session(RoomMicrophone(Float32List(16000)), []);
      await silent.listen();
      expect((silent.failure!.trouble, silent.failure!.silent), (Trouble.noMatch, true));
      final cut = session(RoomMicrophone(music), [offline, offline, offline]);
      await cut.listen();
      expect((cut.failure!.trouble, cut.failure!.message), (Trouble.offline, 'Shazam'));
      await cut.stop();
      expect(cut.failure, isNull);
    });

    test('a refused recording is left out of the next search, and the song keeps its place', () async {
      final songs = FakeSongs('one', ['a1', 'a2', 'a3'], unavailable: {'a1', 'a2'});
      final mic = RoomMicrophone(music), it = session(mic, [shazam.song], songs: songs);
      await it.listen();
      expect((it.failure!.trouble, it.failure!.message, it.failure!.another), (Trouble.recording, 'a2 is gone', true));
      expect((it.match!.title, it.phase), ('Song', Phase.idle));
      await it.tryAgain(another: true);
      expect((it.failure, it.phase, it.song!.track.id), (null, Phase.live, 'one-a3'));
      final match = it.match!;
      expect(it.tracker!.position(), closeTo(match.position(monotonicClock()), 0.5));
      expect(mic.starts, 2);
      await it.stop();
    });

    test('the recording has to be what the room plays', () async {
      final songs = FakeSongs('one', ['a1', 'a2']);
      final right = session(RoomMicrophone(melody(12, 4)), [shazam.song], songs: songs); // the fake recording itself
      await right.listen();
      expect((right.phase, right.song!.track.id, right.song!.heard), (Phase.live, 'one-a1', true));
      expect(songs.calls, ['search', 'download a1']);
      await right.stop();

      // Another take of the song plays now. The remembered upload and the next are tried, and the first has to do.
      songs.calls.clear();
      final other = session(RoomMicrophone(melody(12, 5)), [shazam.song], songs: songs);
      await other.listen();
      expect((other.phase, other.song!.track.id, other.song!.heard), (Phase.live, 'one-a1', false));
      expect(songs.calls, ['search', 'download a2', 'search']);
      expect(other.log.join('\n'), contains('The room does not play "Title of a2"'));
      await other.stop();
    });

    test('nothing found, nobody reached, nothing to decode', () async {
      final none = session(RoomMicrophone(music), [shazam.song], songs: FakeSongs('one', []));
      await none.listen();
      expect((none.failure!.trouble, none.failure!.another), (Trouble.recording, false));
      final broken = session(RoomMicrophone(music), [shazam.song], songs: FakeSongs('one', [], searchError: const SocketException('x')));
      await broken.listen();
      expect((broken.failure!.trouble, broken.failure!.message), (Trouble.offline, 'Fake one'));
      final mute = session(RoomMicrophone(music), [shazam.song], songs: FakeSongs('one', ['a1']), readable: false);
      await mute.listen();
      expect(mute.failure!.trouble, Trouble.audio);
      final files = session(RoomMicrophone(music), [shazam.song]);
      await files.listen();
      expect((files.failure!.trouble, files.failure!.message), (Trouble.recording, 'This version of the app only uses audio files'));
    });

    test('another upload for a link that was refused is searched by its name', () async {
      final songs = FakeSongs('one', ['a1', 'a2'], unavailable: {'a1'});
      final it = session(RoomMicrophone(music), [], songs: songs);
      await it.start((artist: '', title: '', link: Uri.parse('https://one.example/a1'), file: null, sheetLink: null));
      expect(it.failure!.trouble, Trouble.recording);
      await it.tryAgain(another: true);
      expect((it.song!.track.id, it.song!.artist, it.song!.title), ('one-a2', 'Linked', 'Song'));
      await it.stop();
    });

    test('a file that failed can be tried again after it moved', () async {
      final picked = File('${dir.path}/picked/rain.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(recording);
      final it = session(RoomMicrophone(music), [], readable: false);
      await it.start((artist: '', title: '', link: null, file: picked.path, sheetLink: null));
      expect((it.failure!.trouble, picked.existsSync()), (Trouble.audio, false));
      await it.tryAgain();
      expect(it.failure!.trouble, Trouble.audio);
    });

    test('the microphone: asked again, then through the settings', () async {
      final mic = RoomMicrophone(music, granted: false), it = session(mic, List.filled(10, () => null));
      await it.listen();
      expect(it.failure!.trouble, Trouble.microphone);
      mic.asksAgain = true; // the user says no once more
      await it.turnOnMicrophone();
      expect((mic.settings, it.failure!.trouble), (0, Trouble.microphone));
      mic.asksAgain = false; // now Android no longer asks
      await it.turnOnMicrophone();
      expect(mic.settings, 1);
      await it.resumed(); // back without a change
      expect((mic.starts, it.failure!.trouble), (0, Trouble.microphone));
      await it.turnOnMicrophone();
      mic.granted = true;
      await it.resumed();
      expect((mic.starts, it.failure!.trouble), (1, Trouble.noMatch));
    });

    test('a yes to the question starts listening', () async {
      final mic = RoomMicrophone(music, granted: false), it = session(mic, List.filled(10, () => null));
      await it.listen();
      mic
        ..asksAgain = true
        ..grants = true;
      await it.turnOnMicrophone();
      expect((mic.starts, mic.settings, it.failure!.trouble), (1, 0, Trouble.noMatch));
    });
  });
}
