// What is kept and when it goes, on a clock of the test's own.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/recordings.dart';
import 'package:jazam/core/song_provider.dart';

void main() {
  late Directory dir;
  late DateTime now;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('jazam_test');
    now = DateTime.utc(2026, 12, 1, 12);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  RecordingStore store() => RecordingStore(dir.path, now: () => now);
  File file(String path) => File('${dir.path}/$path');
  void put(String path, int bytes) => file(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List.filled(bytes, 0));

  /// A recording with all its files: 1000 bytes of audio, 200 of timeline, 30 for each of two sheets.
  void save(RecordingStore to, String id) {
    to.add(id, title: 'Title of $id', provider: 'one', source: SongSource(id: id.split('-').last, title: 'Title of $id'));
    put('audio/$id.m4a', 1000);
    put('timeline/$id.json', 200);
    put('sheets/first/$id.json', 30);
    put('sheets/second/$id.json', 30);
  }

  Set<String> left() => {
        for (final entry in dir.listSync(recursive: true).whereType<File>())
          if (!entry.path.endsWith('recordings.json')) entry.uri.pathSegments.last.split('.').first,
      };

  test('each choice keeps recordings for its time, counted from the download', () {
    const hour = Duration(hours: 1);
    for (final (retention, time) in [
      (Retention.day, const Duration(days: 1)),
      (Retention.week, const Duration(days: 7)),
      (Retention.month, const Duration(days: 30)),
    ]) {
      final start = now;
      save(store(), 'one-a');
      now = start.add(time - hour);
      final again = store()..use('song', 'one-a'); // heard again: no extension
      expect(again.tidy(retention), isEmpty, reason: '$retention');
      expect(again.usage(retention).next, start.add(time));
      now = start.add(time);
      expect(store().tidy(retention), {'one-a'}, reason: '$retention');
      expect(left(), isEmpty);
    }
    save(store(), 'one-a');
    expect(store().tidy(Retention.song, keep: {'one-a'}), isEmpty);
    expect(store().tidy(Retention.song), {'one-a'});
  });

  test('the total, and what is due next', () {
    expect(store().usage(Retention.day), (count: 0, bytes: 0, next: null));
    save(store(), 'one-a');
    final first = now;
    now = now.add(const Duration(hours: 5));
    save(store(), 'one-b');
    put('audio/stray.m4a', 9999); // not on record
    expect(store().usage(Retention.day), (count: 2, bytes: 2520, next: first.add(const Duration(days: 1))));
    now = first.add(const Duration(days: 1));
    expect(store().tidy(Retention.day), {'one-a'});
    expect(left(), {'one-b', 'stray'});
  });

  test('a delete that was interrupted is finished at the next check', () {
    save(store(), 'one-a');
    save(store(), 'one-b');
    // The app was stopped after the first file: the record says so, and is still there.
    final json = file('recordings.json').readAsStringSync();
    file('recordings.json').writeAsStringSync(json.replaceFirst('"title":"Title of one-a"', '"title":"Title of one-a","going":true'));
    file('audio/one-a.m4a').deleteSync();
    final next = store();
    expect(next.usedFor('song'), isNull);
    expect(next.tidy(Retention.month), {'one-a'});
    expect(left(), {'one-b'});
  });

  test('a record whose audio is gone goes too, unless it is on its way in', () {
    store().add('one-a', title: 'a');
    expect(store().tidy(Retention.day, keep: {'one-a'}), isEmpty);
    expect(store().tidy(Retention.day), {'one-a'});
  });

  test('deleting all leaves what is in use', () {
    save(store(), 'one-a');
    save(store(), 'one-b');
    expect(store().clear(keep: {'one-b'}), {'one-a'});
    expect(left(), {'one-b'});
  });

  test('files of older versions are swept', () {
    save(store(), 'one-a');
    put('audio/youtube-old.m4a', 10);
    put('timeline/youtube-old.json', 10);
    put('sheets/first/youtube-old.json', 10);
    put('songs.json', 10);
    store().sweep();
    expect(left(), {'one-a'});
    file('recordings.json').writeAsStringSync('not json');
    store().sweep();
    expect(left(), isEmpty);
  });

  test('remembers which recording a song had', () {
    save(store(), 'one-a');
    save(store(), 'one-b');
    store()
      ..use('song', 'one-a')
      ..use('song', 'one-b')
      ..use('song', 'one-c'); // not on record
    final (provider, source) = store().usedFor('song')!;
    expect((provider, source.id, source.title), ('one', 'b', 'Title of one-b'));
    expect(store().usedFor('other'), isNull);
  });

  test('a song can be forgotten, and a recording removed with all it has', () {
    save(store(), 'one-a');
    save(store(), 'one-b');
    store()
      ..use('song', 'one-a')
      ..use('other', 'one-a')
      ..forget('song');
    expect((store().usedFor('song'), store().usedFor('other')!.$2.id), (null, 'a'));
    expect(store().remove({'one-a', 'one-z'}), {'one-a', 'one-z'});
    expect(left(), {'one-b'});
    expect((store().has('one-a'), store().usedFor('other')), (false, null));
  });

  test('a clock that was wrong does not keep a recording forever', () {
    now = DateTime.utc(2030);
    save(store(), 'one-a');
    now = DateTime.utc(2026, 12, 1);
    expect(store().tidy(Retention.day), isEmpty);
    now = now.add(const Duration(days: 1));
    expect(store().tidy(Retention.day), {'one-a'});
  });
}
