import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/youtube.dart';

void main() {
  test('video ids are found in the usual URL shapes', () {
    expect(videoId('https://youtu.be/hwZNL7QVJjE'), 'hwZNL7QVJjE');
    expect(videoId('https://www.youtube.com/watch?v=hwZNL7QVJjE&t=3'), 'hwZNL7QVJjE');
    expect(videoId('https://www.youtube.com/watch?t=3&v=hwZNL7QVJjE'), 'hwZNL7QVJjE');
    expect(videoId('hwZNL7QVJjE'), 'hwZNL7QVJjE');
    expect(videoId('Ben E. King Stand By Me audio'), isNull);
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
