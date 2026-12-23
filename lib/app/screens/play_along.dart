import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/chords.dart';
import '../../core/live.dart';
import '../theme.dart';
import '../widgets/bar_cell.dart';
import '../widgets/buttons.dart';
import '../widgets/chord_text.dart';
import '../widgets/song_strip.dart';
import 'fix_timing.dart';

const _designHeight = 540.0; // of the chord area; on a shorter one the panel below shrinks with it

/// How high the panel with the next chord is: it grows as the change comes near.
double nextPanelHeight(int beatsLeft) => switch (beatsLeft) {
      1 => 262,
      2 => 220,
      3 => 182,
      4 => 150,
      _ => 122,
    };

/// The chord to play now, as large as the screen allows, and the one after it.
///
/// When the song has not been heard for a while the app counts on, and shows outlines in place
/// of colour until the next match.
class PlayAlong extends StatefulWidget {
  const PlayAlong({
    super.key,
    required this.model,
    required this.title,
    required this.artist,
    required this.onBack,
    required this.fixing,
    this.strongMatch,
  });

  final LiveModel model;
  final String title, artist;
  final VoidCallback onBack;
  final ValueNotifier<bool> fixing; // whether Fix the timing is open; the back gesture closes it
  final bool? Function()? strongMatch; // about the latest match, when there was one

  @override
  State<PlayAlong> createState() => _PlayAlongState();
}

class _PlayAlongState extends State<PlayAlong> {
  late final Timer _timer;
  late LiveState _state = model.state;
  Object? _look; // everything on the screen that changes with time
  bool _changed = false; // the chord changed since the last look

  LiveModel get model => widget.model;
  bool get _lost => !model.player.playing;

  @override
  void initState() {
    super.initState();
    widget.fixing.addListener(_redraw);
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) => _tick());
  }

  @override
  void dispose() {
    _timer.cancel();
    widget.fixing.removeListener(_redraw);
    super.dispose();
  }

  /// Thirty times a second: redraw only when something on screen would change.
  void _tick() {
    final state = model.state;
    final playing = model.player.playing;
    // The "last heard" line and the targets of Previous only show when it is needed.
    final seconds = playing && !widget.fixing.value ? null : model.player.tracker.sinceHeard?.floor();
    final previous = widget.fixing.value ? model.prevTarget : null;
    final look = (state.beat, state.segment, state.position.floor(), playing, seconds, previous);
    if (look == _look) return;
    setState(() {
      _look = look;
      _changed = state.segment != _state.segment;
      _state = state;
    });
  }

  void _redraw() {
    _look = null;
    _tick();
  }

  void _act(VoidCallback action) {
    action();
    _redraw();
  }

  void _fix() => widget.fixing.value = true;

  @override
  Widget build(BuildContext context) {
    final now = chordInk(_state.label), fixing = widget.fixing.value;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: barsOn(darkIcons: now.darkLetters && (fixing || !_lost)),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: Stack(children: [
          ExcludeSemantics(
            excluding: fixing,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: LayoutBuilder(builder: (context, area) => _chords(context, area.biggest, now))),
              _bars(context),
            ]),
          ),
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: motionOf(context),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) =>
                  SlideTransition(position: animation.drive(Tween(begin: const Offset(0, 1), end: Offset.zero)), child: child),
              child: fixing
                  ? FixTiming(
                      model: model,
                      title: widget.title,
                      heard: lastHeardText(model.player.tracker.sinceHeard, strong: widget.strongMatch?.call()),
                      onAct: _act,
                      onDone: () => widget.fixing.value = false,
                    )
                  : null,
            ),
          ),
        ]),
      ),
    );
  }

  // ------------------------------------------------------------------ now and next

  Widget _chords(BuildContext context, Size area, ChordInk now) {
    final next = _state.nextLabel;
    final shrink = math.min(1.0, area.height / _designHeight);
    final top = MediaQuery.paddingOf(context).top + 8, lost = _lost;
    final letters = lost ? Shades.text : now.letters;
    final note = lost ? 12 + MediaQuery.textScalerOf(context).scale(18) : 0.0; // the "last heard" line
    return ClipRect(
      child: ColoredBox(
        color: lost ? Shades.background : now.fill,
        child: TweenAnimationBuilder(
          tween: Tween<double>(end: next == null ? 0 : nextPanelHeight(_state.beatsToNext) * shrink),
          // The panel grows towards the change. On the change itself it starts over at once.
          duration: _changed ? Duration.zero : motionOf(context),
          curve: Curves.easeOut,
          builder: (context, panel, header) {
            final label = shownChord(_state.label);
            final room = area.height - (top + 44 + 26 * shrink) - note - panel - 18;
            final (size, width) = fitChord(label, wide: area.width - 38, high: math.max(30, room), outlined: lost);
            return Stack(children: [
              Positioned(
                left: 18,
                bottom: panel + 22 * shrink,
                child: Semantics(
                  label: 'Now $label',
                  excludeSemantics: true,
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: letters),
                    child: ChordText(label,
                        size: size, width: width, outline: lost ? now.outline : null, textKey: const Key('current-chord')),
                  ),
                ),
              ),
              if (next != null) Positioned(left: 0, right: 0, bottom: 0, height: panel, child: _next(next, panel, shrink, area.width)),
              if (lost)
                Positioned(
                  left: 20,
                  right: 20,
                  top: top + 44 + 10,
                  child: Text('${lastHeardText(model.player.tracker.sinceHeard)}. Still counting.',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(15, line: 20, weight: 600)),
                ),
              header!,
            ]);
          },
          child: Positioned(left: 8, right: 16, top: top, child: _header(letters)),
        ),
      ),
    );
  }

  Widget _next(String next, double panel, double shrink, double wide) {
    final ink = chordInk(next), label = shownChord(next), beats = _state.beatsToNext, lost = _lost;
    final top = 24 * shrink;
    final (size, width) =
        fitChord(label, wide: wide - 110, high: math.max(74 * shrink, panel - 48 * shrink), outlined: lost);
    return Semantics(
      label: 'Next $label in $beats beat${beats == 1 ? '' : 's'}',
      excludeSemantics: true,
      child: DecoratedBox(
        key: const Key('next-panel'),
        decoration: BoxDecoration(
          color: lost ? Shades.background : ink.fill,
          border: lost ? Border(top: BorderSide(color: ink.outline, width: 3)) : null,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: lost ? Shades.text : ink.letters),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
              left: 20,
              top: top,
              child: ChordText(label,
                  size: math.min(size, 250), width: width, outline: lost ? ink.outline : null, textKey: const Key('next-chord')),
            ),
            Positioned(
              right: 20,
              top: top,
              child: MediaQuery.withNoTextScaling(
                child: Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 10 * shrink, children: [
                  Text('$beats', style: archivo(72 * shrink, line: 50.4 * shrink, weight: 800, width: 75, tabular: true)),
                  Text(beats == 1 ? 'beat' : 'beats', style: archivo(14, line: 16, weight: 700)),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _header(Color letters) => DefaultTextStyle.merge(
        style: TextStyle(color: letters),
        child: Row(spacing: 4, children: [
          JazamBackButton(onPressed: widget.onBack, color: letters),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Semantics(
                header: true,
                child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(18, line: 22, weight: 800)),
              ),
              Text([if (widget.artist.isNotEmpty) widget.artist, model.about].join(' \u{b7} '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(13, line: 17, weight: 500)),
            ]),
          ),
          _SyncPill(inSync: !_lost, onTap: _fix),
        ]),
      );

  // --------------------------------------------------------------- bars and controls

  Widget _bars(BuildContext context) {
    final bar = model.barOf(_state.beat);
    final secondary = archivo(14, line: 18, color: Shades.secondary, tabular: true);
    final small = archivo(13, line: 16, color: Shades.secondary, tabular: true);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, math.max(28, MediaQuery.paddingOf(context).bottom + 12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(spacing: 12, children: [
          Expanded(
            child: Text(model.sectionAt(_state.position),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(14, line: 18, weight: 800)),
          ),
          Text('Bar ${bar + 1} of ${model.bars}', style: secondary),
        ]),
        const SizedBox(height: 8),
        _BarRows(model: model, bar: bar, beat: _state.beat, outlined: _lost, onBar: (bar) => _act(() => model.seekToBar(bar))),
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: SongStrip(
            segments: model.segments,
            duration: model.analysis.duration,
            height: 22,
            position: _state.position,
            overhang: 4,
          ),
        ),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(fmtTime(_state.position.floorToDouble()), style: small),
          Text(fmtTime(model.analysis.duration), style: small),
        ]),
        if (_lost) ...[
          const SizedBox(height: 10),
          PillButton('Set the timing by hand', height: 50, fontSize: 15, onPressed: _fix),
        ] else if (model.hasSecondSet) ...[
          const SizedBox(height: 10),
          SegmentedSwitch(
            labels: [model.capo > 0 ? 'Capo ${model.capo}' : 'As written', 'Sounding'],
            selected: model.extended ? 1 : 0,
            onSelected: (choice) => _act(() => model.showExtended(choice == 1)),
          ),
        ],
      ]),
    );
  }
}

