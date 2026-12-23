import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/chords.dart';
import '../../core/live.dart';
import '../../core/shapes.dart';
import '../theme.dart';
import '../widgets/bar_grid.dart';
import '../widgets/buttons.dart';
import '../widgets/chord_diagram.dart';
import '../widgets/chord_text.dart';
import '../widgets/song_strip.dart';
import 'fix_timing.dart';

const _designHeight = 540.0; // of the chord area; on a shorter one the panel below shrinks with it

/// How high the panel with the next chord is: it grows as the change comes near.
double nextPanelHeight(int beatsLeft, {bool diagrams = false}) => switch (beatsLeft) {
      1 => diagrams ? 250 : 262,
      2 => diagrams ? 232 : 220,
      3 => diagrams ? 214 : 182,
      4 => diagrams ? 196 : 150,
      _ => diagrams ? 176 : 122,
    };

/// The width of that panel when the phone lies on its side.
double nextPanelWidth(int beatsLeft, {bool diagrams = false}) => switch (beatsLeft) {
      1 => diagrams ? 400 : 430,
      2 => 380,
      3 => diagrams ? 358 : 335,
      4 => diagrams ? 334 : 290,
      _ => diagrams ? 310 : 250,
    };

/// The chord to play now, as large as the screen allows, and the one after it.
///
/// When the song has not been heard for a while the app counts on, and shows outlines in place
/// of colour until the next match. This is the only screen that turns with the phone.
class PlayAlong extends StatefulWidget {
  const PlayAlong({
    super.key,
    required this.model,
    required this.title,
    required this.artist,
    required this.onBack,
    required this.fixing,
    required this.onChart,
    required this.onSounding,
    this.onChooseSheet,
    this.instrument,
    this.diagrams = false,
    this.onDiagrams,
    this.strongMatch,
    this.hearing = true,
  });

  final LiveModel model;
  final String title, artist;
  final VoidCallback onBack, onChart;
  final ValueChanged<bool> onSounding; // show the chords as they sound, or as written
  final VoidCallback? onChooseSheet; // when a sheet was looked for and none fits
  final Instrument? instrument; // of the chord diagrams; null when they are off in the settings
  final bool diagrams; // whether they show at the moment
  final ValueChanged<bool>? onDiagrams;
  final ValueNotifier<bool> fixing; // whether Fix the timing is open; the back gesture closes it
  final bool hearing; // false when the microphone cannot be used
  final bool? Function()? strongMatch; // about the latest match, when there was one

  @override
  State<PlayAlong> createState() => _PlayAlongState();
}

class _PlayAlongState extends State<PlayAlong> {
  late final Timer _timer;
  late LiveState _state = model.state;
  Object? _look; // everything on the screen that changes with time
  bool _changed = false; // the chord changed since the last look
  bool _covered = false; // by another screen
  bool? _turns; // whether the screen may turn with the phone

  LiveModel get model => widget.model;
  bool get _lost => !model.player.playing;

  /// The instrument to draw diagrams for, while they show.
  Instrument? get _drawn => widget.diagrams ? widget.instrument : null;

