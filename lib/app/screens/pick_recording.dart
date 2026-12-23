import 'package:material_ui/material_ui.dart';

import '../../core/chord_provider.dart';
import '../../core/song_provider.dart';
import '../session.dart' show Pick;
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/fill_or_scroll.dart';
import '../widgets/text_field.dart';

/// A link as typed or pasted; null when it is none.
Uri? parseLink(String text) {
  final link = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  return link == null || !link.host.contains('.') || text.contains(' ') ? null : link;
}

/// Getting the chords from a link or a file, without listening first.
class PickRecording extends StatefulWidget {
  const PickRecording({
    super.key,
    required this.songProviders,
    required this.chordProviders,
    required this.pickFile,
    required this.onPicked,
    required this.onBack,
    this.artist = '',
    this.title = '',
    this.link,
    this.current = false,
  });

  final List<SongProvider> songProviders;
  final List<ChordProvider> chordProviders;
  final Future<String?> Function() pickFile;
  final ValueChanged<Pick> onPicked;
  final VoidCallback onBack;
  final String artist, title; // to begin with
  final Uri? link;
  final bool current; // the fields begin with the song being played, which needs no recording

  @override
  State<PickRecording> createState() => _PickRecordingState();
}

class _PickRecordingState extends State<PickRecording> {
  late final _link = TextEditingController(text: widget.link?.toString() ?? '');
  late final _artist = TextEditingController(text: widget.artist);
  late final _title = TextEditingController(text: widget.title);
  final _sheet = TextEditingController();
  String? _file;
  String? _linkProblem, _fileProblem, _sheetProblem;

  @override
  void dispose() {
    for (final field in [_link, _artist, _title, _sheet]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseFile() async {
    String? file, problem;
    try {
      file = await widget.pickFile();
      if (file == null) return;
    } catch (_) {
      problem = 'Jazam could not open that file.';
    }
    if (!mounted) return;
    setState(() {
      _file = file ?? _file;
      _fileProblem = problem;
      if (file == null) return;
      _link.clear(); // one or the other
      _linkProblem = null;
    });
  }

  void _go() {
    final songs = widget.songProviders, linkText = _link.text.trim(), sheetText = _sheet.text.trim();
    final link = linkText.isEmpty ? null : parseLink(linkText), sheetLink = sheetText.isEmpty ? null : parseLink(sheetText);
    final artist = _artist.text.trim(), title = _title.text.trim();
    final nothing = linkText.isEmpty && _file == null && !widget.current && (title.isEmpty || songs.isEmpty);
    setState(() {
      _linkProblem = nothing
          ? 'Paste a link, choose a file or name the song.'
          : linkText.isEmpty || (link != null && songs.any((provider) => provider.accepts(link)))
              ? null
              : songs.length == 1
                  ? 'This is not a link to a song on ${songs.single.name}.'
                  : 'Jazam cannot use this link.';
      _fileProblem = nothing && songs.isEmpty ? 'Choose a file first.' : null;
      _sheetProblem = sheetText.isEmpty || (sheetLink != null && widget.chordProviders.any((provider) => provider.accepts(sheetLink)))
          ? null
          : 'Jazam cannot read chords from this link.';
    });
    if (_linkProblem != null && songs.isNotEmpty || _fileProblem != null || _sheetProblem != null) return;
    FocusScope.of(context).unfocus();
    widget.onPicked((artist: artist, title: title, link: link, file: _file, sheetLink: sheetLink));
  }

  @override
  Widget build(BuildContext context) {
    final songs = widget.songProviders, file = _file, fileProblem = _fileProblem;
    return FillOrScroll(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
        child: Align(alignment: Alignment.centerLeft, child: JazamBackButton(onPressed: widget.onBack)),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text('Pick the recording', style: Styles.title)),
          const SizedBox(height: 12),
          Text('Jazam gets its chords, then listens for the song in the room.',
              style: archivo(16, line: 23, color: Shades.body)),
          const SizedBox(height: 26),
          if (songs.isNotEmpty) ...[
            JazamField(
              label: songs.length == 1 ? '${songs.single.name} link' : 'Song link',
              controller: _link,
              problem: _linkProblem,
              link: true,
              onChanged: (text) {
                if (_file != null && text.isNotEmpty) setState(() => _file = null);
              },
            ),
            const SizedBox(height: 20),
          ],
          PillButton(
            file == null
                ? (songs.isEmpty ? 'Choose an audio file' : 'Choose an audio file instead')
                : file.split(RegExp(r'[\\/]')).last,
            spoken: file == null ? null : 'Audio file ${file.split(RegExp(r'[\\/]')).last}. Choose another',
            kind: ButtonKind.outlined,
            height: 52,
            onPressed: _chooseFile,
          ),
          if (fileProblem != null)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Semantics(liveRegion: true, child: Text(fileProblem, style: archivo(14, line: 19, weight: 600))),
            ),
          const SizedBox(height: 20),
          Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
            Expanded(child: JazamField(label: 'Artist', controller: _artist)),
            Expanded(child: JazamField(label: 'Song', controller: _title, last: widget.chordProviders.isEmpty)),
          ]),
          if (widget.chordProviders.isNotEmpty) ...[
            const SizedBox(height: 20),
            JazamField(
              label: 'Chord sheet link',
              controller: _sheet,
              placeholder: 'Optional',
              help: 'Leave empty and Jazam finds the best-rated sheet.',
              problem: _sheetProblem,
              link: true,
              last: true,
            ),
          ],
        ]),
      ),
      const Spacer(),
      Padding(padding: const EdgeInsets.fromLTRB(20, 24, 20, 30), child: PillButton('Get the chords', onPressed: _go)),
    ]);
  }
}
