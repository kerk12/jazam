// Every shape against music theory: which notes it sounds, and whether a hand can hold it.
import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/shapes.dart';
import 'package:jazam/core/vocab.dart';

const kinds = [
  '', 'm', '7', 'maj7', 'm7', '6', '9', 'add9', 'sus2', 'sus4', '5', 'dim', 'm7b5', 'aug', //
  'm6', '7sus4', 'dim7',
];

void main() {
  final labels = [for (final root in pitches) for (final kind in kinds) '$root$kind'];

  void reachable(String label, Iterable<int> frets) {
    final base = firstFret(frets);
    for (final fret in frets) {
      if (fret > 0) expect(fret, inInclusiveRange(base, base + 3), reason: '$label: $frets');
    }
  }

  test('guitar: the right notes, within four frets', () {
    for (final label in labels) {
      final chord = parseChord(label)!, shape = guitarShape(label);
      expect(shape, isNotNull, reason: label);
      final GuitarShape(:frets, :fingers, :barre) = shape!;
      final reason = '$label: $frets';
      final tones = {for (final t in chord.intervals) t % 12};
      final sounds = [for (final (i, f) in frets.indexed) if (f >= 0) (guitarStrings[i] + f - chord.root) % 12];
      expect(tones.containsAll(sounds), isTrue, reason: '$reason sounds $sounds, not only $tones');
      expect(sounds.first, 0, reason: '$reason does not have the root at the bottom');
      // Everything but the fifth has to be there; a plain or altered triad has all its notes.
      final needed = tones.length <= 3 ? tones : tones.difference({7});
      expect(sounds.toSet().containsAll(needed), isTrue, reason: '$reason lacks some of $needed');
      reachable(label, frets);
      expect(frets.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(12), reason: reason);

      // A finger for every pressed string and no other, and higher fingers never lie lower.
      for (var i = 0; i < 6; i++) {
        expect(fingers[i] > 0, frets[i] > 0, reason: '$reason fingers $fingers');
        for (var j = 0; j < 6; j++) {
          if (fingers[i] > 0 && fingers[i] < fingers[j]) {
            expect(frets[i], lessThanOrEqualTo(frets[j]), reason: '$reason fingers $fingers');
          }
          if (fingers[i] > 0 && fingers[i] == fingers[j]) expect(frets[i], frets[j], reason: '$reason fingers $fingers');
        }
      }
      if (barre case (final fret, final first)) {
        expect(frets.skip(first).every((f) => f >= fret), isTrue, reason: reason);
        expect((frets[first], frets.last >= fret), (fret, true), reason: reason);
      }
    }
  });

  test('bass: the right notes, within four frets', () {
    const semitones = {'R': 0, '2': 2, 'b3': 3, '3': 4, '4': 5, 'b5': 6, '5': 7, '#5': 8, '8': 0};
    for (final label in labels) {
      final chord = parseChord(label)!, spots = bassShape(label)!;
      final reason = '$label: $spots';
      for (final (:string, :fret, :tone) in spots) {
        expect((bassStrings[string] + fret - chord.root) % 12, semitones[tone], reason: reason);
        expect(chord.intervals, contains(semitones[tone]), reason: reason);
        expect(fret, greaterThanOrEqualTo(0), reason: reason);
      }
      expect({for (final s in spots) (s.string, s.fret)}, hasLength(spots.length), reason: reason);
      final tones = {for (final s in spots) semitones[s.tone]};
      final hasThird = chord.intervals.any((t) => t == 3 || t == 4); // else a second or fourth takes its place
      expect(tones, {for (final t in chord.intervals) if (t < 9 && !(t == 2 && hasThird)) t}, reason: reason);
      reachable(label, [for (final s in spots) s.fret]);
    }
  });

  test('the shapes of the mockups', () {
    const drawn = {
      'G': [3, 2, 0, 0, 0, 3], 'Em': [0, 2, 2, 0, 0, 0], 'C': [-1, 3, 2, 0, 1, 0], 'D': [-1, -1, 0, 2, 3, 2], //
      'A': [-1, 0, 2, 2, 2, 0], 'E': [0, 2, 2, 1, 0, 0], 'F#m': [2, 4, 4, 2, 2, 2], 'F#': [2, 4, 4, 3, 2, 2],
      'Bm': [-1, 2, 4, 4, 3, 2], 'B': [-1, 2, 4, 4, 4, 2], 'Cm': [-1, 3, 5, 5, 4, 3], 'C#m': [-1, 4, 6, 6, 5, 4],
      'Bbm': [-1, 1, 3, 3, 2, 1],
    };
    drawn.forEach((label, frets) => expect(guitarShape(label)!.frets, frets, reason: label));
    expect(guitarShape('F#m')!.barre, (2, 0));
    expect(guitarShape('Cm')!.barre, (3, 1));
  });

  test('a slash chord has its plain shape, and an unknown chord none', () {
    expect(guitarShape('D/F#')!.frets, guitarShape('D')!.frets);
    expect(guitarShape('Gb')!.frets, guitarShape('F#')!.frets);
    expect(guitarShape('C13'), isNull);
    expect(guitarShape(noChord), isNull);
    expect(bassShape(noChord), isNull);
    expect(bassShape('C13'), isNotNull);
  });
}
