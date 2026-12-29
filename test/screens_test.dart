// Each screen at the size of its artboard, on a small phone and with large text.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/listening.dart';
import 'package:jazam/app/screens/preparing.dart';
import 'package:jazam/app/screens/start.dart';
import 'package:jazam/app/session.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/failure.dart';
import 'package:jazam/core/identify.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/prepare_status.dart';
import 'package:jazam/core/recordings.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/timeline.dart';
import 'package:jazam/core/tracker.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart' show NoMicrophone;
import 'ui.dart';

/// A session whose phase the test sets.
class StubSession extends Session {
  StubSession() : super(microphone: NoMicrophone());

  int stops = 0, listens = 0;

  void go(Phase to) {
    phase = to;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    stops++;
    failure = null;
    go(Phase.idle);
  }

  @override
  Future<void> listen() async {
    listens++;
    failure = null;
    go(Phase.listening);
  }
}

/// A made-up song of three minutes in A major, a chord every eight beats at 120 BPM.
final segments = [
  for (var i = 0; i < 45; i++) ChordSegment(i * 4.0, i * 4.0 + 4, const ['G', 'Em', 'C', 'D', 'G'][i % 5]),
];
final timeline = Timeline(
  duration: 180,
  tempo: 120.2,
  key: 'A major',
  beats: Float64List(0),
  times: Float64List(0),
  chroma: const [],
  rms: Float64List(0),
  decoded: const [],
);
final sheet = Sheet.fromSections([
  ('Verse', [
    ['G', 'Em', 'C', 'D'],
  ]),
], capo: 2, credit: 'transcribed by Anna');

