/// A chord sheet: which chords a song has and in what order, without any timing. align.dart
/// places it on a recording.
library;

import 'vocab.dart';

class ChordToken {
  const ChordToken(this.label, this.section, this.line);
  final String label; // as written on the sheet
  final int section; // index into Sheet.sections
  final int line; // chords on one line share it; align may repeat a line
}

class Section {
  const Section(this.name, this.start, this.end);
  final String name; // may be empty
  final int start; // first token
  final int end; // one past the last token
}

class Sheet {
  Sheet._(this.sections, this.tokens, {required this.capo, required this.credit, required this.link});

  /// A sheet from its sections, each a name and lines of chord labels. Labels [parseChord]
  /// cannot read are dropped, and so are sections left without a chord.
  factory Sheet.fromSections(
    Iterable<(String name, List<List<String>> lines)> sections, {
    int capo = 0,
    String credit = '',
    Uri? link,
  }) {
    final kept = <Section>[];
    final tokens = <ChordToken>[];
    var line = 0;
    for (final (name, lines) in sections) {
      final start = tokens.length;
      for (final labels in lines) {
        for (final label in labels) {
          final chord = parseChord(label);
          if (chord != null) tokens.add(ChordToken(chord.label, kept.length, line));
        }
        line++;
      }
      if (tokens.length > start) kept.add(Section(name, start, tokens.length));
    }
    return Sheet._(List.unmodifiable(kept), List.unmodifiable(tokens), capo: capo, credit: credit, link: link);
  }

  factory Sheet.fromJson(Map<String, dynamic> json) => Sheet.fromSections(
        [
          for (final section in json['sections'] as List)
            (
              (section as Map)['name'] as String,
              [for (final line in section['lines'] as List) (line as List).cast<String>()],
            ),
        ],
        capo: json['capo'] as int,
        credit: json['credit'] as String,
        link: json['link'] == null ? null : Uri.parse(json['link'] as String),
      );

  final List<Section> sections;
  final List<ChordToken> tokens;
  final int capo; // 0 for none
  final String credit; // short text for the UI on where the sheet came from; may be empty
  final Uri? link;

  List<String> get labels => [for (final token in tokens) token.label];

  Map<String, dynamic> toJson() => {
        'capo': capo,
        'credit': credit,
        'link': link?.toString(),
        'sections': [
          for (final section in sections) {'name': section.name, 'lines': _lines(section)},
        ],
      };

  List<List<String>> _lines(Section section) {
    final lines = <int, List<String>>{};
    for (final token in tokens.sublist(section.start, section.end)) {
      (lines[token.line] ??= []).add(token.label);
    }
    return lines.values.toList();
  }
}
