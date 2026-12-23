import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/chart.dart';
import 'package:jazam/app/widgets/bar_cell.dart';
import 'package:jazam/core/live.dart';
import 'package:material_ui/material_ui.dart';

import 'ui.dart';

const sections = [
  (0.0, 'Intro'), (16.0, 'Verse 1'), (48.0, 'Chorus 1'), (64.0, 'Verse 2'), //
  (96.0, 'Chorus 2'), (112.0, 'Solo'), (144.0, 'Chorus 3'),
];

void main() {
  Widget screen(LiveModel model, {VoidCallback? onBack}) =>
      ChartScreen(model: model, title: 'Stand By Me', onBack: onBack ?? () {}, onSettings: () {});

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 60));
  }

  Finder bar(int number) => find.byWidgetPredicate((widget) => widget is BarCell && widget.number == number);
  double offset(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

  testWidgets('shows the sections and follows the song', (tester) async {
    final (model, tracker, clock) = song(sections: sections);
    tracker.observe(66.1, 0); // bar 34
    var back = 0;
    await show(tester, screen(model, onBack: () => back++));
    await settle(tester);
    expect(find.text('A major \u{b7} 120 BPM \u{b7} 4 beats a bar'), findsOneWidget);
    expect(find.byType(BarCell), findsNWidgets(88));
    expect(find.text('Chorus 1'), findsOneWidget);
    expect(find.text('0:48'), findsOneWidget);
    expect(find.text('Now, bar 34\n1:06 of 2:56'), findsOneWidget);
    await looksLike('chart');

    // A label at the start of a row, on a change and on the current bar.
    bool labelled(int number) => tester.widget<BarCell>(bar(number)).firstLabel;
    expect([for (final b in [1, 2, 3, 4, 5]) labelled(b)], [true, false, true, false, true]);

    final before = offset(tester);
    clock.now = 60; // bar 64
    tracker.observe(126.1, 60);
    await settle(tester);
    expect(offset(tester), greaterThan(before));
    expect(tester.getRect(bar(64)).overlaps(tester.getRect(find.byType(SingleChildScrollView))), isTrue);

    await tester.tap(find.byKey(const Key('chart-footer')));
    expect(back, 1);
  });

  testWidgets('waits while the user looks around, and a tapped bar is where the song is', (tester) async {
    final (model, tracker, clock) = song(sections: sections);
    tracker.observe(66.1, 0);
    await show(tester, screen(model));
    await settle(tester);
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 1200));
    await settle(tester);
    expect(offset(tester), 0);
    clock.now = 2; // the next bar
    tracker.observe(68.1, 2);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(offset(tester), 0);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(offset(tester), greaterThan(0));

    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 1200));
    await settle(tester);
    await tester.tap(bar(5));
    await settle(tester);
    expect((tracker.position(), tracker.source), (8.0, 'manual'));
    expect(tester.widget<BarCell>(bar(5)).beat, 0);
  });

  testWidgets('outlines while the song is lost, and the end has no next chord', (tester) async {
    final (model, tracker, clock) = song(sections: sections);
    tracker.observe(150.1, 0);
    clock.now = 25;
    await show(tester, screen(model));
    await settle(tester);
    expect(tester.widgetList<BarCell>(find.byType(BarCell)).every((bar) => bar.outlined), isTrue);
    expect(find.text('Next'), findsNothing);
  });

  testWidgets('fits small screens and large text', (tester) async {
    final (model, tracker, _) = song(sections: sections);
    tracker.observe(66.1, 0);
    await fitsSmallAndLarge(tester, () => screen(model));
  });
}
