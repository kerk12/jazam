// The whole main loop on a device, with a recording played into the app in place of the
// microphone (the PoC's --selftest, on Android). Everything else is the real thing: Shazam and
// the providers over the device's network, the platform decoder, the analysis.
//
// main_loop_test.dart runs it for the open app. A chord provider's own test calls
// [mainLoopTest] with the provider, and is run with "flutter drive --target".
//
// The "room" is the song's own recording from 20 s in, through a small-speaker filter and with
// noise on top. It plays in real time, so where the song really is at any moment is known and
// the tracker's error can be measured.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:jazam/app/decode.dart';
import 'package:jazam/app/mic.dart';
import 'package:jazam/app/session.dart';
import 'package:jazam/core/capture.dart';
import 'package:jazam/core/chord_provider.dart';
import 'package:jazam/core/chords.dart';
import 'package:jazam/core/dsp/resample.dart';
import 'package:jazam/core/song_provider.dart';
import 'package:jazam/core/wav.dart';
import 'package:jazam/core/youtube.dart';
import 'package:jazam/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

const song = 'hwZNL7QVJjE'; // Stand By Me
const startAt = 20.0; // where in the recording the "room" starts playing
const follow = 30.0; // seconds of following that are measured

/// A microphone that hears [audio], in real time from the moment it starts.
class PlayedRecording implements Microphone {
  PlayedRecording(this.audio, {this.sampleRate = 16000});

  final Float32List audio;
  @override
  final int sampleRate;
  final Stopwatch _clock = Stopwatch();
  Timer? _timer;
  int _sent = 0;

  /// Seconds of the recording heard so far.
  double get elapsed => _clock.elapsedMicroseconds / 1e6;

  @override
  Future<MicCapture> start() async {
    await stop();
    final capture = MicCapture(sampleRate: sampleRate);
    _sent = 0;
    _clock
      ..reset()
      ..start();
    _timer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      final due = math.min((elapsed * sampleRate).floor(), audio.length);
      if (due > _sent) capture.add(Float32List.sublistView(audio, _sent, due));
      _sent = due;
    });
    return capture;
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _clock.stop();
  }

  @override
  Future<void> dispose() => stop();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What a phone hears of a small speaker: nothing below 300 Hz or above 3.4 kHz, and noise
/// [snrDb] below the music.
Float32List room(Float32List x, int sampleRate, {double snrDb = 6.0, int seed = 0}) {
  Float32List biquad(Float32List input, double hz, {required bool highPass}) {
    final w = 2 * math.pi * hz / sampleRate, cosW = math.cos(w), alpha = math.sin(w) / math.sqrt2;
    final b1 = highPass ? -(1 + cosW) : 1 - cosW, b0 = b1.abs() / 2;
    final a0 = 1 + alpha, a1 = -2 * cosW, a2 = 1 - alpha;
    final out = Float32List(input.length);
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    for (var i = 0; i < input.length; i++) {
      final v = input[i];
      final y = (b0 * v + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2) / a0;
      x2 = x1;
      x1 = v;
      y2 = y1;
      y1 = y;
      out[i] = y;
    }
    return out;
  }

  final y = biquad(biquad(x, 300, highPass: true), 3400, highPass: false);
  var power = 0.0;
  for (final v in y) {
    power += v * v;
  }
  final noise = math.sqrt(power / y.length) / math.pow(10, snrDb / 20);
  final random = math.Random(seed);
  for (var i = 0; i < y.length; i++) {
    // The sum of twelve uniform numbers is close enough to Gaussian noise of unit power.
    var g = -6.0;
    for (var k = 0; k < 12; k++) {
      g += random.nextDouble();
    }
    y[i] += noise * g;
  }
  return y;
}

Float32List _roomJob(String wavPath) {
  final audio = decodeWavMono(File(wavPath).readAsBytesSync());
  final from = (startAt * audio.sampleRate).toInt();
  final cut = Float32List.sublistView(audio.samples, from);
  return room(resampleTo(cut, audio.sampleRate, 16000), 16000);
}

