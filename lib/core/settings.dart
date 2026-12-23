/// What the user chose, kept in one JSON file. Without a file, or with one that cannot be read,
/// everything has its default.
library;

import 'dart:convert';
import 'dart:io';

import 'chord_provider.dart' show recordingSource;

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

  /// Recording id -> beats in a bar, where the user changed them.
  final Map<String, int> beatsPerBar = {};

  void save() {
    final file = _file;
    if (file == null) return;
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(const JsonEncoder.withIndent(' ').convert({
      'chordSource': chordSource,
      'sounding': sounding,
      'beatsPerBar': beatsPerBar,
    }));
  }
}
