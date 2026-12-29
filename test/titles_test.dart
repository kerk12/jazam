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

  test('another version of a song is told by its title', () {
    const wanted = 'Guns N\' Roses Sweet Child O\' Mine';
    for (final title in [
      'Sweet Child O\' Mine (Karaoke Version)',
      'Guns N\' Roses - Sweet Child O\' Mine (Live in Tokyo 1992)',
      'Sweet Child O\' Mine - acoustic COVER',
      'Sweet Child O\' Mine [Slowed + Reverb]',
      'Sweet Child O\' Mine (sped up)',
      'Sweet Child O\' Mine (Nightcore)',
      'Sweet Child O\' Mine (Instrumental)',
      'Sweet Child O\' Mine (Someone Remix)',
      'Sweet Child O\' Mine (8D Audio)',
    ]) {
      expect(isOtherVersion(title, wanted), isTrue, reason: title);
    }
    for (final title in [
      'Guns N\' Roses - Sweet Child O\' Mine (Official Music Video)',
      'Sweet Child O\' Mine (Remastered) [Audio]',
      'Sweet Child O\' Mine - Topic',
    ]) {
      expect(isOtherVersion(title, wanted), isFalse, reason: title);
    }
    // Words inside other words do not count, and neither does what the song itself is called.
    expect(isOtherVersion('Olivia Rodrigo - deja vu (Official Video)', 'Olivia Rodrigo deja vu'), isFalse);
    expect(isOtherVersion('Alive - Pearl Jam', 'Pearl Jam Alive'), isFalse);
    expect(isOtherVersion('Discovered - Recovery (Audio)', 'Discovered Recovery'), isFalse);
    expect(isOtherVersion('Eagles - Hotel California (Live 1977)', 'Eagles Hotel California (Live)'), isFalse);
    expect(isOtherVersion('Eagles - Hotel California (Live) [Karaoke]', 'Eagles Hotel California (Live)'), isTrue);
    expect(isOtherVersion('Live And Let Die (Cover)', 'Wings Live And Let Die'), isTrue);
    expect(isOtherVersion('Live And Let Die (Audio)', 'Wings Live And Let Die'), isFalse);
  });

  test('sequence ratio agrees with difflib', () {
    // Values from Python: difflib.SequenceMatcher(None, a, b).ratio()
    expect(sequenceRatio('standbyme', 'standbyme'), 1.0);
    expect(sequenceRatio('abcd', 'bcde'), closeTo(0.75, 1e-12));
    expect(sequenceRatio('oasis', 'beneking'), closeTo(2 * 1 / 13, 1e-12));
    expect(sequenceRatio('', 'abc'), 0.0);
  });
}
