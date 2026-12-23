/// Where the hands go for a chord, on guitar and on bass.
///
/// The common open guitar shapes are written out. The rest are movable shapes with the root on
/// one of the lower strings, slid to where the chord is.
library;

import 'vocab.dart';

enum Instrument { guitar, bass }

const guitarStrings = [4, 9, 2, 7, 11, 4]; // pitch classes, from the low E string up
const bassStrings = [4, 9, 2, 7];

/// One shape. Lists run from the low E string up.
class GuitarShape {
  const GuitarShape(this.frets, this.fingers, {this.barre});

  final List<int> frets; // 0 open, -1 not played
  final List<int> fingers; // 1 to 4, 0 for none
  final (int, int)? barre; // (fret, first string): one finger across to the last string
}

/// One place to put a finger on the bass, and which tone of the chord it is.
typedef BassSpot = ({int string, int fret, String tone});

// The chord kinds with a shape, by their tones above the root in rising order.
const _kinds = {
  '0 4 7': '', '0 3 7': 'm', '0 4 7 10': '7', '0 4 7 11': 'maj7', '0 3 7 10': 'm7', //
  '0 4 7 9': '6', '0 3 7 9': 'm6', '0 2 4 7 10': '9', '0 2 4 7': 'add9', '0 2 7': 'sus2', '0 5 7': 'sus4',
  '0 5 7 10': '7sus4', '0 7': '5', '0 3 6': 'dim', '0 3 6 10': 'm7b5', '0 3 6 9': 'dim7', '0 4 8': 'aug',
};

String? _kind(Chord chord) => _kinds[({for (final tone in chord.intervals) tone % 12}.toList()..sort()).join(' ')];

const _x = -1;

