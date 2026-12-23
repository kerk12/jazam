import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/chords.dart';
import '../core/live.dart';
import '../core/vocab.dart';

const _major = Color(0xFF38BDF8), _minor = Color(0xFFE879F9), _colour = Color(0xFFFBBF24);
const _dim = Color(0xFF7C8594);

Color chordColor(String label) => switch (chordFamily(label)) {
      ChordFamily.major => _major,
      ChordFamily.minor => _minor,
      ChordFamily.colour => _colour,
      ChordFamily.none => _dim,
    };

String _shown(String label) => label == noChord ? 'N.C.' : label;

/// The live display: current chord, next chord, bar grid, sync state and the manual controls.
class LiveView extends StatefulWidget {
  const LiveView({
    super.key,
    required this.model,
    required this.title,
    required this.syncText,
    required this.onBack,
    this.log = const [],
  });

  final LiveModel model;
  final String title;
  final String Function() syncText;
  final VoidCallback onBack;
  final List<String> log;

  @override
  State<LiveView> createState() => _LiveViewState();
}

class _LiveViewState extends State<LiveView> {
  static const _rowHeight = 34.0;
  late Timer _timer;
  late LiveState _state;
  String _sync = '';
  bool _playing = false;
  int _second = -1;
  int _row = -1, _perRow = 16;
  final _scroll = ScrollController();

  LiveModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    _state = model.state;
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) => _tick());
  }

  @override
  void dispose() {
    _timer.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Thirty times a second: redraw only when something on screen would change.
  void _tick({bool force = false}) {
    final state = model.state;
    final sync = widget.syncText();
    final playing = model.player.playing;
    final second = state.position.floor();
    if (force ||
        state.beat != _state.beat ||
        state.segment != _state.segment ||
        sync != _sync ||
        playing != _playing ||
        second != _second) {
      setState(() {
        _state = state;
        _sync = sync;
        _playing = playing;
        _second = second;
      });
    }
    _follow(state.beat < 0 ? 0 : state.beat);
  }

  /// Keep the current row of the grid near the middle.
  void _follow(int beat) {
    final row = beat ~/ _perRow;
    if (row == _row || !_scroll.hasClients) return;
    _row = row;
    final position = _scroll.position;
    final target = (row * _rowHeight - position.viewportDimension / 2 + _rowHeight / 2)
        .clamp(0.0, position.maxScrollExtent);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  void _act(VoidCallback action) {
    action();
    _row = -1;
    _tick(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = _state;
    final shift = model.player.latencyOffset;
    final next = state.nextLabel;
    final beats = state.beatsToNext;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.title, style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(model.subtitle, style: theme.textTheme.bodySmall?.copyWith(color: _dim)),
          ]),
        ),
        SizedBox(
          height: 150,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              Expanded(
                flex: 3,
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _shown(state.label),
                    key: const Key('current-chord'),
                    style: TextStyle(fontSize: 110, fontWeight: FontWeight.w800, color: chordColor(state.label), height: 1.1),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (next != null) ...[
                    const Text('next', style: TextStyle(color: _dim)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(_shown(next),
                          key: const Key('next-chord'),
                          style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, color: chordColor(next))),
                    ),
                    if (beats > 0) Text('in $beats beat${beats == 1 ? '' : 's'}', style: const TextStyle(color: _dim)),
                  ],
                  if (state.beat >= 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('bar ${state.beat ~/ model.beatsPerBar + 1} \u{b7} beat ${state.beat % model.beatsPerBar + 1}',
                          style: const TextStyle(color: _dim)),
                    ),
                ]),
              ),
            ]),
          ),
        ),
        Expanded(child: _grid(state.beat)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(_playing ? '\u{25cf} in sync' : '\u{25cb} listening',
                  key: const Key('sync-state'),
                  style: TextStyle(fontWeight: FontWeight.bold, color: _playing ? Colors.greenAccent : Colors.amber)),
              const SizedBox(width: 10),
              Text(fmtTime(state.position)),
              const SizedBox(width: 8),
              Expanded(child: LinearProgressIndicator(value: (state.position / model.analysis.duration).clamp(0.0, 1.0))),
              const SizedBox(width: 8),
              Text(fmtTime(model.analysis.duration)),
            ]),
            Text(
              '$_sync${shift != 0 ? '   shift ${shift > 0 ? '+' : ''}${(shift * 1000).round()} ms' : ''}',
              style: const TextStyle(color: _dim, fontSize: 12),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: Wrap(spacing: 6, runSpacing: -4, alignment: WrapAlignment.center, children: [
            _button('Chord \u{2212}', () => model.prevChord()),
            _button('Chord +', () => model.nextChord()),
            _button('\u{2212}1 s', () => model.seek(-seekStep)),
            _button('+1 s', () => model.seek(seekStep)),
            _button('Shift \u{2212}', () => model.nudge(-syncStep)),
            _button('Shift +', () => model.nudge(syncStep)),
            if (model.hasSecondSet) _button(model.extended ? 'Written' : 'Sounding', () => model.toggleExtended()),
            OutlinedButton(onPressed: widget.onBack, child: const Text('Back')),
          ]),
        ),
        if (widget.log.isNotEmpty)
          ExpansionTile(
            dense: true,
            title: const Text('Timings', style: TextStyle(fontSize: 13)),
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: SelectableText(widget.log.join('\n'), style: const TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _button(String text, VoidCallback action) => OutlinedButton(
        onPressed: () => _act(action),
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(0, 36)),
        child: Text(text),
      );

  /// One cell per beat, the chord written where it changes. Tap a beat to say the song is there.
  Widget _grid(int current) {
    final labels = model.labels;
    final beats = model.analysis.beats;
    final perBar = model.beatsPerBar;
    var longest = 1;
    for (final label in labels) {
      if (label.length > longest) longest = label.length;
    }
    return LayoutBuilder(builder: (context, constraints) {
      const timeWidth = 46.0, barGap = 7.0;
      final cellWidth = 12.0 + 9.5 * longest;
      final bars = ((constraints.maxWidth - timeWidth - 16) / (perBar * cellWidth + barGap)).floor().clamp(1, 4);
      final perRow = perBar * bars;
      if (perRow != _perRow) {
        _perRow = perRow;
        _row = -1;
      }
      final rows = (labels.length / perRow).ceil();
      return ListView.builder(
        controller: _scroll,
        itemExtent: _rowHeight,
        itemCount: rows,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemBuilder: (context, row) {
          final start = row * perRow;
          return Row(children: [
            SizedBox(
              width: timeWidth,
              child: Text(fmtTime(beats[start]), textAlign: TextAlign.right, style: const TextStyle(color: _dim, fontSize: 12)),
            ),
            for (var i = start; i < start + perRow && i < labels.length; i++) ...[
              if ((i - start) % perBar == 0)
                Container(width: 1, height: _rowHeight - 10, margin: const EdgeInsets.symmetric(horizontal: (barGap - 1) / 2), color: const Color(0xFF3A4150)),
              Expanded(child: _cell(i, start, current, labels)),
            ],
            // Keep a short last row on the same grid as the others.
            for (var i = labels.length; i < start + perRow; i++) const Expanded(child: SizedBox()),
          ]);
        },
      );
    });
  }

  Widget _cell(int i, int rowStart, int current, List<String> labels) {
    final label = labels[i];
    final isCurrent = i == current;
    final changes = i == rowStart || label != labels[i - 1] || isCurrent;
    final color = chordColor(label);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _act(() => model.seekToBeat(i)),
      child: Container(
        height: _rowHeight - 6,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 4),
        decoration: BoxDecoration(color: isCurrent ? color : null, borderRadius: BorderRadius.circular(4)),
        child: Text(
          changes ? label : '\u{b7}',
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 15,
            color: isCurrent ? Colors.black : (i < current || !changes ? _dim : color),
          ),
        ),
      ),
    );
  }
}