void main() {
  testWidgets('start', (tester) async {
    var taps = 0;
    await show(tester, StartScreen(onListen: () => taps++, onPick: () {}, onStorage: () {}));
    await looksLike('start');
    await tester.tap(find.text('Listen'));
    expect(taps, 1);
    expect(find.bySemanticsLabel('Listen to the room'), findsOneWidget);
    await fitsSmallAndLarge(tester, () => StartScreen(onListen: () {}, onPick: () {}, onStorage: () {}));
  });

  testWidgets('listening', (tester) async {
    var stops = 0;
    ListeningScreen screen() => ListeningScreen(
          progress: const IdentifyProgress(Hearing.noMatch, 1),
          heard: () => 7.25,
          levels: () => const [0.1, 0.9, 0.2, 0.1, 0.8, 0.1, 0.3, 0.1, 0.2, 1, 0.1, 0.2],
          onStop: () => stops++,
        );
    await show(tester, screen());
    await tester.pump(const Duration(milliseconds: 130));
    expect(find.text('7'), findsOneWidget);
    expect(find.text('No match yet, still listening'), findsOneWidget);
    await looksLike('listening');
    await tester.tap(find.text('Stop'));
    expect(stops, 1);
    await fitsSmallAndLarge(tester, screen);
  });

  testWidgets('without a song provider only files are offered', (tester) async {
    await show(tester, StartScreen(onListen: () {}, onPick: () {}, onStorage: () {}, links: false));
    expect(find.text('Start from a file'), findsOneWidget);
  });

  group('getting the chords', () {
    const begin = PrepareStatus(recording: Progress.running, recordingFrom: 'YouTube', downloaded: 0.456);
    final beats = begin.copyWith(
        recording: Progress.done, beats: Progress.done, chords: Progress.running, duration: 180, timeline: timeline, segments: segments);
    List<String> words(PrepareStatus status) =>
        [for (final step in prepareSteps(status)) '${step.state.name}: ${step.title}${step.detail == null ? '' : ' | ${step.detail}'}'];

    test('the steps without a chord provider', () {
      expect(words(begin), [
        'running: Downloading the recording | From YouTube, 45%',
        'waiting: Finding the beats and the key',
        'waiting: Working out the chords | Listening to every beat of the recording',
        'waiting: Join the song | You come in wherever it is by then',
      ]);
      expect(words(beats).take(3), [
        'done: Recording downloaded | From YouTube',
        'done: Beats and key found | 120 BPM, A major',
        'running: Working out the chords | Listening to every beat of the recording',
      ]);
      expect(words(beats.copyWith(chords: Progress.done)).skip(2), [
        'done: Chords worked out | Listening to every beat of the recording',
        'running: Join the song | You come in wherever it is by then',
      ]);
      expect(words(const PrepareStatus(recording: Progress.done)).first, 'done: Recording ready | From your phone');
      expect(prepareSteps(beats, retention: Retention.day).first.detail, 'From YouTube, deleted after 1 day');
      expect(prepareSteps(beats, retention: Retention.song).first.detail, 'From YouTube, deleted when you leave the song');
      expect(prepareSteps(begin, retention: Retention.day).first.detail, 'From YouTube, 45%');
    });

    test('the steps with one', () {
      final asked = beats.copyWith(sheetStep: Progress.running, sheetFrom: 'My sheets');
      expect(words(asked)[1], 'running: Looking for a chord sheet | My sheets');
      expect(words(asked.copyWith(sheetStep: Progress.done, sheet: sheet)).sublist(1, 4), [
        'done: Chord sheet found | My sheets, transcribed by Anna, capo 2',
        'done: Beats and key found | 120 BPM, A major',
        'running: Placing the chords | Matching the sheet to every beat',
      ]);
      expect(words(asked.copyWith(sheetStep: Progress.skipped)).sublist(1, 4), [
        'skipped: No chord sheet found | The chords come from the recording',
        'done: Beats and key found | 120 BPM, A major',
        'running: Working out the chords | Listening to every beat of the recording',
      ]);
    });

    test('where the song is', () {
      expect(songIsAt(41.9, 180), 'The song is at 0:41');
      expect(songIsAt(41.9, null), 'The song is at 0:41');
      expect(songIsAt(181, 180), 'The song has ended');
    });

    PreparingScreen screen({String title = 'Stand By Me', String artist = 'Ben E. King', PrepareStatus? status}) => PreparingScreen(
          title: title,
          artist: artist,
          foundAfter: 8,
          status: status ?? beats.copyWith(sheetStep: Progress.done, sheetFrom: 'My sheets', sheet: sheet),
          position: () => 41.5,
          onCancel: () {},
        );

    testWidgets('looks like its artboard', (tester) async {
      await show(tester, screen());
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Found after 8 seconds'), findsOneWidget);
      expect(find.text('3:00'), findsOneWidget);
      await looksLike('preparing');
    });

    testWidgets('of a recording the user chose, before the song is heard', (tester) async {
      await show(
          tester,
          PreparingScreen(
              title: 'Stand By Me', artist: 'Ben E. King', status: beats, position: () => null, onCancel: () {}));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Listen for the song'), findsOneWidget);
      expect(find.textContaining('The song is at'), findsNothing);
      expect(find.textContaining('Found after'), findsNothing);
    });

    testWidgets('long titles shrink, and nothing overflows', (tester) async {
      const long = "It's the End of the World as We Know It (And I Feel Fine) [2006 Remastered Version]";
      await show(tester, screen(title: long, artist: 'R.E.M.', status: begin));
      await tester.pump(const Duration(seconds: 2));
      await looksLike('preparing_long');
      await fitsSmallAndLarge(tester, () => screen(title: long));
      await fitsSmallAndLarge(tester, () => screen(title: 'Supercalifragilisticexpialidocious'));
    });
  });

  testWidgets('going back closes Fix the timing first', (tester) async {
    final session = StubSession();
    final tracker = SyncTracker()..setAnchor(10);
    final analysis = Analysis(
      duration: 180,
      tempo: 120,
      key: 'A major',
      beats: Float64List.fromList([for (var i = 0; i < 360; i++) i * 0.5]),
      segments: segments,
      engine: 'sheet',
    );
    session.live = LiveModel(analysis, LivePlayer(tracker, 180));
    await showApp(tester, session);
    session.go(Phase.live);
    await tester.pump();
    await tester.tap(find.byKey(const Key('sync-state')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Fix the timing'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Fix the timing'), findsNothing);
    expect(session.stops, 0);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(session.stops, 1);
    expect(find.text('Listen'), findsOneWidget);
  });

  testWidgets('the chart opens over Play along, and closes when the song is left', (tester) async {
    final session = StubSession();
    final (model, tracker, _) = song();
    tracker.observe(10, 0);
    session.live = model;
    await showApp(tester, session);
    session.go(Phase.live);
    await tester.pump();
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.tap(find.text('Chart'));
    await settle();
    expect(find.byKey(const Key('chart-footer')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle();
    expect(find.byKey(const Key('chart-footer')), findsNothing);
    expect(find.byKey(const Key('current-chord')), findsOneWidget);
    expect(session.stops, 0);

    await tester.tap(find.text('Chart'));
    await settle();
    session.go(Phase.idle);
    await settle();
    expect(find.byKey(const Key('chart-footer')), findsNothing);
    expect(find.text('Listen'), findsOneWidget);
  });

  testWidgets('storage opens from the start, and listening closes it', (tester) async {
    final session = StubSession();
    await showApp(tester, session);
    await tester.tap(find.text('Storage'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing is saved.'), findsOneWidget);
    await tester.tap(find.text('After 1 week'));
    expect(session.settings.retention, Retention.week);
    session.go(Phase.listening);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Nothing is saved.'), findsNothing);
    expect(find.text('Stop'), findsOneWidget);
  });

  testWidgets('a failure has its own screen, and going back from it leads to the start', (tester) async {
    final session = StubSession()..failure = const Failure(Trouble.noMatch, seconds: 54);
    await showApp(tester, session);
    expect(find.text('No match for this one'), findsOneWidget);
    await tester.tap(find.text('Start from a file'));
    await tester.pumpAndSettle();
    expect(find.text('Pick the recording'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('No match for this one'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Listen'), findsOneWidget);
  });

  testWidgets('going back stops the run, and leaves the app only from the start', (tester) async {
    final session = StubSession();
    await showApp(tester, session);
    for (final phase in [Phase.listening, Phase.preparing]) {
      session.go(phase);
      await tester.pump();
      expect(find.text('Listen'), findsNothing);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pump();
      expect(session.phase, Phase.idle);
      expect(find.text('Listen'), findsOneWidget);
    }
    expect(session.stops, 2);
    expect(tester.widget<PopScope>(find.byWidgetPredicate((w) => w is PopScope)).canPop, isTrue);
  });

  testWidgets('the tile and the shortcut start listening from every screen, and close the ones on top', (tester) async {
    final session = StubSession();
    final (model, tracker, _) = song();
    tracker.observe(10, 0);
    session.live = model;
    final requests = StreamController<void>();
    addTearDown(requests.close);
    await showApp(tester, session, listenRequests: requests.stream);
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> tap() async {
      requests.add(null);
      await tester.pump(); // the request arrives
      await settle();
    }

    await tap();
    expect((session.listens, session.phase), (1, Phase.listening));
    expect(find.text('Stop'), findsOneWidget);
    await tap(); // already listening
    expect(session.listens, 1);

    session
      ..failure = const Failure(Trouble.noMatch, seconds: 54)
      ..go(Phase.idle);
    await settle();
    expect(find.text('No match for this one'), findsOneWidget);
    await tap();
    expect((session.listens, session.failure), (2, null));
    expect(find.text('Stop'), findsOneWidget);

    session.go(Phase.live);
    await settle();
    await tester.tap(find.byKey(const Key('sync-state')));
    await settle();
    expect(find.text('Fix the timing'), findsOneWidget);
    await tap();
    expect(session.listens, 3);
    session.go(Phase.live);
    await settle();
    expect(find.text('Fix the timing'), findsNothing, reason: 'it was left with the song');

    await tester.tap(find.text('Chart'));
    await settle();
    expect(find.byKey(const Key('chart-footer')), findsOneWidget);
    await tap();
    expect(session.listens, 4);
    expect(find.byKey(const Key('chart-footer')), findsNothing);
    expect(find.text('Stop'), findsOneWidget);
  });
}
