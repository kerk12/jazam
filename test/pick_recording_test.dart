import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/pick_recording.dart';
import 'package:jazam/app/session.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';
import 'ui.dart';

void main() {
  final picks = <Pick>[];
  setUp(picks.clear);

  PickRecording screen({
    int songs = 1,
    bool chords = true,
    Future<String?> Function()? pickFile,
    bool current = false,
    String artist = '',
    String title = '',
    Uri? link,
  }) =>
      PickRecording(
        key: UniqueKey(),
        songProviders: [for (var i = 0; i < songs; i++) FakeSongs(const ['one', 'two'][i], const [])],
        chordProviders: [if (chords) FakeChords((_) async => null)],
        pickFile: pickFile ?? () async => '/cache/abc/Anna - Rain.mp3',
        onPicked: picks.add,
        onBack: () {},
        current: current,
        artist: artist,
        title: title,
        link: link,
      );

  Finder field(String label) => find.descendant(of: find.bySemanticsLabel(RegExp('^$label')), matching: find.byType(TextField));
  Future<void> type(WidgetTester tester, String label, String text) => tester.enterText(field(label), text);
  Future<void> go(WidgetTester tester) async {
    await tester.tap(find.text('Get the chords'));
    await tester.pump();
  }

  testWidgets('a link, with everything else or alone', (tester) async {
    await show(tester, screen());
    await type(tester, 'Fake one link', 'https://one.example/a1');
    await type(tester, 'Artist', 'Ben E. King');
    await type(tester, 'Song', 'Stand By Me');
    await tester.pumpAndSettle();
    await looksLike('pick_recording');
    await type(tester, 'Chord sheet link', ' chords.example/7 ');
    await go(tester);
    await show(tester, screen());
    await type(tester, 'Fake one link', 'one.example/a1');
    await go(tester);
    final link = Uri.parse('https://one.example/a1');
    expect(picks, [
      (artist: 'Ben E. King', title: 'Stand By Me', link: link, file: null, sheetLink: Uri.parse('https://chords.example/7')),
      (artist: '', title: '', link: link, file: null, sheetLink: null),
    ]);
  });

  testWidgets('a file takes the place of the link', (tester) async {
    await show(tester, screen());
    await type(tester, 'Fake one link', 'nonsense');
    await tester.tap(find.text('Choose an audio file instead'));
    await tester.pumpAndSettle();
    expect(find.text('Anna - Rain.mp3'), findsOneWidget);
    await go(tester);
    expect(picks.single, (artist: '', title: '', link: null, file: '/cache/abc/Anna - Rain.mp3', sheetLink: null));
    // And the other way around.
    await type(tester, 'Fake one link', 'https://one.example/a1');
    await tester.pump();
    expect(find.text('Choose an audio file instead'), findsOneWidget);
  });

  testWidgets('a name alone is searched for', (tester) async {
    await show(tester, screen());
    await type(tester, 'Song', 'Stand By Me');
    await go(tester);
    expect(picks.single, (artist: '', title: 'Stand By Me', link: null, file: null, sheetLink: null));
  });

  testWidgets('what is missing or wrong is said under its field', (tester) async {
    await show(tester, screen());
    await go(tester);
    expect(find.text('Paste a link, choose a file or name the song.'), findsOneWidget);
    await type(tester, 'Fake one link', 'https://other.example/a1');
    await type(tester, 'Chord sheet link', 'not a link');
    await go(tester);
    expect(find.text('This is not a link to a song on Fake one.'), findsOneWidget);
    expect(find.text('Jazam cannot read chords from this link.'), findsOneWidget);
    await tester.pumpAndSettle();
    await looksLike('pick_recording_wrong');
    await show(tester, screen(songs: 2));
    await type(tester, 'Song link', 'one');
    await go(tester);
    expect(find.text('Jazam cannot use this link.'), findsOneWidget);
    expect(picks, isEmpty);

    await show(tester, screen(pickFile: () async => throw StateError('gone')));
    await tester.tap(find.text('Choose an audio file instead'));
    await tester.pumpAndSettle();
    expect(find.text('Jazam could not open that file.'), findsOneWidget);
    await show(tester, screen(pickFile: () async => null));
    await tester.tap(find.text('Choose an audio file instead'));
    await tester.pumpAndSettle();
    expect(find.text('Choose an audio file instead'), findsOneWidget);
  });

  testWidgets('without providers there is only the file and its names', (tester) async {
    await show(tester, screen(songs: 0, chords: false));
    expect(find.byType(TextField), findsNWidgets(2));
    await type(tester, 'Song', 'Rain');
    await go(tester);
    expect(find.text('Choose a file first.'), findsOneWidget);
    expect(picks, isEmpty);
    await tester.tap(find.text('Choose an audio file'));
    await tester.pumpAndSettle();
    await go(tester);
    expect(picks.single.file, '/cache/abc/Anna - Rain.mp3');
  });

  testWidgets('for the song being played a new sheet is enough', (tester) async {
    final link = Uri.parse('https://one.example/a1');
    await show(tester, screen(current: true, artist: 'Anna', title: 'Rain', link: link));
    await type(tester, 'Chord sheet link', 'https://chords.example/7');
    await go(tester);
    expect(picks.single, (artist: 'Anna', title: 'Rain', link: link, file: null, sheetLink: Uri.parse('https://chords.example/7')));
  });

  testWidgets('fits small screens and large text', (tester) async {
    await fitsSmallAndLarge(tester, screen);
  });
}