  @override
  void initState() {
    super.initState();
    widget.fixing.addListener(_onFixing);
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) => _tick());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _covered = !(ModalRoute.isCurrentOf(context) ?? true);
    _look = null;
    _letTurn();
  }

  @override
  void didUpdateWidget(PlayAlong old) {
    super.didUpdateWidget(old);
    // The same model can have changed too, such as which chords it shows.
    _state = model.state;
    _look = null;
  }

  @override
  void dispose() {
    _timer.cancel();
    widget.fixing.removeListener(_onFixing);
    SystemChrome.setPreferredOrientations(upright);
    super.dispose();
  }

  /// Thirty times a second: redraw only when something on screen would change.
  void _tick() {
    if (_covered) return;
    final state = model.state;
    final playing = model.player.playing;
    // The "last heard" line and the targets of Previous only show when it is needed.
    final seconds = playing && !widget.fixing.value ? null : model.player.tracker.sinceHeard?.floor();
    final previous = widget.fixing.value ? model.prevTarget : null;
    final look = (state.known, state.beat, state.segment, state.position.floor(), playing, seconds, previous);
    if (look == _look) return;
    setState(() {
      _look = look;
      _changed = state.segment != _state.segment;
      _state = state;
    });
  }

  void _onFixing() {
    _letTurn();
    _redraw();
  }

  /// The phone may turn while nothing lies over this screen.
  void _letTurn() {
    final free = !_covered && !widget.fixing.value;
    if (free == _turns) return;
    _turns = free;
    SystemChrome.setPreferredOrientations(
        free ? const [...upright, DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : upright);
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

  /// What to say while the song is not heard.
  String get _news {
    if (!_state.known) {
      return widget.hearing
          ? 'Play the song.\nThe chords start when Jazam hears it.'
          : 'The microphone is off. Set the timing by hand.';
    }
    return '${widget.hearing ? lastHeardText(model.player.tracker.sinceHeard) : 'The microphone is off'}. Still counting.';
  }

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
            child: OrientationBuilder(
              builder: (context, turned) => turned == Orientation.landscape
                  ? _onItsSide(context, now)
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(child: LayoutBuilder(builder: (context, area) => _chords(context, area.biggest, now))),
                      _bars(context),
                    ]),
            ),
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
    final next = _state.nextLabel, drawn = _drawn;
    final shrink = math.min(1.0, area.height / _designHeight);
    final top = MediaQuery.paddingOf(context).top + 8, lost = _lost;
    final letters = lost ? Shades.text : now.letters;
    final newsLines = lost && _state.known ? 1 : 2;
    final news = lost
        ? _news
        : widget.onChooseSheet == null
            ? null
            : 'No sheet fits this recording.\nThese chords were worked out from the sound.';
    final note = news == null ? 0.0 : 12 + newsLines * MediaQuery.textScalerOf(context).scale(18);
    return ClipRect(
      child: ColoredBox(
        color: lost ? Shades.background : now.fill,
        child: TweenAnimationBuilder(
          tween: Tween<double>(end: next == null ? 0 : nextPanelHeight(_state.known ? _state.beatsToNext : 99, diagrams: drawn != null) * shrink),
          // The panel grows towards the change. On the change itself it starts over at once.
          duration: _changed ? Duration.zero : motionOf(context),
          curve: Curves.easeOut,
          builder: (context, panel, header) {
            final label = shownChord(_state.label);
            final room = area.height - (top + 44 + 26 * shrink) - note - panel;
            final tall = drawn != null && hasShape(label, drawn) ? math.max(0.0, math.min(200 * shrink, room - 6)) : 0.0;
            final wide = area.width - (tall > 0 ? 48 + tall * diagramShape : 38);
            final (size, width) = fitChord(label, wide: wide, high: math.max(30, room - 18), outlined: lost);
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
              if (tall > 0)
                Positioned(
                  right: 18,
                  bottom: panel + 14 * shrink,
                  child: ChordDiagram(label, drawn!,
                      height: tall, ink: letters, paper: lost ? Shades.background : now.fill),
                ),
              if (next != null) Positioned(left: 0, right: 0, bottom: 0, height: panel, child: _next(next, panel, shrink, area.width)),
              if (news != null)
                Positioned(
                  left: 20,
                  right: 20,
                  top: top + 44 + 10,
                  child: Text(news,
                      maxLines: newsLines, overflow: TextOverflow.ellipsis, style: archivo(15, line: 20, weight: 600, color: letters)),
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
    final letters = lost ? Shades.text : ink.letters, fill = lost ? Shades.background : ink.fill;
    final drawn = _drawn;
    final tall = drawn != null && hasShape(label, drawn) ? math.min(200 * shrink, panel - 34 * shrink) : 0.0;
    final (size, width) = drawn == null
        ? fitChord(label, wide: wide - 110, high: math.max(74 * shrink, panel - 48 * shrink), outlined: lost)
        : fitChord(label, wide: wide - 48 - tall * diagramShape, high: panel - 97 * shrink, outlined: lost);
    final counted = _state.known;
    final count = Text(counted ? '$beats' : '',
        style: archivo((drawn == null ? 72 : 50) * shrink,
            line: (drawn == null ? 50.4 : 35) * shrink, weight: 800, width: 75, tabular: true));
    final word = Text(!counted ? 'Next' : (beats == 1 ? 'beat' : 'beats'), style: archivo(14, line: drawn == null ? 16 : 11, weight: 700));
    return Semantics(
      label: _state.known ? 'Next $label in $beats beat${beats == 1 ? '' : 's'}' : 'Next $label',
      excludeSemantics: true,
      child: DecoratedBox(
        key: const Key('next-panel'),
        decoration: BoxDecoration(
          color: fill,
          border: lost ? Border(top: BorderSide(color: ink.outline, width: 3)) : null,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: letters),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
              left: 20,
              top: top,
              child: ChordText(label,
                  size: math.min(size, 250), width: width, outline: lost ? ink.outline : null, textKey: const Key('next-chord')),
            ),
            if (drawn == null)
              Positioned(
                right: 20,
                top: top,
                child: MediaQuery.withNoTextScaling(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end, spacing: 10 * shrink, children: [count, word]),
                ),
              )
            else ...[
              Positioned(
                left: 20,
                bottom: 20 * shrink,
                child: MediaQuery.withNoTextScaling(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, spacing: 8, children: [count, word]),
                ),
              ),
              if (tall > 0)
                Positioned(
                  right: 18,
                  top: 16 * shrink,
                  child: ChordDiagram(label, drawn, height: tall, ink: letters, paper: fill),
                ),
            ],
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
          _SyncPill(inSync: !_lost, hearing: widget.hearing, onTap: _fix),
        ]),
      );

  // ------------------------------------------------------------------ on a music stand

  /// The layout for a phone on its side: now on the left, next on the right, one row of bars.
  Widget _onItsSide(BuildContext context, ChordInk now) {
    final screen = MediaQuery.sizeOf(context), edges = MediaQuery.paddingOf(context), lost = _lost;
    final left = math.max(44.0, edges.left), right = math.max(44.0, edges.right);
    final bar = model.barOf(_state.beat), next = _state.nextLabel, drawn = _drawn;
    final letters = lost ? Shades.text : now.letters;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: LayoutBuilder(builder: (context, area) {
          final high = area.maxHeight, shrink = math.min(1.0, high / 312);
          final top = math.max(12.0, edges.top + 4);
          final panelWidth = next == null
              ? 0.0
              : nextPanelWidth(_state.known ? _state.beatsToNext : 99, diagrams: drawn != null) * math.min(1, screen.width / 844) + right - 44;
          return ClipRect(
            child: ColoredBox(
              color: lost ? Shades.background : now.fill,
              child: TweenAnimationBuilder(
                tween: Tween<double>(end: panelWidth),
                duration: _changed ? Duration.zero : motionOf(context),
                curve: Curves.easeOut,
                builder: (context, panel, buttons) {
                  final label = shownChord(_state.label);
                  final room = high - top - 40 - 18 * shrink; // below the title, also with an outline around
                  final tall = drawn != null && hasShape(label, drawn) ? math.min(236 * shrink, room) : 0.0;
                  final wide = screen.width - left - 2 - panel - (tall > 0 ? tall * diagramShape + 28 : 20);
                  final (size, width) = fitChord(label,
                      wide: wide, high: math.min((drawn == null ? 231 : 210) * shrink, room - 4 * shrink), outlined: lost);
                  return Stack(children: [
                    Positioned(
                      left: left + 4,
                      right: math.max(panel, right + (widget.instrument == null ? 116 : 168)) + 16,
                      top: top + 6,
                      child: _sideHeader(letters),
                    ),
                    Positioned(
                      left: left + 2,
                      bottom: 22 * shrink,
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
                    if (tall > 0)
                      Positioned(
                        right: panel + 14,
                        bottom: 18 * shrink,
                        child: ChordDiagram(label, drawn!,
                            height: tall, ink: letters, paper: lost ? Shades.background : now.fill),
                      ),
                    if (next != null)
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        width: panel,
                        child: _sideNext(next, panel, right, high - top - 44, shrink),
                      ),
                    Positioned(right: right, top: top, child: buttons!),
                  ]);
                },
                child: Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                  if (widget.instrument != null)
                    DiagramButton(
                      on: widget.diagrams,
                      size: 44,
                      off: Shades.background,
                      outlined: false,
                      onPressed: () => widget.onDiagrams?.call(!widget.diagrams),
                    ),
                  _SyncPill(inSync: !lost, hearing: widget.hearing, onTap: _fix),
                ]),
              ),
            ),
          );
        }),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(left, 11, right, math.max(21, edges.bottom + 6)),
        child: BarGrid(
          model: model,
          first: bar ~/ 8 * 8,
          count: 8,
          perRow: 8,
          height: 46,
          fontSize: 23,
          bar: _state.known ? bar : -1,
          beat: _state.beat,
          outlined: lost,
          onBar: (bar) => _act(() => model.seekToBar(bar)),
        ),
      ),
    ]);
  }

  /// The title with the key and tempo beside it, or when the song was last heard.
  Widget _sideHeader(Color letters) => DefaultTextStyle.merge(
        style: TextStyle(color: letters),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, spacing: 12, children: [
          Flexible(
            child: Semantics(
              header: true,
              child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(17, line: 22, weight: 800)),
            ),
          ),
          Flexible(
            flex: 2,
            child: _lost
                ? Text(_news.replaceAll('\n', ' '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(14, line: 22, weight: 600))
                : Text([if (widget.artist.isNotEmpty) widget.artist, model.about].join(' \u{b7} '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(14, line: 22, weight: 500)),
          ),
        ]),
      );

  /// [free] is the height below the buttons, which lie over this panel.
  Widget _sideNext(String next, double panel, double right, double free, double shrink) {
    final ink = chordInk(next), label = shownChord(next), beats = _state.beatsToNext, lost = _lost;
    final letters = lost ? Shades.text : ink.letters, fill = lost ? Shades.background : ink.fill;
    final drawn = _drawn;
    final tall = drawn != null && hasShape(label, drawn)
        ? math.max(0.0, math.min(math.min(214 * shrink, panel - 102 - right), free - 18 * shrink - 8))
        : 0.0;
    final (size, width) = fitChord(label,
        wide: panel - (tall > 0 ? 32 + right + tall * diagramShape : 60),
        high: math.min(105 * shrink, free - 104 * shrink - 8),
        outlined: lost);
    final digits = (drawn == null ? 72 : 56) * shrink;
    return Semantics(
      label: _state.known ? 'Next $label in $beats beat${beats == 1 ? '' : 's'}' : 'Next $label',
      excludeSemantics: true,
      child: DecoratedBox(
        key: const Key('next-panel'),
        decoration: BoxDecoration(
          color: fill,
          border: lost ? Border(left: BorderSide(color: ink.outline, width: 3)) : null,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: letters),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
              left: 24,
              bottom: 104 * shrink,
              child: ChordText(label,
                  size: size, width: width, outline: lost ? ink.outline : null, textKey: const Key('next-chord')),
            ),
            Positioned(
              left: 24,
              bottom: 24 * shrink,
              child: MediaQuery.withNoTextScaling(
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, spacing: 10, children: [
                  if (_state.known) Text('$beats', style: archivo(digits, line: 0.7 * digits, weight: 800, width: 75, tabular: true)),
                  Text(!_state.known ? 'Next' : (beats == 1 ? 'beat' : 'beats'), style: archivo(16, line: 14, weight: 700)),
                ]),
              ),
            ),
            if (tall > 0)
              Positioned(
                right: right,
                bottom: 18 * shrink,
                child: ChordDiagram(label, drawn!, height: tall, ink: letters, paper: fill),
              ),
          ]),
        ),
      ),
    );
  }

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
          Text(_state.known ? 'Bar ${bar + 1} of ${model.bars}' : '${model.bars} bars', style: secondary),
        ]),
        const SizedBox(height: 8),
        BarGrid(
          model: model,
          first: bar ~/ 4 * 4,
          count: 8,
          bar: _state.known ? bar : -1,
          beat: _state.beat,
          outlined: _lost,
          onBar: (bar) => _act(() => model.seekToBar(bar)),
        ),
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: SongStrip(
            segments: model.segments,
            duration: model.analysis.duration,
            height: 22,
            position: _state.known ? _state.position : null,
            overhang: 4,
          ),
        ),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(_state.known ? fmtTime(_state.position.floorToDouble()) : '', style: small),
          Text(fmtTime(model.analysis.duration), style: small),
        ]),
        const SizedBox(height: 10),
        _controls(),
      ]),
    );
  }

  Widget _controls() {
    final instrument = widget.instrument, choose = widget.onChooseSheet;
    // A bass has no capo, so there is nothing to switch between.
    final sets = model.hasSecondSet && instrument != Instrument.bass;
    final chart = PillButton('Chart', kind: ButtonKind.outlined, height: 50, fontSize: 14, padding: 18, onPressed: widget.onChart);
    return Row(spacing: 8, children: [
      if (_lost)
        Expanded(child: PillButton('Set the timing by hand', height: 50, fontSize: 15, onPressed: _fix))
      else if (choose != null)
        Expanded(child: PillButton('Choose a chord sheet', height: 50, fontSize: 15, onPressed: choose))
      else if (sets)
        Expanded(
          child: SegmentedSwitch(
            labels: [model.capo > 0 ? 'Capo ${model.capo}' : 'As written', 'Sounding'],
            selected: model.extended ? 1 : 0,
            onSelected: (choice) => _act(() => widget.onSounding(choice == 1)),
          ),
        ),
      if (instrument != null)
        DiagramButton(on: widget.diagrams, onPressed: () => widget.onDiagrams?.call(!widget.diagrams)),
      if (_lost || sets || choose != null) chart else Expanded(child: chart),
    ]);
  }
}

/// Whether the app hears the song at the moment. Leads to Fix the timing.
class _SyncPill extends StatelessWidget {
  const _SyncPill({required this.inSync, required this.hearing, required this.onTap});
  final bool inSync, hearing;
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
                    border: inSync ? null : Border.all(color: hearing ? listeningColor : Shades.strongOutline, width: 2),
                  ),
                ),
                Text(inSync ? 'In sync' : (hearing ? 'Listening' : 'Mic off'),
                    key: const Key('sync-state'), style: archivo(14, weight: 700, color: Shades.text)),
              ]),
            ),
          ),
        ),
      );
}
