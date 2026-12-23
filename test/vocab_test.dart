import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/vocab.dart';

void main() {
  test('base qualities', () {
    const expected = {
      '': [0, 4, 7],
      'm': [0, 3, 7],
      '7': [0, 4, 7, 10],
      'maj7': [0, 4, 7, 11],
      'm7': [0, 3, 7, 10],
      'sus2': [0, 2, 7],
      'sus4': [0, 5, 7],
      'dim': [0, 3, 6],
      'aug': [0, 4, 8],
    };
    expected.forEach((quality, intervals) => expect(qualityIntervals(quality), intervals, reason: quality));
  });

  test('extended qualities', () {
    const expected = {
      'add9': [0, 4, 7, 2],
      '6': [0, 4, 7, 9],
      'm6': [0, 3, 7, 9],
      '9': [0, 4, 7, 10, 2],
      'maj9': [0, 4, 7, 11, 2],
      'm7b5': [0, 3, 6, 10],
      'dim7': [0, 3, 6, 9],
      '7sus4': [0, 5, 7, 10],
      'sus': [0, 5, 7],
      '5': [0, 7],
      'M7': [0, 4, 7, 11],
      'min7': [0, 3, 7, 10],
      '7#9': [0, 4, 7, 10, 3],
      '69': [0, 4, 7, 9, 2],
      '+': [0, 4, 8],
      'mmaj7': [0, 3, 7, 11],
    };
    expected.forEach((quality, intervals) => expect(qualityIntervals(quality), intervals, reason: quality));
  });

  test('parse chord', () {
    final chord = parseChord('F#m7/C#')!;
    expect((chord.root, chord.quality, chord.bass, chord.label), (6, 'm7', 1, 'F#m7/C#'));
    expect(chord.triad, 'F#m');
    expect(parseChord('Bb')!.root, 10);
    expect(parseChord('C(add9)')!.label, 'Cadd9');
    expect(parseChord('Dsus4')!.triad, 'D');
  });

  test('not a chord', () {
    for (final text in ['N.C.', 'x2', '%', 'Chorus', 'Bridge', '', 'Hold']) {
      expect(parseChord(text), isNull, reason: text);
    }
  });

  test('transpose', () {
    expect(transposeLabel('G', 2), 'A');
    expect(transposeLabel('Em7', 2), 'F#m7');
    expect(transposeLabel('D/F#', 2), 'E/Ab');
    expect(transposeLabel('Db', 0), 'Db'); // spelling kept when nothing moves
    expect(transposeLabel('C', -1), 'B');
  });

  test('chord families', () {
    expect(chordFamily('A7sus4'), ChordFamily.colour);
    expect(chordFamily('Dm9/F'), ChordFamily.minor);
    expect(chordFamily('Cadd9'), ChordFamily.major);
    expect(chordFamily('F#m7b5'), ChordFamily.colour); // no perfect fifth: diminished family
    expect(chordFamily('G6'), ChordFamily.major);
    expect(chordFamily('E5'), ChordFamily.major);
    expect(chordFamily('Am'), ChordFamily.minor);
    expect(chordFamily('N'), ChordFamily.none);
  });
}