// (root pitch class, kind) -> shape.
const _open = {
  (0, ''): GuitarShape([_x, 3, 2, 0, 1, 0], [0, 3, 2, 0, 1, 0]),
  (2, ''): GuitarShape([_x, _x, 0, 2, 3, 2], [0, 0, 0, 1, 3, 2]),
  (4, ''): GuitarShape([0, 2, 2, 1, 0, 0], [0, 2, 3, 1, 0, 0]),
  (7, ''): GuitarShape([3, 2, 0, 0, 0, 3], [2, 1, 0, 0, 0, 3]),
  (9, ''): GuitarShape([_x, 0, 2, 2, 2, 0], [0, 0, 1, 2, 3, 0]),
  (2, 'm'): GuitarShape([_x, _x, 0, 2, 3, 1], [0, 0, 0, 2, 3, 1]),
  (4, 'm'): GuitarShape([0, 2, 2, 0, 0, 0], [0, 2, 3, 0, 0, 0]),
  (9, 'm'): GuitarShape([_x, 0, 2, 2, 1, 0], [0, 0, 2, 3, 1, 0]),
  (0, '7'): GuitarShape([_x, 3, 2, 3, 1, 0], [0, 3, 2, 4, 1, 0]),
  (2, '7'): GuitarShape([_x, _x, 0, 2, 1, 2], [0, 0, 0, 2, 1, 3]),
  (4, '7'): GuitarShape([0, 2, 0, 1, 0, 0], [0, 2, 0, 1, 0, 0]),
  (7, '7'): GuitarShape([3, 2, 0, 0, 0, 1], [3, 2, 0, 0, 0, 1]),
  (9, '7'): GuitarShape([_x, 0, 2, 0, 2, 0], [0, 0, 2, 0, 3, 0]),
  (11, '7'): GuitarShape([_x, 2, 1, 2, 0, 2], [0, 2, 1, 3, 0, 4]),
  (0, 'maj7'): GuitarShape([_x, 3, 2, 0, 0, 0], [0, 3, 2, 0, 0, 0]),
  (2, 'maj7'): GuitarShape([_x, _x, 0, 2, 2, 2], [0, 0, 0, 1, 2, 3]),
  (4, 'maj7'): GuitarShape([0, 2, 1, 1, 0, 0], [0, 3, 1, 2, 0, 0]),
  (5, 'maj7'): GuitarShape([_x, _x, 3, 2, 1, 0], [0, 0, 3, 2, 1, 0]),
  (7, 'maj7'): GuitarShape([3, 2, 0, 0, 0, 2], [3, 1, 0, 0, 0, 2]),
  (9, 'maj7'): GuitarShape([_x, 0, 2, 1, 2, 0], [0, 0, 2, 1, 3, 0]),
  (2, 'm7'): GuitarShape([_x, _x, 0, 2, 1, 1], [0, 0, 0, 2, 1, 1]),
  (4, 'm7'): GuitarShape([0, 2, 0, 0, 0, 0], [0, 2, 0, 0, 0, 0]),
  (9, 'm7'): GuitarShape([_x, 0, 2, 0, 1, 0], [0, 0, 2, 0, 1, 0]),
  (0, '6'): GuitarShape([_x, 3, 2, 2, 1, 0], [0, 4, 2, 3, 1, 0]),
  (2, '6'): GuitarShape([_x, _x, 0, 2, 0, 2], [0, 0, 0, 1, 0, 2]),
  (4, '6'): GuitarShape([0, 2, 2, 1, 2, 0], [0, 2, 3, 1, 4, 0]),
  (7, '6'): GuitarShape([3, 2, 0, 0, 0, 0], [2, 1, 0, 0, 0, 0]),
  (9, '6'): GuitarShape([_x, 0, 2, 2, 2, 2], [0, 0, 1, 1, 1, 1]),
  (2, 'm6'): GuitarShape([_x, _x, 0, 2, 0, 1], [0, 0, 0, 2, 0, 1]),
  (4, 'm6'): GuitarShape([0, 2, 2, 0, 2, 0], [0, 1, 2, 0, 3, 0]),
  (9, 'm6'): GuitarShape([_x, 0, 2, 2, 1, 2], [0, 0, 2, 3, 1, 4]),
  (4, '9'): GuitarShape([0, 2, 0, 1, 0, 2], [0, 2, 0, 1, 0, 3]),
  (9, '9'): GuitarShape([_x, 0, 2, 4, 2, 3], [0, 0, 1, 4, 2, 3]),
  (0, 'add9'): GuitarShape([_x, 3, 2, 0, 3, 0], [0, 2, 1, 0, 3, 0]),
  (4, 'add9'): GuitarShape([0, 2, 4, 1, 0, 0], [0, 2, 4, 1, 0, 0]),
  (7, 'add9'): GuitarShape([3, _x, 0, 2, 0, 3], [2, 0, 0, 1, 0, 3]),
  (9, 'add9'): GuitarShape([_x, 0, 2, 4, 2, 0], [0, 0, 1, 3, 2, 0]),
  (2, 'sus2'): GuitarShape([_x, _x, 0, 2, 3, 0], [0, 0, 0, 1, 2, 0]),
  (9, 'sus2'): GuitarShape([_x, 0, 2, 2, 0, 0], [0, 0, 1, 2, 0, 0]),
  (2, 'sus4'): GuitarShape([_x, _x, 0, 2, 3, 3], [0, 0, 0, 1, 2, 3]),
  (4, 'sus4'): GuitarShape([0, 2, 2, 2, 0, 0], [0, 1, 2, 3, 0, 0]),
  (9, 'sus4'): GuitarShape([_x, 0, 2, 2, 3, 0], [0, 0, 1, 2, 3, 0]),
  (2, '7sus4'): GuitarShape([_x, _x, 0, 2, 1, 3], [0, 0, 0, 2, 1, 3]),
  (4, '7sus4'): GuitarShape([0, 2, 0, 2, 0, 0], [0, 1, 0, 2, 0, 0]),
  (9, '7sus4'): GuitarShape([_x, 0, 2, 0, 3, 0], [0, 0, 1, 0, 2, 0]),
  (2, '5'): GuitarShape([_x, _x, 0, 2, 3, _x], [0, 0, 0, 1, 2, 0]),
  (4, '5'): GuitarShape([0, 2, 2, _x, _x, _x], [0, 1, 2, 0, 0, 0]),
  (9, '5'): GuitarShape([_x, 0, 2, 2, _x, _x], [0, 0, 1, 2, 0, 0]),
  (2, 'dim'): GuitarShape([_x, _x, 0, 1, 3, 1], [0, 0, 0, 1, 3, 2]),
  (9, 'dim'): GuitarShape([_x, 0, 1, 2, 1, _x], [0, 0, 1, 3, 2, 0]),
  (2, 'm7b5'): GuitarShape([_x, _x, 0, 1, 1, 1], [0, 0, 0, 1, 1, 1]),
  (9, 'm7b5'): GuitarShape([_x, 0, 1, 0, 1, _x], [0, 0, 1, 0, 2, 0]),
  (2, 'dim7'): GuitarShape([_x, _x, 0, 1, 0, 1], [0, 0, 0, 1, 0, 2]),
  (9, 'dim7'): GuitarShape([_x, 0, 1, 2, 1, 2], [0, 0, 1, 3, 2, 4]),
  (0, 'aug'): GuitarShape([_x, 3, 2, 1, 1, 0], [0, 3, 2, 1, 1, 0]),
  (2, 'aug'): GuitarShape([_x, _x, 0, 3, 3, 2], [0, 0, 0, 2, 3, 1]),
  (7, 'aug'): GuitarShape([3, 2, 1, 0, 0, 3], [3, 2, 1, 0, 0, 4]),
  (4, 'aug'): GuitarShape([0, 3, 2, 1, 1, 0], [0, 4, 3, 1, 2, 0]),
  (9, 'aug'): GuitarShape([_x, 0, 3, 2, 2, 1], [0, 0, 4, 2, 3, 1]),
};

