import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/live_view.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/live.dart';
import 'package:jazam/core/tracker.dart';
import 'package:jazam/main.dart';
import 'package:material_ui/material_ui.dart';

class FakeClock {
  double now = 0.0;
  double call() => now;
}

void main() {
  testWidgets('starts with a Listen button and nothing else going on', (tester) async {
    await tester.pumpWidget(const JazamApp());
    expect(find.text('Listen'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    expect(find.byKey(const Key('error')), findsNothing);
  });

  testWidgets('the live view follows the tracker and its buttons resync by hand', (tester) async {
    const written = ['G', 'Em', 'Cadd9', 'D/F#'], sounding = ['A', 'F#m', 'Dadd9', 'E/Ab'];
    List<ChordSegment> segments(List<String> labels) =>
        [for (var i = 0; i < 8; i++) ChordSegment(i * 2.0, (i + 1) * 2.0, labels[i % 4])];
    final analysis = Analysis(
      duration: 16.0,
      tempo: 120.0,
      key: 'A major',
      beats: Float64List.fromList([for (var i = 0; i < 32; i++) i * 0.5]),
      segments: segments(written),
      engine: 'sheet',
      extendedSegments: segments(sounding),
    );
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    final model = LiveModel(analysis, LivePlayer(tracker, 16.0), notes: ('capo 2', 'sounding pitch'));
    var back = 0;
    String chord(Key key) => tester.widget<Text>(find.byKey(key)).data!;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: LiveView(model: model, title: 'Artist - Song', syncText: () => 'local \u{b7} slewed \u{b7} 22 votes', onBack: () => back++, log: const ['Identified after 6.1 s']),
      ),
    ));
    expect(chord(const Key('current-chord')), 'G');
    expect(chord(const Key('sync-state')), contains('listening'));

    tracker.observe(4.5, 0.0); // a match: the song is in the third chord
    await tester.pump(const Duration(milliseconds: 50));
    expect(chord(const Key('current-chord')), 'Cadd9');
    expect(chord(const Key('next-chord')), 'D/F#');
    expect(find.text('in 3 beats'), findsOneWidget);
    expect(find.text('bar 3 \u{b7} beat 2'), findsOneWidget);
    expect(chord(const Key('sync-state')), contains('in sync'));
    expect(find.textContaining('22 votes'), findsOneWidget);
    expect(find.textContaining('capo 2'), findsOneWidget);

    clock.now = 2.0;
    await tester.pump(const Duration(milliseconds: 50));
    expect(chord(const Key('current-chord')), 'D/F#');

    await tester.tap(find.text('Sounding'));
    await tester.pump();
    expect(chord(const Key('current-chord')), 'E/Ab');
    expect(find.textContaining('sounding pitch'), findsOneWidget);

    await tester.tap(find.text('Chord +')); // "the next chord starts now"
    await tester.pump();
    expect(tracker.position(), 8.0);
    expect(tracker.source, 'manual');
    await tester.tap(find.text('+1 s'));
    await tester.pump();
    expect(tracker.position(), 9.0);
    await tester.tap(find.text('Shift +'));
    await tester.pump();
    expect(model.player.latencyOffset, 0.025);
    expect(find.textContaining('shift +25 ms'), findsOneWidget);

    await tester.tap(find.text('Back'));
    expect(back, 1);
    await tester.pumpWidget(const SizedBox()); // stops the view's timer
  });
}
