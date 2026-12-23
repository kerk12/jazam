/// What the user chose, kept in one JSON file. Without a file, or with one that cannot be read,
/// everything has its default.
library;

import 'dart:convert';
import 'dart:io';

import 'chord_provider.dart' show recordingSource;
import 'recordings.dart' show Retention;
import 'shapes.dart' show Instrument;

class Settings {
  /// With no [file] nothing outlives this object.
  Settings([this._file]) {
    Object? json;
    try {
      json = jsonDecode(_file!.readAsStringSync());
    } catch (_) {}
    if (json is! Map) return;
    if (json['chordSource'] case final String source) chordSource = source;
    if (json['sounding'] case final bool value) sounding = value;
    retention = Retention.values.asNameMap()[json['retention']] ?? retention;
    diagrams = Instrument.values.asNameMap()[json['diagrams']];
    if (json['diagramsShown'] case final bool value) diagramsShown = value;
    if (json['beatsPerBar'] case final Map meters) {
      beatsPerBar.addAll({for (final MapEntry(:key, :value) in meters.entries) if (value is int) '$key': value});
    }
  }

  final File? _file;

  /// A chord provider's id, [recordingSource], or null while the user has not chosen: the first
  /// provider of the build, if it has one.
  String? chordSource;

  /// Whether chords are shown as they sound, not as the sheet writes them for its capo.
  bool sounding = false;

  /// How long recordings are kept.
  Retention retention = Retention.day;

  /// The instrument chord diagrams are for; null for no diagrams.
  Instrument? diagrams;

  /// Whether Play along shows them at the moment. Its button switches this.
  bool diagramsShown = true;

  /// Recording id -> beats in a bar, where the user changed them.
  final Map<String, int> beatsPerBar = {};

  void save() {
    final file = _file;
    if (file == null) return;
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(const JsonEncoder.withIndent(' ').convert({
      'chordSource': chordSource,
      'sounding': sounding,
      'retention': retention.name,
      'diagrams': diagrams?.name,
      'diagramsShown': diagramsShown,
      'beatsPerBar': beatsPerBar,
    }));
  }
}