/// [expectSheet]: whether the chords must come from a provider's sheet or from the recording.
void mainLoopTest({List<ChordProvider> chordProviders = const [], required bool expectSheet}) {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('hears a song, names it, fetches and analyses it, and follows it', (tester) async {
    final cache = await getApplicationCacheDirectory();
    // A fresh start: nothing from an earlier run may make this one look faster.
    for (final name in ['jazam', 'jazam_room']) {
      final dir = Directory('${cache.path}/$name');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }

    // The "speaker": the song itself, fetched apart from the app's own cache.
    final youtube = YoutubeProvider();
    final roomDir = await Directory('${cache.path}/jazam_room').create();
    final played = await youtube.download(const SongSource(id: song, title: 'Stand By Me'), roomDir.path);
    youtube.close();
    final wav = '${cache.path}/jazam_room/$song.wav';
    await decodeToWav(played, wav);
    final audio = await compute(_roomJob, wav);
    File(wav).deleteSync();
    final mic = PlayedRecording(audio);

    final memoryBefore = ProcessInfo.maxRss; // what making the "room" audio took is not the app's
    final session = Session(microphone: mic, chordProviders: chordProviders, songProviders: [YoutubeProvider()]);
    await tester.pumpWidget(JazamApp(session: session));
    await tester.tap(find.text('Listen'));

    final watch = Stopwatch()..start();
    while (session.phase != Phase.live && session.failure == null && watch.elapsed < const Duration(minutes: 4)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(session.failure, isNull);
    expect(session.phase, Phase.live, reason: 'still "${session.status}" after ${watch.elapsed}');
    expect(session.match!.title.toLowerCase(), contains('stand by me'));
    final prepared = session.song!;
    final sameRecording = prepared.track.id == 'youtube-$song'; // else the truth below is another recording's

    // Follow it: the tracker's position against where the played recording really is.
    final errors = <double>[];
    var agree = 0, shown = 0, lockedAfter = -1.0;
    final live = session.live!;
    final following = Stopwatch()..start();
    while (following.elapsedMilliseconds < follow * 1000) {
      await tester.pump(const Duration(milliseconds: 100));
      final truth = startAt + mic.elapsed;
      final position = session.tracker!.position();
      if (position == null || !session.tracker!.locked) continue;
      if (lockedAfter < 0) lockedAfter = following.elapsedMilliseconds / 1000;
      errors.add((position - truth).abs());
      final expected = live.segments[live.segmentAt(truth)].label;
      final onScreen = tester.widget<Text>(find.byKey(const Key('current-chord'))).data;
      shown++;
      if (onScreen == (expected == noChord ? 'N.C.' : expected)) agree++;
    }
    errors.sort();
    double percentile(double p) => errors.isEmpty ? double.nan : errors[((errors.length - 1) * p).round()];
    final summary = <String, Object?>{
      'mode': kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug'),
      'device': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'log': session.log,
      'chords_from_sheet': prepared.chords.fromSheet,
      'recording': prepared.track.id,
      'locked_after_s': lockedAfter,
      'sync': session.syncText,
      'error_ms_median': (percentile(0.5) * 1000).round(),
      'error_ms_p95': (percentile(0.95) * 1000).round(),
      'error_ms_worst': (percentile(1.0) * 1000).round(),
      'right_chord_on_screen': '$agree of $shown looks',
      'tracker': '${session.tracker!.observations} matches, ${session.tracker!.jumps} jumps',
      'peak_memory_mb': ProcessInfo.maxRss ~/ (1024 * 1024),
      'peak_memory_before_listen_mb': memoryBefore ~/ (1024 * 1024),
      'memory_now_mb': ProcessInfo.currentRss ~/ (1024 * 1024),
    };
    binding.reportData = summary;
    for (final entry in summary.entries) {
      debugPrint('[jazam-test] ${entry.key}: ${entry.value}');
    }

    expect(lockedAfter, inInclusiveRange(0, 10), reason: 'no lock within 10 s');
    if (sameRecording) {
      expect(percentile(0.95), lessThan(0.1), reason: "the PoC's pass mark: 95% of the time within 100 ms");
      expect(agree / shown, greaterThan(0.9));
    }
    expect(prepared.chords.fromSheet, expectSheet, reason: prepared.chords.message);

    // Other settings change the chords under the song, not where it is.
    Future<void> keepsPlace(Future<void> Function() change) async {
      final player = session.live!.player;
      final before = player.position, clock = Stopwatch()..start();
      await change();
      await tester.pump(const Duration(milliseconds: 100));
      expect(session.live!.player, same(player));
      expect(player.position - before, closeTo(clock.elapsedMilliseconds / 1000, 0.3));
    }

    await keepsPlace(() => session.useBeatsPerBar(3));
    expect(session.live!.beatsPerBar, 3);
    if (chordProviders.isNotEmpty) {
      await keepsPlace(() => session.useSource(recordingSource));
      expect(session.song!.chords.fromSheet, isFalse);
      await keepsPlace(() => session.useSource(chordProviders.first.id));
      expect(session.song!.chords.fromSheet, expectSheet);
    }

    // The same recording from its link: nothing is known about the position until it is heard.
    session.start((artist: '', title: '', link: Uri.parse('https://youtu.be/$song'), file: null, sheetLink: null)).ignore();
    watch.reset();
    while (session.phase != Phase.live && session.failure == null && watch.elapsed < const Duration(minutes: 4)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(session.failure, isNull);
    expect(session.live!.state.known, isFalse);
    debugPrint('[jazam-test] from a link: "${session.song!.artist}" / "${session.song!.title}"');
    following.reset();
    final linked = <double>[];
    while (following.elapsedMilliseconds < 25000) {
      await tester.pump(const Duration(milliseconds: 100));
      if (!session.tracker!.locked) continue;
      if (linked.isEmpty) debugPrint('[jazam-test] locked on after ${following.elapsedMilliseconds} ms');
      linked.add((session.tracker!.position()! - startAt - mic.elapsed).abs());
    }
    linked.sort();
    expect(linked, isNotEmpty, reason: 'never locked on');
    debugPrint('[jazam-test] error from a link, p95: ${(1000 * linked[((linked.length - 1) * 0.95).round()]).round()} ms');
    expect(linked[((linked.length - 1) * 0.95).round()], lessThan(0.1));

    await session.stop();
    debugPrint('[jazam-test] saved: ${session.storage}');
    expect(session.storage.count, greaterThan(0));
    session.deleteRecordings();
    expect((session.storage.count, session.storage.bytes), (0, 0));
    expect(Directory('${cache.path}/jazam/audio').listSync(), isEmpty);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
