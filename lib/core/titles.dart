/// Song titles as services write them: cleaning, splitting and comparing.
library;

final _alnumRe = RegExp(r'[\p{L}\p{N}]', unicode: true);

String _norm(String text) =>
    _alnumRe.allMatches(text.toLowerCase()).map((match) => match.group(0)!).join();

/// difflib.SequenceMatcher(None, a, b).ratio(): 2 * matching characters / total characters.
double sequenceRatio(String a, String b) {
  if (a.isEmpty && b.isEmpty) return 1.0;
  return 2.0 * _matching(a, 0, a.length, b, 0, b.length) / (a.length + b.length);
}

int _matching(String a, int alo, int ahi, String b, int blo, int bhi) {
  if (alo >= ahi || blo >= bhi) return 0;
  // Longest common block; of equals, the one starting earliest in a, then earliest in b.
  var bestI = alo, bestJ = blo, bestK = 0;
  final width = bhi - blo;
  var previous = List<int>.filled(width + 1, 0);
  for (var i = alo; i < ahi; i++) {
    final current = List<int>.filled(width + 1, 0);
    final ca = a.codeUnitAt(i);
    for (var j = blo; j < bhi; j++) {
      if (ca != b.codeUnitAt(j)) continue;
      final k = previous[j - blo] + 1;
      current[j - blo + 1] = k;
      final si = i - k + 1, sj = j - k + 1;
      if (k > bestK || (k == bestK && (si < bestI || (si == bestI && sj < bestJ)))) {
        bestI = si;
        bestJ = sj;
        bestK = k;
      }
    }
    previous = current;
  }
  if (bestK == 0) return 0;
  return bestK +
      _matching(a, alo, bestI, b, blo, bestJ) +
      _matching(a, bestI + bestK, ahi, b, bestJ + bestK, bhi);
}

double similarity(String a, String b) => sequenceRatio(_norm(a), _norm(b));

/// Drop the decorations streaming and video titles add: '(feat. X)', '[Official Video]', '- Remastered 2011'.
String cleanTitle(String title) {
  title = title.replaceAll(RegExp(r'\s*[\(\[][^)\]]*[\)\]]'), '');
  title = title.replaceAll(
    RegExp(r'\s+-\s+.*\b(remaster\w*|version|live|edit|mix|mono|stereo|single)\b.*$', caseSensitive: false),
    '',
  );
  return title.trim();
}

// Words in a title that mean another version of a song than the record.
final _versionRe = RegExp(r'\b(live|cover|karaoke|instrumental|remix|nightcore|slowed|sped[ -]?up|reverb|8d)\b', caseSensitive: false);

/// Whether [title] names another version than [wanted] asks for: a live take, a cover, a
/// karaoke track. A word that [wanted] has too does not count, so 'Hotel California (Live)'
/// gets its live uploads.
bool isOtherVersion(String title, String wanted) {
  Set<String> words(String text) => {for (final match in _versionRe.allMatches(text)) match.group(1)!.toLowerCase()};
  return words(title).difference(words(wanted)).isNotEmpty;
}

/// A video title as (artist, song): 'Ben E. King - Stand By Me (Audio)' -> ('Ben E. King', 'Stand By Me').
(String, String) splitTitle(String title) {
  final at = title.indexOf(' - ');
  if (at < 0) return ('', cleanTitle(title));
  return (title.substring(0, at).trim(), cleanTitle(title.substring(at + 3)));
}
