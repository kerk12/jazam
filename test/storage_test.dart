import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/app/screens/storage.dart';
import 'package:jazam/core/recordings.dart';
import 'package:material_ui/material_ui.dart';

import 'ui.dart';

void main() {
  final now = DateTime(2026, 12, 1, 12);
  final chosen = <Object>[];
  setUp(chosen.clear);

  StorageScreen screen({int count = 3, int bytes = 119400000}) => StorageScreen(
        use: (count: count, bytes: bytes, next: count == 0 ? null : now.add(const Duration(hours: 5, minutes: 10))),
        retention: Retention.day,
        onRetention: chosen.add,
        onDelete: () => chosen.add('delete'),
        onListen: () => chosen.add('listen'),
        onBack: () {},
        now: () => now,
      );

  testWidgets('the choices and the total', (tester) async {
    await show(tester, screen());
    expect(find.text('3 recordings. The next is deleted in 5 hours.'), findsOneWidget);
    await looksLike('storage');
    for (final label in ['When I leave the song', 'After 1 day', 'After 1 week', 'After 1 month']) {
      await tester.tap(find.text(label));
    }
    expect(chosen, Retention.values);
  });

  testWidgets('deleting all asks first', (tester) async {
    await show(tester, screen());
    await tester.tap(find.text('Delete all now'));
    await tester.pumpAndSettle();
    expect(find.text('Delete all recordings?'), findsOneWidget);
    await looksLike('storage_delete');
    await tester.tap(find.text('Keep them'));
    await tester.pumpAndSettle();
    expect(chosen, isEmpty);
    await tester.tap(find.text('Delete all now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete 119 MB'));
    await tester.pumpAndSettle();
    expect(chosen, ['delete']);
    expect(find.text('Delete all recordings?'), findsNothing);
  });

  testWidgets('with nothing saved', (tester) async {
    await show(tester, screen(count: 0, bytes: 0));
    expect(find.text('0 MB'), findsOneWidget);
    expect(find.text('Nothing is saved.'), findsOneWidget);
    await tester.tap(find.text('Listen to the room'));
    expect(chosen, ['listen']);
  });

  testWidgets('fits small screens and large text, and so does the question', (tester) async {
    await fitsSmallAndLarge(tester, screen);
    await show(tester, screen(), size: const Size(320, 568), textScale: 1.5);
    await tester.ensureVisible(find.text('Delete all now'));
    await tester.tap(find.text('Delete all now'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('sizes and times in words', () {
    expect([0, 1, 400000, 1600000, 999400000, 1234000000].map(sizeText), ['0 MB', '1 MB', '1 MB', '2 MB', '999 MB', '1.2 GB']);
    String time(int minutes) => timeText(Duration(minutes: minutes));
    expect([-5, 20, 60, 310, 47 * 60, 48 * 60, 29 * 1440].map(time),
        ['less than an hour', 'less than an hour', '1 hour', '5 hours', '47 hours', '2 days', '29 days']);
    expect(keptText((count: 1, bytes: 1, next: now.add(const Duration(days: 3))), now), '1 recording. It is deleted in 3 days.');
  });
}
