import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/external.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('jazam_external'));
  tearDown(() => dir.deleteSync(recursive: true));

  void module(String name) =>
      File('${dir.path}/$name/provider.dart').createSync(recursive: true);
  String written() => File('${dir.path}/main.dart').readAsStringSync();

  test('modules are listed by folder name, before YouTube', () {
    module('b_songs');
    module('a_chords');
    Directory('${dir.path}/notes').createSync();
    Directory('${dir.path}/.git').createSync();
    final result = generate(dir);
    expect(result.modules, ['a_chords', 'b_songs']);
    expect(result.skipped, ['notes']);
    expect(written(), '''
$generatedMark
import 'package:jazam/core/youtube.dart';
import 'package:jazam/main.dart';

import 'a_chords/provider.dart' as module1;
import 'b_songs/provider.dart' as module2;

void main() => runJazam(
      chordProviders: [
        ...module1.provider.chords,
        ...module2.provider.chords,
      ],
      songProviders: [
        ...module1.provider.songs,
        ...module2.provider.songs,
        YoutubeProvider(),
      ],
    );
''');
  });

  test('a removed module is gone after the next run', () {
    module('a');
    generate(dir);
    Directory('${dir.path}/a').deleteSync(recursive: true);
    expect(generate(dir).modules, isEmpty);
    expect(written(), isNot(contains('module1')));
  });

  test('a file written by hand is not overwritten', () {
    File('${dir.path}/main.dart').writeAsStringSync('void main() {}');
    expect(() => generate(dir), throwsA(isA<ExternalError>()));
    expect(written(), 'void main() {}');
    expect(() => generate(Directory('${dir.path}/missing')), throwsA(isA<ExternalError>()));
  });
}
