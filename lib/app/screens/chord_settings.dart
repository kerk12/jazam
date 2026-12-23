import 'package:material_ui/material_ui.dart';

import '../../core/chord_provider.dart';
import '../../core/live.dart';
import '../../core/shapes.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chord_blocks.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/rows.dart';

/// Where chords come from and how they are shown. What is chosen holds for every song, except
/// the beats in a bar.
class ChordSettings extends StatelessWidget {
  const ChordSettings({super.key, required this.session, required this.live, required this.onBack, required this.onOtherSheet});

  final Session session;
  final LiveModel live; // of the song being played
  final VoidCallback onBack, onOtherSheet;

  @override
  Widget build(BuildContext context) {
    final providers = session.chordProviders, provider = session.chordProvider;
    final fromSheet = session.song?.chords.fromSheet ?? false, diagrams = session.settings.diagrams;
    return FillOrScroll(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
        child: Align(alignment: Alignment.centerLeft, child: JazamBackButton(onPressed: onBack)),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text('Chords', style: Styles.title)),
          if (providers.isNotEmpty) ...[
            const SizedBox(height: 14),
            const _Heading('Take them from'),
            const SizedBox(height: 8),
            RadioRow(
              title: 'The recording itself',
              detail: 'Worked out on this phone. Major and minor chords only.',
              selected: provider == null,
              onTap: () => session.useSource(recordingSource),
            ),
            for (final option in providers)
              RadioRow(
                title: option.name,
                detail: option.description,
                below: _below(option, chosen: option == provider, fromSheet: fromSheet),
                selected: option == provider,
                onTap: () => session.useSource(option.id),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 40),
                child: TextButton(
                  onPressed: onOtherSheet,
                  style: TextButton.styleFrom(
                    foregroundColor: Shades.text,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: const RoundedRectangleBorder(),
                  ),
                  child: Text('Use a different sheet',
                      style: archivo(16, line: 22, weight: 700).copyWith(decoration: TextDecoration.underline)),
                ),
              ),
            ),
          ],
          if (session.sheetProblem case final problem?)
            Padding(
              padding: const EdgeInsets.only(left: 40),
              child: Semantics(liveRegion: true, child: Text(problem, style: archivo(15, line: 21, weight: 600))),
            ),
          const SizedBox(height: 18),
          if (fromSheet && live.hasSecondSet && diagrams != Instrument.bass) ..._showAs() else ..._inThisSong(),
        ]),
      ),
      const Spacer(),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 30),
        child: Column(spacing: 14, children: [
          _setting('Diagrams', 216,
            SegmentedSwitch(
              labels: const ['Off', 'Guitar', 'Bass'],
              flex: const [8, 11, 10],
              fontSize: 15,
              selected: diagrams == null ? 0 : diagrams.index + 1,
              onSelected: (choice) => session.useDiagrams(choice == 0 ? null : Instrument.values[choice - 1]),
            )),
          _setting('Beats in a bar', 148,
            SegmentedSwitch(
              labels: const ['4', '3'],
              fontSize: 17,
              selected: switch (live.beatsPerBar) { 4 => 0, 3 => 1, _ => -1 },
              onSelected: (choice) => session.useBeatsPerBar(4 - choice),
            )),
        ]),
      ),
    ]);
  }

  /// The provider's warning, and what became of asking it.
  Widget? _below(ChordProvider option, {required bool chosen, required bool fromSheet}) {
    final notice = option.notice;
    final news = !chosen
        ? null
        : session.placing
            ? 'Getting the sheet'
            : (fromSheet ? null : 'No sheet from here fits this recording.');
    if (notice == null && news == null) return null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
      if (notice != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
            const CustomPaint(size: Size.square(20), painter: _Warning()),
            Expanded(child: Text(notice, style: archivo(15, line: 21, weight: 600))),
          ]),
        ),
      if (news != null) Semantics(liveRegion: true, child: Text(news, style: archivo(15, line: 21, weight: 600))),
    ]);
  }

  List<Widget> _showAs() => [
        const _Heading('Show them as'),
        const SizedBox(height: 4),
        RadioRow(
          title: live.capo > 0 ? 'Shapes with capo ${live.capo}' : 'As written',
          detail: 'What your hands play, as on the sheet',
          below: ChordBlocks(live.mainChords(), height: 34),
          selected: !live.extended,
          onTap: () => session.showSounding(false),
        ),
        RadioRow(
          title: 'Sounding chords',
          detail: 'What the room hears, with no capo',
          below: ChordBlocks(live.mainChords(extended: true), height: 34),
          selected: live.extended,
          onTap: () => session.showSounding(true),
        ),
      ];

  List<Widget> _inThisSong() => [
        const _Heading('Chords in this song'),
        const SizedBox(height: 14),
        ChordBlocks(live.mainChords(extended: live.extended), height: 72),
      ];

  Widget _setting(String title, double width, Widget control) => Row(spacing: 12, children: [
        Expanded(child: Semantics(header: true, child: Text(title, style: archivo(18, line: 25, weight: 800)))),
        SizedBox(width: width, child: control),
      ]);
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) =>
      Semantics(header: true, child: Text(text, style: archivo(15, line: 20, weight: 600, color: Shades.secondary)));
}

class _Warning extends CustomPainter {
  const _Warning();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
      Path()
        ..addPolygon(const [Offset(10, 2.5), Offset(18.5, 17), Offset(1.5, 17)], true)
        ..moveTo(10, 8)
        ..lineTo(10, 12.5)
        ..moveTo(10, 14)
        ..lineTo(10, 15.2),
      Paint()
        ..color = Shades.text
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2);

  @override
  bool shouldRepaint(_Warning old) => false;
}
