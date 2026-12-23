import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/titles.dart';

void main() {
  test('clean title and similarity', () {
    expect(cleanTitle('Stand By Me (Audio)'), 'Stand By Me');
    expect(cleanTitle('Lithium [Official HD Music Video]'), 'Lithium');
    expect(cleanTitle('Come Together - Remastered 2009'), 'Come Together');
    expect(similarity('Ben E. King', 'ben e king'), 1.0);
    expect(splitTitle('Ben E. King - Stand By Me (Audio)'), ('Ben E. King', 'Stand By Me'));
  });

  test('sequence ratio agrees with difflib', () {
    // Values from Python: difflib.SequenceMatcher(None, a, b).ratio()
    expect(sequenceRatio('standbyme', 'standbyme'), 1.0);
    expect(sequenceRatio('abcd', 'bcde'), closeTo(0.75, 1e-12));
    expect(sequenceRatio('oasis', 'beneking'), closeTo(2 * 1 / 13, 1e-12));
    expect(sequenceRatio('', 'abc'), 0.0);
  });
}
