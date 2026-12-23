import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:jazam/core/song_provider.dart';
import 'package:jazam/core/youtube.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' show YoutubeExplode, YoutubeHttpClient;

void main() {
  test('video ids are found in the usual URL shapes', () {
    expect(videoId('https://youtu.be/hwZNL7QVJjE'), 'hwZNL7QVJjE');
    expect(videoId('https://www.youtube.com/watch?v=hwZNL7QVJjE&t=3'), 'hwZNL7QVJjE');
    expect(videoId('https://www.youtube.com/watch?t=3&v=hwZNL7QVJjE'), 'hwZNL7QVJjE');
    expect(videoId('hwZNL7QVJjE'), 'hwZNL7QVJjE');
    expect(videoId('Ben E. King Stand By Me audio'), isNull);
  });

  test('without a network a link fails as a lookup, not as a song without a name', () async {
    final offline = MockClient((_) async => throw const SocketException('no network'));
    final provider = YoutubeProvider(client: YoutubeExplode(httpClient: YoutubeHttpClient(offline)));
    addTearDown(provider.close);
    await expectLater(
        provider.find(SongRequest(link: Uri.parse('https://youtu.be/hwZNL7QVJjE'))), throwsA(isA<YoutubeError>()));
  });

  test('accepts links to a video, and nothing else', () {
    final provider = YoutubeProvider();
    addTearDown(provider.close);
    bool accepts(String link) => provider.accepts(Uri.parse(link));
    expect(accepts('https://youtu.be/hwZNL7QVJjE'), isTrue);
    expect(accepts('https://music.youtube.com/watch?v=hwZNL7QVJjE'), isTrue);
    expect(accepts('https://m.youtube.com/shorts/hwZNL7QVJjE'), isTrue);
    expect(accepts('https://www.youtube.com/playlist?list=PL1234567890a'), isFalse);
    expect(accepts('https://example.com/watch?v=hwZNL7QVJjE'), isFalse);
    expect(accepts('https://notyoutube.com/watch?v=hwZNL7QVJjE'), isFalse);
    expect(accepts('hwZNL7QVJjE'), isFalse);
  });
}
