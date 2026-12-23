// Made-up providers, and the recording and sheet they give.
import 'dart:io';
import 'dart:typed_data';

import 'package:jazam/app/mic.dart';
import 'package:jazam/core/capture.dart';
import 'package:jazam/core/chord_provider.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/song_provider.dart';
import 'package:jazam/core/wav.dart';

import 'fingerprint_test.dart' show melody;

final Uint8List recording = encodeWavMono16(toPcm16(melody(12, 4, 22050)), 22050);

class FakeSongs implements SongProvider {
  FakeSongs(this.id, this.ids, {this.unavailable = const {}, this.searchError, this.onChunk});

  @override
  final String id;
  final List<String> ids; // what a search finds, best first
  final Set<String> unavailable;
  final Object? searchError;
  final void Function()? onChunk;
  final List<String> calls = [];

  @override
  String get name => 'Fake $id';

  @override
  bool accepts(Uri link) => link.host == '$id.example';

  @override
  Future<SongSource?> find(SongRequest request) async {
    final link = request.link;
    calls.add(link == null ? 'search' : 'link $link');
    if (link != null) return SongSource(id: link.pathSegments.last, title: 'Linked - Song', link: link);
    if (searchError != null) throw searchError!;
    final found = ids.where((id) => !request.skip.contains(id)).firstOrNull;
    return found == null ? null : SongSource(id: found, title: 'Title of $found');
  }

  @override
  Future<String> download(SongSource source, String folder,
      {void Function(int received, int total)? onProgress, bool Function()? cancelled}) async {
    calls.add('download ${source.id}');
    if (unavailable.contains(source.id)) throw SongUnavailable('${source.id} is gone');
    final file = File('$folder/whatever.m4a')..writeAsBytesSync(recording.sublist(0, 1000));
    onProgress?.call(1000, recording.length);
    onChunk?.call();
    if (cancelled?.call() ?? false) throw const SongUnavailable('stopped');
    file.writeAsBytesSync(recording);
    return file.path;
  }

  @override
  void close() {}
}

class FakeChords implements ChordProvider {
  FakeChords(this.answer, {this.id = 'fake-chords'});

  Future<Sheet?> Function(SheetRequest request) answer;
  final List<SheetRequest> requests = [];

  @override
  final String id;
  @override
  String get name => 'Fake chords';
  @override
  String get description => 'For tests.';
  @override
  String? get notice => null;
  @override
  bool accepts(Uri link) => link.host == 'chords.example';
  @override
  Future<Sheet?> find(SheetRequest request) {
    requests.add(request);
    return answer(request);
  }
}

final sheet = Sheet.fromSections([
  ('Verse', [
    ['C', 'G', 'Am', 'F'],
  ]),
], credit: 'by hand');

/// A microphone that is never there.
class NoMicrophone implements Microphone {
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A microphone in a silent room.
class SilentMicrophone extends NoMicrophone {
  @override
  Future<MicCapture> start() async => MicCapture();
}
