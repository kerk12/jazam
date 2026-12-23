import 'package:material_ui/material_ui.dart';

import '../../core/recordings.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/rows.dart';

/// Bytes as the screen writes them: "119 MB".
String sizeText(int bytes) {
  final mb = bytes / 1e6;
  if (mb >= 999.5) return '${(mb / 1000).toStringAsFixed(1)} GB';
  return '${bytes > 0 && mb < 1 ? 1 : mb.round()} MB';
}

/// How long [time] is, in whole hours, or in days when it is long.
String timeText(Duration time) {
  final hours = (time.inMinutes / 60).round(), days = (time.inMinutes / 1440).round();
  if (hours < 1) return 'less than an hour';
  if (hours == 1) return '1 hour';
  return hours < 48 ? '$hours hours' : '$days days';
}

/// How many recordings there are, and when the next one goes.
String keptText(StorageUse use, DateTime now) {
  final next = use.next;
  if (use.count == 0 || next == null) return 'Nothing is saved.';
  final time = timeText(next.difference(now));
  return use.count == 1 ? '1 recording. It is deleted in $time.' : '${use.count} recordings. The next is deleted in $time.';
}

const _choices = {
  Retention.song: 'When I leave the song',
  Retention.day: 'After 1 day',
  Retention.week: 'After 1 week',
  Retention.month: 'After 1 month',
};

/// What the app keeps, how long, and a way to delete it now.
class StorageScreen extends StatelessWidget {
  const StorageScreen({
    super.key,
    required this.use,
    required this.retention,
    required this.onRetention,
    required this.onDelete,
    required this.onListen,
    required this.onBack,
    this.now = DateTime.now,
  });

  final StorageUse use;
  final Retention retention;
  final ValueChanged<Retention> onRetention;
  final VoidCallback onDelete, onListen, onBack;
  final DateTime Function() now;

  Future<void> _ask(BuildContext context) async {
    final sure = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Shades.raised,
      barrierColor: Shades.scrim,
      barrierLabel: 'Keep them',
      constraints: const BoxConstraints(),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (context) => _DeleteAll(size: sizeText(use.bytes)),
    );
    if (sure ?? false) onDelete();
  }

  @override
  Widget build(BuildContext context) => FillOrScroll(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
          child: Align(alignment: Alignment.centerLeft, child: JazamBackButton(onPressed: onBack)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: Text('Storage', style: Styles.title)),
            const SizedBox(height: 8),
            Text('Jazam needs a recording to time the chords and follow the room. It is never played, and it deletes itself.',
                style: archivo(16, line: 23, color: Shades.body)),
            const SizedBox(height: 26),
            _heading('Delete recordings'),
            const SizedBox(height: 4),
            for (final MapEntry(key: choice, value: label) in _choices.entries)
              RadioRow(title: label, plain: true, selected: choice == retention, onTap: () => onRetention(choice)),
            const SizedBox(height: 6),
            Text('Counted from the download. Hearing a song again does not extend it.',
                style: archivo(14, line: 20, color: Shades.secondary)),
          ]),
        ),
        const SizedBox(height: 24),
        const Spacer(),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _heading('On this phone now'),
            const SizedBox(height: 8),
            Text(sizeText(use.bytes),
                textScaler: TextScaler.noScaling,
                style: archivo(72, line: 66, weight: 800, width: 80, spacing: -0.02, tabular: true)),
            const SizedBox(height: 6),
            Text(keptText(use, now()), style: archivo(16, line: 23, color: Shades.body)),
            const SizedBox(height: 20),
            if (use.count > 0)
              PillButton('Delete all now', onPressed: () => _ask(context))
            else
              PillButton('Listen to the room', onPressed: onListen),
          ]),
        ),
      ]);

  Widget _heading(String text) =>
      Semantics(header: true, child: Text(text, style: archivo(15, line: 20, weight: 600, color: Shades.secondary)));
}

/// Asks before everything goes. Pops with true for yes.
class _DeleteAll extends StatelessWidget {
  const _DeleteAll({required this.size});
  final String size;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 30, 20, 30),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              header: true,
              child: Text('Delete all recordings?',
                  style: archivo(46, line: 45, weight: 800, width: 80, spacing: -0.015).copyWith(wordSpacing: 3.7)),
            ),
            const SizedBox(height: 14),
            Text('Their chords and timing go too. Jazam fetches a song again the next time it hears it.',
                style: archivo(17, line: 25, color: Shades.body)),
            const SizedBox(height: 26),
            PillButton('Delete $size', onPressed: () => Navigator.of(context).pop(true)),
            const SizedBox(height: 10),
            PillButton('Keep them', kind: ButtonKind.outlinedRaised, onPressed: () => Navigator.of(context).pop(false)),
          ]),
        ),
      );
}
