import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/chord_settings.dart';
import 'package:jazam/app/session.dart';
import 'package:jazam/core/align.dart';
import 'package:jazam/core/chord_provider.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/pipeline.dart';
import 'package:jazam/core/shapes.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/timeline.dart';
import 'package:jazam/core/tracker.dart';
import 'package:material_ui/material_ui.dart';

import 'align_test.dart' as synthetic;
import 'fakes.dart' show NoMicrophone;
import 'ui.dart';

class Songbook implements ChordProvider {
  @override
  String get id => 'songbook';
  @override
  String get name => 'Songbook';
  @override
  String get description => 'Sheets written by players, with capo and richer chords.';
  @override
  String? get notice => 'Ask the songbook before you share its sheets.';
  @override
  bool accepts(Uri link) => false;
  @override
  Future<Sheet?> find(SheetRequest request) async => null;
}

/// Remembers what was chosen, and changes nothing by itself.
class ChoiceSession extends Session {
  ChoiceSession({super.chordProviders}) : super(microphone: NoMicrophone());
  final List<Object> chosen = [];

  @override
  Future<void> useSource(String source) async => chosen.add(source);
  @override
  Future<void> useBeatsPerBar(int beats) async => chosen.add(beats);
  @override
  void showSounding(bool sounding) => chosen.add(sounding);
  @override
  void useDiagrams(Instrument? instrument) => chosen.add(instrument ?? 'off');
}

PreparedSong prepared(LiveModel model, {required bool fromSheet}) {
  final (Timeline timeline, _) = synthetic.makeTimeline(synthetic.song, 0);
  final sheet = synthetic.makeSheet(capo: 2);
  return PreparedSong(
    track: Track(id: 'one-a1', path: '', title: 'Song'),
    artist: 'Artist',
    title: 'Song',
    timeline: timeline,
    index: null,
    sheet: fromSheet ? sheet : null,
    chords: ChordChoice(model.analysis, ('', ''), '', alignment: fromSheet ? align(sheet, timeline) : null),
    milliseconds: const {},
  );
}

void main() {
  (ChoiceSession, LiveModel) playing({bool withProvider = true, bool fromSheet = true}) {
    final (model, SyncTracker _, FakeClock _) = song(capo: fromSheet ? 2 : null);
    final session = ChoiceSession(chordProviders: [if (withProvider) Songbook()])
      ..live = model
      ..song = prepared(model, fromSheet: fromSheet);
    return (session, model);
  }

  Widget screen(ChoiceSession session, LiveModel model) => ChordSettings(session: session, live: model, onBack: () {}, onOtherSheet: () {});

  testWidgets('with a sheet', (tester) async {
    final (session, model) = playing();
    await show(tester, screen(session, model));
    expect(find.text('Ask the songbook before you share its sheets.'), findsOneWidget);
    expect(find.text('Shapes with capo 2'), findsOneWidget);
    expect(find.text('Chords in this song'), findsNothing);
    await looksLike('chord_settings_sheet');
    for (final text in ['The recording itself', 'Songbook', 'Sounding chords', 'Shapes with capo 2', '3']) {
      await tester.tap(find.text(text));
    }
    expect(session.chosen, [recordingSource, 'songbook', true, false, 3]);

    session.chosen.clear();
    for (final text in ['Bass', 'Guitar', 'Off']) {
      await tester.tap(find.text(text));
    }
    expect(session.chosen, [Instrument.bass, Instrument.guitar, 'off']);
    // A bass has no capo, so there is nothing to choose.
    session.settings.diagrams = Instrument.bass;
    await show(tester, ChordSettings(key: UniqueKey(), session: session, live: model, onBack: () {}, onOtherSheet: () {}));
    expect(find.text('Show them as'), findsNothing);
    expect(find.text('Chords in this song'), findsOneWidget);
  });

  testWidgets('with the recording as the source', (tester) async {
    final (session, model) = playing(fromSheet: false);
    session.settings.chordSource = recordingSource;
    await show(tester, screen(session, model));
    expect(find.text('Chords in this song'), findsOneWidget);
    expect(find.text('Show them as'), findsNothing);
    expect(find.textContaining('No sheet'), findsNothing);
    await looksLike('chord_settings_recording');
    // The provider was chosen, but had nothing.
    session.settings.chordSource = 'songbook';
    await show(tester, ChordSettings(key: UniqueKey(), session: session, live: model, onBack: () {}, onOtherSheet: () {}));
    expect(find.text('No sheet from here fits this recording.'), findsOneWidget);
    session.placing = true;
    await show(tester, ChordSettings(key: UniqueKey(), session: session, live: model, onBack: () {}, onOtherSheet: () {}));
    expect(find.text('Getting the sheet'), findsOneWidget);
  });

  testWidgets('without a provider there is no source to choose', (tester) async {
    final (session, model) = playing(withProvider: false, fromSheet: false);
    await show(tester, screen(session, model));
    expect(find.text('Take them from'), findsNothing);
    expect(find.text('Chords in this song'), findsOneWidget);
    await looksLike('chord_settings_open');
  });

  testWidgets('fits small screens and large text', (tester) async {
    final (session, model) = playing();
    await fitsSmallAndLarge(tester, () => screen(session, model));
  });

  test('the main chords of a song', () {
    final (model, _, _) = song();
    expect(model.mainChords(), ['G', 'Em', 'C', 'D']);
    expect(model.mainChords(extended: true, count: 2), ['A', 'F#m']);
  });
}
