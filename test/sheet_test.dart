import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/sheet.dart';

void main() {
  final sheet = Sheet.fromSections([
    ('Intro', [
      ['G', 'Em'],
      ['C'],
    ]),
    ('Empty', [
      ['N.C.', 'what'],
      [],
    ]),
    ('', [
      ['D/F#', '?', 'Cadd9'],
    ]),
  ], capo: 2, credit: 'by hand', link: Uri.parse('https://example.com/a'));

  test('unreadable labels and empty sections are dropped', () {
    expect(sheet.labels, ['G', 'Em', 'C', 'D/F#', 'Cadd9']);
    expect([for (final s in sheet.sections) (s.name, s.start, s.end)], [('Intro', 0, 3), ('', 3, 5)]);
    expect([for (final t in sheet.tokens) t.section], [0, 0, 0, 1, 1]);
    expect(sheet.tokens[0].line, sheet.tokens[1].line);
    expect(sheet.tokens[1].line, isNot(sheet.tokens[2].line));
  });

  test('survives the cache', () {
    final again = Sheet.fromJson(jsonDecode(jsonEncode(sheet.toJson())) as Map<String, dynamic>);
    expect(again.toJson(), sheet.toJson());
    expect(again.labels, sheet.labels);
    expect((again.capo, again.credit, again.link), (2, 'by hand', Uri.parse('https://example.com/a')));
  });
}