/// A movable shape: its frets are counted from the root's, which is on string [root]. With a
/// barre, the first finger lies across at the root's fret.
class _Movable {
  const _Movable(this.root, this.frets, this.fingers, {this.barre = false});
  final int root;
  final List<int?> frets;
  final List<int> fingers;
  final bool barre;

  GuitarShape at(int fret) => GuitarShape(
        [for (final f in frets) f == null ? _x : fret + f],
        fingers,
        barre: barre ? (fret, root) : null,
      );
}

const _movable = {
  '': [
    _Movable(0, [0, 2, 2, 1, 0, 0], [1, 3, 4, 2, 1, 1], barre: true),
    _Movable(1, [null, 0, 2, 2, 2, 0], [0, 1, 2, 3, 4, 1], barre: true),
  ],
  'm': [
    _Movable(0, [0, 2, 2, 0, 0, 0], [1, 3, 4, 1, 1, 1], barre: true),
    _Movable(1, [null, 0, 2, 2, 1, 0], [0, 1, 3, 4, 2, 1], barre: true),
  ],
  '7': [
    _Movable(0, [0, 2, 0, 1, 0, 0], [1, 3, 1, 2, 1, 1], barre: true),
    _Movable(1, [null, 0, 2, 0, 2, 0], [0, 1, 3, 1, 4, 1], barre: true),
  ],
  'maj7': [
    _Movable(0, [0, null, 1, 1, 0, null], [1, 0, 3, 4, 2, 0]),
    _Movable(1, [null, 0, 2, 1, 2, 0], [0, 1, 3, 2, 4, 1], barre: true),
  ],
  'm7': [
    _Movable(0, [0, 2, 0, 0, 0, 0], [1, 3, 1, 1, 1, 1], barre: true),
    _Movable(1, [null, 0, 2, 0, 1, 0], [0, 1, 3, 1, 2, 1], barre: true),
  ],
  '6': [
    _Movable(0, [0, null, -1, 1, 0, null], [2, 0, 1, 4, 3, 0]),
    _Movable(1, [null, 0, 2, 2, 2, 2], [0, 1, 3, 3, 3, 3]),
  ],
  'm6': [
    _Movable(0, [0, null, -1, 0, 0, null], [2, 0, 1, 3, 4, 0]),
    _Movable(1, [null, 0, 2, 2, 1, 2], [0, 1, 3, 3, 2, 4]),
  ],
  '9': [
    _Movable(0, [0, 2, 0, 1, 0, 2], [1, 3, 1, 2, 1, 4], barre: true),
    _Movable(1, [null, 0, -1, 0, 0, 0], [0, 2, 1, 3, 3, 3]),
  ],
  'add9': [
    _Movable(1, [null, 0, -1, -3, 0, null], [0, 3, 2, 1, 4, 0]),
    _Movable(2, [null, null, 0, -1, -2, 0], [0, 0, 3, 2, 1, 4]),
  ],
  'sus2': [
    _Movable(1, [null, 0, 2, 2, 0, 0], [0, 1, 3, 4, 1, 1], barre: true),
    _Movable(2, [null, null, 0, 2, 3, 0], [0, 0, 1, 3, 4, 1], barre: true),
  ],
  'sus4': [
    _Movable(0, [0, 2, 2, 2, 0, 0], [1, 2, 3, 4, 1, 1], barre: true),
    _Movable(1, [null, 0, 2, 2, 3, 0], [0, 1, 2, 3, 4, 1], barre: true),
  ],
  '7sus4': [
    _Movable(0, [0, 2, 0, 2, 0, 0], [1, 3, 1, 4, 1, 1], barre: true),
    _Movable(1, [null, 0, 2, 0, 3, 0], [0, 1, 3, 1, 4, 1], barre: true),
  ],
  '5': [
    _Movable(0, [0, 2, 2, null, null, null], [1, 3, 4, 0, 0, 0]),
    _Movable(1, [null, 0, 2, 2, null, null], [0, 1, 3, 4, 0, 0]),
  ],
  'dim': [
    _Movable(1, [null, 0, 1, 2, 1, null], [0, 1, 2, 4, 3, 0]),
    _Movable(2, [null, null, 0, 1, 3, 1], [0, 0, 1, 2, 4, 3]),
  ],
  'm7b5': [
    _Movable(0, [0, null, 0, 0, -1, null], [2, 0, 3, 4, 1, 0]),
    _Movable(1, [null, 0, 1, 0, 1, null], [0, 1, 3, 2, 4, 0]),
  ],
  'dim7': [
    _Movable(0, [0, null, -1, 0, -1, null], [2, 0, 1, 3, 1, 0]),
    _Movable(1, [null, 0, 1, -1, 1, null], [0, 2, 3, 1, 4, 0]),
  ],
  'aug': [
    _Movable(1, [null, 0, 3, 2, 2, null], [0, 1, 4, 2, 3, 0]),
    _Movable(2, [null, null, 0, -1, -1, -2], [0, 0, 4, 2, 3, 1]),
  ],
};

