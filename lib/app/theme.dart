/// The app's colours and type: neutrals, one colour per chord root, and Archivo.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/chords.dart';
import '../core/vocab.dart';

/// Everything that is not a chord is a shade of grey, so that colour always means a chord.
abstract final class Shades {
  static const background = Color(0xFF12141A); // also dark letters on colour
  static const text = Color(0xFFF3F5F2); // also primary buttons and the playhead
  static const raised = Color(0xFF262A35); // raised surface, empty track
  static const outline = Color(0xFF4A5060); // also a filled button on a raised surface
  static const strongOutline = Color(0xFF7A8090); // radio ring when off, outline on a raised surface
  static const secondary = Color(0xFFA9AEB9);
  static const body = Color(0xFFC3C7D0); // body text under a title
  static const scrim = Color(0xB808090C); // behind a dialog
}

/// The two status marks that are not chords.
const inSyncColor = Color(0xFF6FE986), listeningColor = Color(0xFFF9C206), problemColor = Color(0xFFFE796B);

// By pitch class, C first.
const majorColors = [
  Color(0xFF11EACB), Color(0xFF0CCEE4), Color(0xFF5FC2FF), Color(0xFF8BAAFF), //
  Color(0xFFBA98FE), Color(0xFFE882E5), Color(0xFFFE8FB7), Color(0xFFFE796B),
  Color(0xFFFF9C47), Color(0xFFF9C206), Color(0xFFC1D93D), Color(0xFF6FE986),
];
const minorColors = [
  Color(0xFF2A408D), Color(0xFF523383), Color(0xFF6B276A), Color(0xFF7A1F47), //
  Color(0xFF7F211B), Color(0xFF6C3803), Color(0xFF5A4403), Color(0xFF444E02),
  Color(0xFF035720), Color(0xFF045448), Color(0xFF02525B), Color(0xFF014D71),
];
const minorOutlines = [
  Color(0xFF6D8DE8), Color(0xFF9D7DDC), Color(0xFFBF71BD), Color(0xFFD46A92), //
  Color(0xFFDB6D60), Color(0xFFD0792A), Color(0xFFB48C05), Color(0xFF8B9D26),
  Color(0xFF4CA95F), Color(0xFF0BAA92), Color(0xFF0BA5B6), Color(0xFF1B9DDD),
];

/// The colours of one chord. The outline stands in for the fill while the app is counting on
/// without hearing the song.
class ChordInk {
  const ChordInk(this.fill, this.letters, this.outline);
  final Color fill, letters, outline;

  static const none = ChordInk(Color(0xFF3A3F4D), Shades.text, Color(0xFF8C92A0));

  bool get darkLetters => letters == Shades.background;
}

/// The root picks the hue, and any minor third its deep shade. Slash chords follow the chord,
/// not the bass note.
ChordInk chordInk(String label) {
  final chord = parseChord(label);
  if (chord == null) return ChordInk.none;
  if (chord.isMinor) return ChordInk(minorColors[chord.root], Shades.text, minorOutlines[chord.root]);
  final color = majorColors[chord.root];
  return ChordInk(color, Shades.background, color);
}

/// A chord label as the app writes it.
String shownChord(String label) => label == noChord ? 'N.C.' : label;

/// How long sizes take to change; at once when the system asks for reduced motion.
Duration motionOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160);

/// Archivo at [size]. [line] is the line height in pixels, [spacing] the letter spacing in ems,
/// [width] the font's width axis (62 to 125).
TextStyle archivo(
  double size, {
  double? line,
  double weight = 400,
  double width = 100,
  double spacing = 0,
  bool tabular = false,
  Color? color,
}) =>
    TextStyle(
      fontFamily: 'Archivo',
      fontSize: size,
      height: line == null ? null : line / size,
      leadingDistribution: TextLeadingDistribution.even,
      fontWeight: FontWeight.values[(weight / 100).round() - 1],
      fontVariations: [FontVariation('wght', weight), FontVariation('wdth', width)],
      letterSpacing: spacing * size,
      fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
      color: color,
    );

/// The styles that more than one screen uses.
abstract final class Styles {
  static final wordmark = archivo(34, line: 40, weight: 800, width: 118, spacing: -0.02);
  static final listening = archivo(58, line: 58, weight: 800, width: 80, spacing: -0.015);
  static final title = archivo(50, line: 48, weight: 800, width: 80, spacing: -0.015).copyWith(wordSpacing: 4);
  static final button = archivo(17, weight: 700);
  static final body = archivo(17, line: 25);
}

ThemeData jazamTheme() {
  const colors = ColorScheme.dark(
    surface: Shades.background,
    onSurface: Shades.text,
    primary: Shades.text,
    onPrimary: Shades.background,
    secondary: Shades.text,
    onSecondary: Shades.background,
    outline: Shades.outline,
  );
  final base = ThemeData(colorScheme: colors, scaffoldBackgroundColor: Shades.background, fontFamily: 'Archivo');
  final body = Styles.body.copyWith(color: Shades.text);
  return base.copyWith(
    textTheme: base.textTheme.copyWith(bodyMedium: body, bodyLarge: body),
  );
}

/// See-through system bars, with dark status icons on a light screen top.
SystemUiOverlayStyle barsOn({required bool darkIcons}) => SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: darkIcons ? Brightness.dark : Brightness.light,
      statusBarBrightness: darkIcons ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    );

/// The licences Flutter does not collect by itself, for the licence page.
void registerLicences() => LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks(['jazam'], await rootBundle.loadString('THIRD_PARTY_NOTICES.md'));
      yield LicenseEntryWithLineBreaks(['Archivo'], await rootBundle.loadString('assets/fonts/OFL.txt'));
    });

/// How the screens other than Play along are held.
const upright = [DeviceOrientation.portraitUp];