/// Whether the app hears the song at the moment. Leads to Fix the timing.
class _SyncPill extends StatelessWidget {
  const _SyncPill({required this.inSync, required this.onTap});
  final bool inSync;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        hint: 'Fix the timing',
        child: Material(
          color: inSync ? Shades.background : Shades.raised,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                Container(
                  width: inSync ? 9 : 11,
                  height: inSync ? 9 : 11,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: inSync ? inSyncColor : null,
                    border: inSync ? null : Border.all(color: listeningColor, width: 2),
                  ),
                ),
                Text(inSync ? 'In sync' : 'Listening',
                    key: const Key('sync-state'), style: archivo(14, weight: 700, color: Shades.text)),
              ]),
            ),
          ),
        ),
      );
}

/// Two rows of four bars: the row the song is in, and the one after it.
class _BarRows extends StatelessWidget {
  const _BarRows({required this.model, required this.bar, required this.beat, required this.outlined, required this.onBar});

  final LiveModel model;
  final int bar, beat;
  final bool outlined;
  final ValueChanged<int> onBar;

  static const _perRow = 4, _gap = 3.0, _height = 54.0;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 2 * _height + _gap,
        child: LayoutBuilder(builder: (context, box) {
          final wide = (box.maxWidth - (_perRow - 1) * _gap) / _perRow;
          final first = bar ~/ _perRow * _perRow;
          final shown = [for (var b = first; b < first + 2 * _perRow && b < model.bars; b++) if (b != bar) b, bar];
          return Stack(clipBehavior: Clip.none, children: [
            for (final b in shown) // the current bar last, so that its ring lies on top
              Positioned(
                key: ValueKey(b),
                left: (b - first) % _perRow * (wide + _gap),
                top: (b - first) ~/ _perRow * (_height + _gap),
                width: wide,
                child: BarCell(
                  number: b + 1,
                  parts: model.barParts(b),
                  beatsPerBar: model.beatsPerBar,
                  beat: b == bar ? beat - b * model.beatsPerBar : null,
                  firstLabel: b % _perRow == 0 || model.startsNew(b),
                  outlined: outlined,
                  height: _height,
                  onTap: () => onBar(b),
                ),
              ),
          ]);
        }),
      );
}
