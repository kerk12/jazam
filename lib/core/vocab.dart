/// Chord labels as chord sheets write them: parsing, pitch classes, transposition.
/// Ported from livechords/vocab.py.
library;

import 'chords.dart';

final _labelRe = RegExp(r'^([A-G][#b]?)([^/]*)(?:/([A-G][#b]?))?$');
final _tokenRe = RegExp(r'sus2|sus4|sus|add\d+|[b#]\d+|\d+');
const _degree = {2: 2, 3: 4, 4: 5, 5: 7, 6: 9, 7: 10, 9: 2, 11: 5, 13: 9}; // scale degree -> semitones
const _numbers = [13, 11, 9, 7, 6, 5, 4, 2];

const _sharpSign = '\u{266f}';
const _flatSign = '\u{266d}';

class Chord {
  const Chord(this.label, this.root, this.quality, this.bass);

  final String label; // root + quality [+ /bass], spelled as on the sheet
  final int root; // pitch class
  final String quality;
  final int? bass;

  List<int> get intervals => qualityIntervals(quality);

  bool get isMinor {
    final tones = intervals;
    return tones.length > 1 && tones[1] == 3;
  }

  /// The major/minor label the sheet-free decoder would use for this chord, e.g. 'F#m'.
  String get triad => pitches[root] + (isMinor ? 'm' : '');
}

String _stripChars(String text, String chars) {
  var start = 0, end = text.length;
  while (start < end && chars.contains(text[start])) {
    start++;
  }
  while (end > start && chars.contains(text[end - 1])) {
    end--;
  }
  return text.substring(start, end);
}

/// 'F#m7/C#' -> Chord; null for anything that is not a chord ('N.C.', '%', 'x2').
Chord? parseChord(String text) {
  text = _stripChars(text.trim(), '*').replaceAll(_sharpSign, '#').replaceAll(_flatSign, 'b');
  text = text.replaceAll(RegExp(r'[()\s]'), '').replaceAll('6/9', '69');
  final match = _labelRe.firstMatch(text);
  if (match == null) return null;
  final root = match.group(1)!;
  final quality = match.group(2)!;
  final bass = match.group(3);
  if (quality.isNotEmpty) {
    final leftover = _stripChars(normaliseQuality(quality).replaceAll(_tokenRe, ''), 'majdiug+');
    if (leftover.isNotEmpty) return null; // leftover letters: a word, not a chord quality
  }
  final label = root + quality + (bass != null ? '/$bass' : '');
  return Chord(label, pitchClass(root), quality, bass != null ? pitchClass(bass) : null);
}

String normaliseQuality(String quality) {
  var s = quality.replaceAll(RegExp(r'[()\s,]'), '');
  const symbols = {
    '\u{394}': 'maj7',
    '\u{b0}': 'dim',
    '\u{ba}': 'dim',
    '\u{f8}': 'm7b5',
    _flatSign: 'b',
    _sharpSign: '#',
  };
  symbols.forEach((symbol, text) => s = s.replaceAll(symbol, text));
  if (s.startsWith('M')) {
    final head = s.substring(0, s.length < 3 ? s.length : 3).toLowerCase();
    if (head != 'maj' && head != 'min') s = 'maj${s.substring(1)}'; // CM7 -> Cmaj7
  }
  s = s.toLowerCase();
  s = s.replaceFirst(RegExp(r'^ma(?=\d|$)'), 'maj');
  s = s.replaceFirst(RegExp(r'^(min|mi(?=\d|$)|-)'), 'm');
  return s;
}

/// Semitones above the root for any quality suffix, root first: 'm7b5' -> [0, 3, 6, 10].
List<int> qualityIntervals(String quality) {
  var s = normaliseQuality(quality);
  int? third = 4;
  var fifth = 7;
  var seventh = 10; // what a 7 / 9 / 11 / 13 adds
  final extra = <int>[];

  if (s.startsWith('maj')) {
    s = s.substring(3);
    seventh = 11;
  } else if (s.startsWith('dim')) {
    s = s.substring(3);
    third = 3;
    fifth = 6;
    seventh = 9;
  } else if (s.startsWith('aug')) {
    s = s.substring(3);
    fifth = 8;
  } else if (s.startsWith('+')) {
    s = s.substring(1);
    fifth = 8;
  } else if (s.startsWith('m')) {
    s = s.substring(1);
    third = 3;
    if (s.startsWith('maj')) {
      s = s.substring(3);
      seventh = 11;
    }
  }

  for (final match in _tokenRe.allMatches(s)) {
    final token = match.group(0)!;
    if (token == 'sus2') {
      third = 2;
    } else if (token == 'sus4' || token == 'sus') {
      third = 5;
    } else if (token.startsWith('add')) {
      final semitones = _degree[int.parse(token.substring(3))];
      if (semitones != null) extra.add(semitones);
    } else if (token[0] == 'b' || token[0] == '#') {
      final degree = int.parse(token.substring(1));
      final shift = token[0] == 'b' ? -1 : 1;
      if (degree == 5) {
        fifth = 7 + shift;
      } else if (_degree.containsKey(degree)) {
        extra.add((_degree[degree]! + shift) % 12);
      }
    } else {
      final numbers = _splitNumbers(token);
      for (final number in numbers) {
        if (number == 5) {
          third = null; // power chord
        } else if (number == 6) {
          extra.add(9);
        } else if (number == 2 || number == 4) {
          extra.add(_degree[number]!);
        } else {
          // 7, 9, 11, 13
          if (!(number == 9 && numbers.contains(6))) extra.add(seventh); // a 6/9 chord has no seventh
          if (number >= 9) extra.add(2);
          if (number == 11) extra.add(5);
          if (number == 13) extra.add(9);
        }
      }
    }
  }

  final tones = <int>{0}; // a set keeps first-seen order
  if (third != null) tones.add(third);
  tones.add(fifth);
  tones.addAll(extra);
  return tones.toList();
}

/// '7' -> [7], '13' -> [13], '69' -> [6, 9].
List<int> _splitNumbers(String digits) {
  final numbers = <int>[];
  outer:
  while (digits.isNotEmpty) {
    for (final number in _numbers) {
      final text = number.toString();
      if (digits.startsWith(text)) {
        numbers.add(number);
        digits = digits.substring(text.length);
        continue outer;
      }
    }
    digits = digits.substring(1);
  }
  return numbers;
}

/// Shift a label up by semitones, spelled with [pitches]. 0 keeps the spelling.
String transposeLabel(String label, int semitones) {
  final chord = parseChord(label);
  if (chord == null || semitones % 12 == 0) return label;
  final bass = chord.bass != null ? '/${pitches[(chord.bass! + semitones) % 12]}' : '';
  return pitches[(chord.root + semitones) % 12] + chord.quality + bass;
}

enum ChordFamily { none, major, minor, colour }

/// How a label is coloured: major family, minor family, or sus/dim/aug ("colour").
/// The rule livechords.vocab.register() applies, which also reproduces chordomatic's own table.
ChordFamily chordFamily(String label) {
  final chord = parseChord(label);
  if (chord == null) return ChordFamily.none;
  final tones = chord.intervals;
  final second = tones.length > 1 ? tones[1] : null;
  if (second == 2 || second == 5 || !tones.contains(7)) return ChordFamily.colour;
  return second == 3 ? ChordFamily.minor : ChordFamily.major;
}
