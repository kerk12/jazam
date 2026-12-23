// Each screen at the size of its artboard, on a small phone and with large text.
import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/listening.dart';
import 'package:jazam/app/screens/start.dart';
import 'package:jazam/app/session.dart';
import 'package:jazam/core/identify.dart';
import 'package:jazam/main.dart';
import 'package:material_ui/material_ui.dart';

import 'ui.dart';

/// A session whose phase the test sets.
class StubSession extends Session {
  int stops = 0;

  void go(Phase to) {
    phase = to;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    stops++;
    go(Phase.idle);
  }
}

void main() {
  testWidgets('start', (tester) async {
    var taps = 0;
    await show(tester, StartScreen(onListen: () => taps++));
    await looksLike('start');
    await tester.tap(find.text('Listen'));
    expect(taps, 1);
    expect(find.byKey(const Key('error')), findsNothing);
    expect(find.bySemanticsLabel('Listen to the room'), findsOneWidget);
    await show(tester, StartScreen(onListen: () {}, error: 'Shazam did not recognise what is playing.'));
    expect(find.byKey(const Key('error')), findsOneWidget);
    await fitsSmallAndLarge(tester, () => StartScreen(onListen: () {}, error: 'Shazam did not recognise what is playing.'));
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

  testWidgets('going back stops the run, and leaves the app only from the start', (tester) async {
    final session = StubSession();
    await tester.pumpWidget(JazamApp(session: session));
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
}
