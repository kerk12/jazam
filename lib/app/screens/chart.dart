import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/chords.dart';
import '../../core/live.dart';
import '../theme.dart';
import '../widgets/bar_grid.dart';
import '../widgets/buttons.dart';
import '../widgets/chord_text.dart';

const _followAgain = Duration(seconds: 4); // after the user scrolled

/// The whole song in bars, under the names of its sections. It follows the song, and the user
/// can look around in it.
class ChartScreen extends StatefulWidget {
  const ChartScreen({super.key, required this.model, required this.title, required this.onBack, required this.onSettings});

  final LiveModel model;
  final String title;
  final VoidCallback onBack; // to Play along
  final VoidCallback onSettings;

  @override
  State<ChartScreen> createState() => _ChartScreenState();
}

class _ChartScreenState extends State<ChartScreen> {
  late final Timer _timer;
  Timer? _resume; // running while the user looks around
  bool _looking = false;
  final GlobalKey _here = GlobalKey();
  Object? _look; // what the footer shows
  (LiveModel, bool, int, bool)? _shown; // what the bars show ...
  Widget? _bars; // ... and the bars for it, to build them only when that changes

  LiveModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
    _follow(jump: true);
  }

  @override
  void didUpdateWidget(ChartScreen old) {
    super.didUpdateWidget(old);
    if (old.model != model) _follow(jump: true);
  }

  @override
  void dispose() {
    _timer.cancel();
    _resume?.cancel();
    super.dispose();
  }

  void _tick() {
    final state = model.state, bar = state.known ? model.barOf(state.beat) : -1;
    final look = (bar, state.segment, state.position.floor(), model.player.playing);
    if (look == _look) return;
    final moved = bar != _shown?.$3;
    setState(() => _look = look);
    if (moved && !_looking) _follow();
  }

  /// Brings the bar the song is in into view, once it is laid out.
  void _follow({bool jump = false}) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        final here = _here.currentContext;
        if (!mounted || here == null) return;
        final still = jump || MediaQuery.disableAnimationsOf(context);
        Scrollable.ensureVisible(here,
            alignment: 0.4, duration: still ? Duration.zero : const Duration(milliseconds: 300), curve: Curves.easeOut);
      })
      ..ensureVisualUpdate();
  }

  bool _scrolled(UserScrollNotification news) {
    if (news.direction != ScrollDirection.idle) {
      _looking = true;
      _resume?.cancel();
    } else if (_looking) {
      _resume?.cancel();
      _resume = Timer(_followAgain, _followNow);
    }
    return false;
  }

  void _followNow() {
    _resume?.cancel();
    _looking = false;
    _follow();
  }

  void _onBar(int bar) {
    model.seekToBar(bar);
    _look = null;
    _tick();
    _followNow();
  }

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _header(context),
          Expanded(child: NotificationListener<UserScrollNotification>(onNotification: _scrolled, child: _sections())),
          _footer(context),
        ]),
      );

  Widget _header(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(8, MediaQuery.paddingOf(context).top + 8, 20, 12),
        child: Row(spacing: 4, children: [
          JazamBackButton(onPressed: widget.onBack),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
              Semantics(
                header: true,
                child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(18, line: 22, weight: 800)),
              ),
              Text('${model.about} \u{b7} ${model.beatsPerBar} beats a bar',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(13, line: 17, color: Shades.secondary)),
            ]),
          ),
          PillButton(model.capo > 0 ? 'Capo ${model.capo}' : 'Chords',
              kind: ButtonKind.outlined,
              height: 44,
              fontSize: 14,
              padding: 16,
              spoken: model.capo > 0 ? 'Capo ${model.capo}, chord settings' : 'Chord settings',
              onPressed: widget.onSettings),
        ]),
      );

  Widget _sections() {
    final state = model.state, beat = state.beat, lost = !model.player.playing;
    final bar = state.known ? model.barOf(beat) : -1;
    final shown = (model, model.extended, bar, lost);
    if (shown == _shown) return _bars!;
    _shown = shown;
    return _bars = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
        for (final section in model.chart)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
            Semantics(
              header: true,
              child: Row(spacing: 12, children: [
                Expanded(child: Text(section.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: archivo(15, line: 20, weight: 800))),
                Text(fmtTime(section.start.floorToDouble()),
                    style: archivo(13, line: 20, weight: 500, tabular: true, color: Shades.secondary)),
              ]),
            ),
            BarGrid(
              model: model,
              first: section.first,
              count: section.bars,
              bar: bar,
              beat: beat,
              outlined: lost,
              height: 44,
              fontSize: 21,
              ticks: false,
              currentKey: _here,
              onBar: _onBar,
            ),
          ]),
      ]),
    );
  }

  /// Now and next. Leads back to Play along.
  Widget _footer(BuildContext context) {
    final state = model.state, next = state.nextLabel, lost = !model.player.playing;
    final height = 58.0 + math.max(34.0, MediaQuery.paddingOf(context).bottom + 12);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    Widget chord(String label, double size, double inset, double beside, String text) {
      final ink = chordInk(label), shown = shownChord(label);
      return Container(
        padding: EdgeInsets.fromLTRB(inset, 14, 8, 0),
        decoration: BoxDecoration(
          color: lost ? Shades.background : ink.fill,
          border: lost ? Border(top: BorderSide(color: ink.outline, width: 3)) : null,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: lost ? Shades.text : ink.letters),
          child: LayoutBuilder(builder: (context, box) {
            final room = math.max(20.0, box.maxWidth - 12 - beside * scale);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: ChordText(shown,
                    size: math.min<double>(size, fitWidth(shown, room, width: 75, outlined: lost)), width: 75, outline: lost ? ink.outline : null),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(text, maxLines: 2, style: archivo(14, line: 18, weight: 700, tabular: true)),
                ),
              ),
            ]);
          }),
        ),
      );
    }

    final now = state.known
        ? 'Now, bar ${model.barOf(state.beat) + 1}\n'
            '${fmtTime(state.position.floorToDouble())} of ${fmtTime(model.analysis.duration)}'
        : 'First chord\nNot heard yet';
    return Semantics(
      button: true,
      label: '${state.known ? 'Now' : 'First'} ${shownChord(state.label)}${next == null ? '' : ', next ${shownChord(next)}'}. Back to play along',
      onTap: widget.onBack,
      excludeSemantics: true,
      child: GestureDetector(
        key: const Key('chart-footer'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onBack,
        child: SizedBox(
          height: height,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 17, child: chord(state.label, 56, 20, 88, now)),
            if (next != null) Expanded(flex: 10, child: chord(next, 40, 16, 34, 'Next')),
          ]),
        ),
      ),
    );
  }
}