/// The shape for a chord, without its bass note; null when the app has none.
GuitarShape? guitarShape(String label) {
  final chord = parseChord(label), kind = chord == null ? null : _kind(chord);
  if (chord == null || kind == null) return null;
  final open = _open[(chord.root, kind)];
  if (open != null) return open;
  GuitarShape? best;
  var lowest = 99;
  for (final shape in _movable[kind]!) {
    var fret = (chord.root - guitarStrings[shape.root]) % 12;
    while (shape.frets.nonNulls.any((f) => fret + f < 1)) {
      fret += 12;
    }
    if (fret >= lowest) continue;
    lowest = fret;
    best = shape.at(fret);
  }
  return best;
}

/// The root, third, fifth and octave closest to the hand; null for no chord. The root is on the
/// E string up to the fourth fret, else on the A string.
List<BassSpot>? bassShape(String label) {
  final chord = parseChord(label);
  if (chord == null) return null;
  final low = (chord.root - bassStrings[0]) % 12;
  final string = low <= 4 ? 0 : 1, root = string == 0 ? low : (chord.root - bassStrings[1]) % 12;
  final tones = chord.intervals.toSet();
  final third = [4, 3, 5, 2].where(tones.contains).firstOrNull; // or what stands in for it
  final fifth = [7, 6, 8].where(tones.contains).firstOrNull;
  // With the third a fret below the root, a raised fifth above it is too far for one hand.
  final below = fifth == 8 && third == 4 && root >= 2;
  return [
    (string: string, fret: root, tone: 'R'),
    if (third != null)
      third >= 4 && root + third - 5 >= 0
          ? (string: string + 1, fret: root + third - 5, tone: const {4: '3', 5: '4'}[third]!)
          : (string: string, fret: root + third, tone: const {2: '2', 3: 'b3', 4: '3'}[third]!),
    if (fifth != null)
      below
          ? (string: string + 2, fret: root - 2, tone: '#5')
          : (string: string + 1, fret: root + fifth - 5, tone: const {6: 'b5', 7: '5', 8: '#5'}[fifth]!),
    if (!below) (string: string + 2, fret: root + 2, tone: '8'),
  ];
}

/// The fret at the top of a diagram four frets high.
int firstFret(Iterable<int> frets) {
  final pressed = [for (final fret in frets) if (fret > 0) fret]..sort();
  return pressed.isEmpty || pressed.last <= 4 ? 1 : pressed.first;
}
