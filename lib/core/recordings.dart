/// The recordings on this phone: what is kept, where it came from, and when it goes.
///
/// A recording is its audio, its timeline and its sheets, all named by its id. One JSON file
/// has a record of each. A recording is on record before its audio is in place, and stays on
/// record until all its files are gone, so that nothing is left behind when the app is stopped
/// in between.
library;

import 'dart:convert';
import 'dart:io';

import 'song_provider.dart';

/// How long recordings are kept, counted from the download.
enum Retention {
  song(Duration.zero), // until the song is left
  day(Duration(days: 1)),
  week(Duration(days: 7)),
  month(Duration(days: 30));

  const Retention(this.time);
  final Duration time;
}

/// What the recordings take up. [next] is when the first of them is deleted.
typedef StorageUse = ({int count, int bytes, DateTime? next});

class _Record {
  _Record({required this.title, required this.downloaded, this.provider, this.sourceId, this.link, this.songs = const {}, this.going = false});

  static _Record? read(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['downloaded']}');
    if (at == null) return null;
    String? text(String key) => json[key] is String ? json[key] as String : null;
    return _Record(
      title: text('title') ?? '',
      downloaded: at,
      provider: text('provider'),
      sourceId: text('source'),
      link: text('link'),
      songs: {if (json['songs'] case final List songs) for (final song in songs) '$song'},
      going: json['going'] == true,
    );
  }

  final String title;
  DateTime downloaded;
  final String? provider, sourceId, link; // null for a file of the user's
  Set<String> songs; // Shazam's ids of the songs it was used for
  bool going; // being deleted

  Map<String, Object?> toJson() => {
        'title': title,
        'downloaded': downloaded.toUtc().toIso8601String(),
        'provider': ?provider,
        'source': ?sourceId,
        'link': ?link,
        if (songs.isNotEmpty) 'songs': [...songs],
        if (going) 'going': true,
      };
}

class RecordingStore {
  RecordingStore(this.folder, {DateTime Function()? now}) : _now = now ?? DateTime.now {
    try {
      final json = jsonDecode(_file.readAsStringSync()) as Map;
      json.forEach((id, value) {
        final record = _Record.read(value);
        if (record != null) _records['$id'] = record;
      });
    } catch (_) {
      // Nothing recorded yet, or not readable: sweep() clears what has no record.
    }
  }

  final String folder;
  final DateTime Function() _now;
  final Map<String, _Record> _records = {};

  File get _file => File('$folder/recordings.json');

  void _save() {
    _file.parent.createSync(recursive: true);
    final next = File('${_file.path}.new')..writeAsStringSync(jsonEncode(_records)); // never half a file
    next.renameSync(_file.path);
  }

  bool has(String id) => _records.containsKey(id);

  /// Puts a recording on record, downloaded now.
  void add(String id, {required String title, String? provider, SongSource? source}) {
    _records[id] = _Record(
      title: title,
      downloaded: _now(),
      provider: provider,
      sourceId: source?.id,
      link: source?.link?.toString(),
      songs: _records[id]?.songs ?? {},
    );
    _save();
  }

  /// Notes that the song Shazam calls [key] was played with recording [id].
  void use(String key, String id) {
    final record = _records[id];
    if (record == null) return;
    for (final other in _records.values) {
      other.songs = {...other.songs}..remove(key);
    }
    record.songs.add(key);
    _save();
  }

  /// Forgets which recording the song Shazam calls [key] was played with.
  void forget(String key) {
    for (final record in _records.values) {
      record.songs = {...record.songs}..remove(key);
    }
    _save();
  }

  /// (provider id, recording) used last time for the song Shazam calls [key]; null when new.
  (String, SongSource)? usedFor(String key) {
    for (final record in _records.values) {
      final _Record(:provider, :sourceId, :link) = record;
      if (record.going || !record.songs.contains(key) || provider == null || sourceId == null) continue;
      return (provider, SongSource(id: sourceId, title: record.title, link: link == null ? null : Uri.tryParse(link)));
    }
    return null;
  }

  // ---------------------------------------------------------------------- files

  /// Every file of every recording, with the id it belongs to.
  Iterable<(String, File)> _files() sync* {
    List<FileSystemEntity> inside(String path) {
      try {
        return Directory(path).listSync();
      } catch (_) {
        return const []; // not there yet
      }
    }

    final folders = ['$folder/audio', '$folder/timeline', for (final sheets in inside('$folder/sheets').whereType<Directory>()) sheets.path];
    for (final path in folders) {
      for (final file in inside(path).whereType<File>()) {
        final name = file.uri.pathSegments.last, dot = name.lastIndexOf('.');
        yield (dot < 0 ? name : name.substring(0, dot), file);
      }
    }
  }

  /// The audio of a recording.
  String? audioOf(String id) {
    for (final (name, file) in _files()) {
      if (name == id && file.parent.path == '$folder/audio') return file.path;
    }
    return null;
  }

  static bool _delete(File file) {
    try {
      file.deleteSync();
      return true;
    } catch (_) {
      return !file.existsSync();
    }
  }

  // ------------------------------------------------------------------- deleting

  /// Deletes [ids] with all that belongs to them. Gives those that are gone.
  Set<String> _remove(Set<String> ids) {
    if (ids.isEmpty) return const {};
    for (final id in ids) {
      _records[id]?.going = true;
    }
    _save();
    final stuck = <String>{};
    for (final (id, file) in _files()) {
      if (ids.contains(id) && !_delete(file)) stuck.add(id);
    }
    final gone = ids.difference(stuck);
    _records.removeWhere((id, _) => gone.contains(id));
    _save();
    return gone;
  }

  /// Deletes [ids] with all that belongs to them, such as an upload that turned out to be
  /// another version of the song. Gives those that are gone.
  Set<String> remove(Set<String> ids) => _remove(ids);

  /// Deletes what is older than [retention], what an earlier delete did not finish, and what
  /// has lost its audio, but nothing in [keep]. Gives the ids that are gone.
  Set<String> tidy(Retention retention, {Set<String> keep = const {}}) {
    final now = _now();
    var moved = false;
    for (final record in _records.values) {
      if (record.downloaded.isAfter(now)) {
        record.downloaded = now; // the phone's clock was wrong at one of the two times
        moved = true;
      }
    }
    if (moved) _save();
    final sounding = {for (final (id, file) in _files()) if (file.parent.path == '$folder/audio') id};
    return _remove({
      for (final MapEntry(key: id, value: record) in _records.entries)
        if (!keep.contains(id) && (record.going || !sounding.contains(id) || now.difference(record.downloaded) >= retention.time)) id,
    });
  }

  /// Deletes everything but [keep]. Gives the ids that are gone.
  Set<String> clear({Set<String> keep = const {}}) => _remove(_records.keys.toSet().difference(keep));

  /// Deletes files without a record, such as those of older versions. Only before the first song.
  void sweep() {
    for (final (id, file) in _files()) {
      if (!has(id)) _delete(file);
    }
    _delete(File('$folder/songs.json'));
  }

  StorageUse usage(Retention retention) {
    var bytes = 0;
    for (final (id, file) in _files()) {
      if (has(id)) bytes += file.lengthSync();
    }
    final first = _records.values.fold<DateTime?>(
        null, (first, record) => first == null || record.downloaded.isBefore(first) ? record.downloaded : first);
    return (count: _records.length, bytes: bytes, next: first?.add(retention.time));
  }
}
