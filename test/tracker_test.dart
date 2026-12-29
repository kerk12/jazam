// Port of the PoC's tests/test_tracker.py: the tracker, the capture buffer and the sync loop.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jazam/core/capture.dart';
import 'package:jazam/core/fingerprint.dart';
import 'package:jazam/core/tracker.dart';

import 'fingerprint_test.dart' show melody;

class FakeClock {
  FakeClock([this.now = 100.0]);
  double now;
  double call() => now;
}

/// Deliver blocks of a ramp signal; jitter[i] delays block i.
void feed(MicCapture capture, FakeClock clock, int blocks, {int sr = 1000, int block = 100, List<double> jitter = const []}) {
  final start = capture.totalFrames;
  for (var i = 0; i < blocks; i++) {
    clock.now += block / sr;
    final late = i < jitter.length ? jitter[i] : 0.0;
    clock.now += late;
    capture.add(Float32List.fromList([for (var n = start + i * block; n < start + (i + 1) * block; n++) n.toDouble()]));
    clock.now -= late;
  }
}

class FixedLocator implements Locator {
  @override
  Match? locate(Float32List samples, int sampleRate, {double? near}) => Match(12.0, 50, 0, 50);
}

void main() {
  test('runs on the clock after first observation', () {
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    expect(tracker.position(), isNull);
    expect(tracker.locked, isFalse);
    expect(tracker.observe(30.0, 99.0), 'locked'); // the song was at 30 s one second ago
    expect(tracker.position(), closeTo(31.0, 1e-9));
    clock.now += 2.5;
    expect(tracker.position(), closeTo(33.5, 1e-9));
    expect(tracker.locked, isTrue);
    expect(tracker.source, 'local');
  });

  test('small errors are slewed', () {
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    tracker.observe(30.0, 100.0);
    clock.now = 102.0;
    expect(tracker.observe(32.1, 102.0), 'slewed'); // prediction 32.0, measured 32.1
    expect(tracker.position(), closeTo(32.05, 1e-9));
    expect(tracker.lastError, closeTo(0.1, 1e-9));
  });

  test('a jump needs two observations that agree', () {
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    tracker.observe(30.0, 100.0);
    clock.now = 102.0;
    expect(tracker.observe(80.0, 102.0), 'pending'); // the source was seeked, or a bad match
    expect(tracker.position(), closeTo(32.0, 1e-9));
    clock.now = 104.0;
    expect(tracker.observe(82.05, 104.0), 'jumped');
    expect(tracker.position(), closeTo(82.05, 1e-9));
    expect(tracker.jumps, 1);
  });

  test('stray matches do not move the position', () {
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    tracker.observe(30.0, 100.0);
    expect(tracker.observe(80.0, 102.0), 'pending');
    expect(tracker.observe(140.0, 104.0), 'pending'); // disagrees with the first stray
    tracker.miss();
    expect(tracker.observe(142.0, 106.0), 'pending'); // the miss cleared the pending one
    clock.now = 106.0;
    expect(tracker.position(), closeTo(36.0, 1e-9));
  });

  test('lock is lost but position keeps running', () {
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    tracker.observe(10.0, 100.0);
    clock.now = 100.0 + lostAfter + 1;
    expect(tracker.locked, isFalse);
    expect(tracker.position(), closeTo(10.0 + lostAfter + 1, 1e-9));
  });

  test('shazam anchor then local takes over', () {
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    tracker.setAnchor(42.0, at: 95.0, source: 'shazam', heardAt: 98.0);
    expect(tracker.locked, isTrue);
    expect(tracker.position(), closeTo(47.0, 1e-9));
    expect(tracker.observe(47.1, 100.0), 'slewed');
    expect(tracker.source, 'local');
  });

  test('only the song itself counts as heard', () {
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    tracker.setAnchor(10.0); // by hand, before any match
    expect(tracker.position(), 10.0);
    expect((tracker.sinceHeard, tracker.locked), (null, false));
    tracker.observe(10.1, 100.0, heardAt: 108.0); // a window of 8 s that began at 100
    clock.now = 109.0;
    expect(tracker.sinceHeard, closeTo(1.0, 1e-9));
    clock.now = 108.0 + lostAfter;
    expect(tracker.locked, isTrue);
    clock.now += 1;
    tracker.setAnchor(50.0);
    expect(tracker.locked, isFalse);
    expect(tracker.observe(90.0, clock.now), 'pending'); // somewhere else: not believed yet
    expect(tracker.locked, isFalse);
    expect(tracker.observe(50.1, clock.now), 'slewed');
    expect(tracker.locked, isTrue);
  });

  test('live player interface', () {
    final clock = FakeClock();
    final tracker = SyncTracker(clock: clock.call);
    final player = LivePlayer(tracker, 180.0);
    expect(player.position, 0.0);
    expect(player.playing, isFalse);
    tracker.observe(170.0, 100.0);
    expect(player.playing, isTrue);
    expect(player.position, closeTo(170.0, 1e-9));
    player.latencyOffset = 0.1;
    expect(player.position, closeTo(169.9, 1e-9));
    clock.now += 60;
    expect(player.position, 180.0); // clamped at the end
    player.seek(20.0);
    expect(player.position, closeTo(20.0, 1e-9));
    expect(tracker.source, 'manual');
  });

  test('capture ring buffer and frame times', () {
    final clock = FakeClock(0.0);
    final capture = MicCapture(sampleRate: 1000, seconds: 1.0, clock: clock.call, latency: 0.05);
    feed(capture, clock, 3);
    var (data, first) = capture.readLast(0.25);
    expect(first, 50);
    expect(data.sublist(0, 3), [50.0, 51.0, 52.0]);
    expect(data.length, 250);

    feed(capture, clock, 12); // wraps the 1 s buffer
    (data, first) = capture.readLast(5.0);
    expect(data.length, 1000);
    expect(first, 500);
    expect(data, [for (var n = 500; n < 1500; n++) n.toDouble()]);

    // Frame n was captured n/sr seconds after frame 0, which was 50 ms (the latency) before t=0.
    expect(capture.frameTime(0), closeTo(-0.05, 1e-9));
    expect(capture.frameTime(1500), closeTo(1.45, 1e-9));
  });

  test('a block longer than the buffer keeps its newest part', () {
    final capture = MicCapture(sampleRate: 1000, seconds: 0.1, clock: FakeClock(0.0).call);
    capture.add(Float32List.fromList([for (var n = 0; n < 250; n++) n.toDouble()]));
    final (data, first) = capture.readLast(1.0);
    expect(first, 150);
    expect(data, [for (var n = 150; n < 250; n++) n.toDouble()]);
  });

  test('late blocks do not shift the frame clock', () {
    final clock = FakeClock(0.0);
    final capture = MicCapture(sampleRate: 1000, seconds: 1.0, clock: clock.call, latency: 0.05);
    feed(capture, clock, 5, jitter: [0.03, 0.0, 0.04, 0.02, 0.05]);
    expect(capture.frameTime(0), closeTo(-0.05, 1e-3));
  });

  test('the room is heard in its own recording, and in no other', () {
    final song = melody(60, 1), index = ReferenceIndex(song, 16000);
    MicCapture room(Float32List sound) => MicCapture()..add(sound);

    expect(roomHas(room(Float32List.sublistView(song, 20 * 16000, 44 * 16000)), index), isTrue);
    expect(roomHas(room(melody(24, 2)), index), isFalse);
    // The song has only just begun again after a pause: one clip of three is enough.
    final late = Float32List(24 * 16000)..setRange(16 * 16000, 24 * 16000, song, 30 * 16000);
    expect(roomHas(room(late), index), isTrue);
    // Nothing to go by: silence, or the microphone has only just been opened.
    expect(roomHas(room(Float32List(24 * 16000)), index), isNull);
    expect(roomHas(room(Float32List.sublistView(song, 0, 2 * 16000)), index), isNull);
    expect(roomHas(MicCapture(), index), isNull);
  });

  test('sync loop feeds the tracker', () {
    final clock = FakeClock(0.0);
    final capture = MicCapture(sampleRate: 1000, seconds: 10.0, clock: clock.call, latency: 0.05);
    final tracker = SyncTracker(clock: clock.call);
    final loop = SyncLoop(capture, FixedLocator(), tracker, window: 4.0);
    expect(loop.step(), isNull); // not enough audio yet
    feed(capture, clock, 50); // 5 s
    loop.step();
    // The 4 s window began at frame 1000, i.e. 0.95 s on the clock; the song was at 12 s then.
    expect(tracker.position(), closeTo(12.0 + (clock.now - 0.95), 1e-9));
    expect(loop.lastResult, 'locked');
    expect(tracker.sinceHeard, closeTo(0.05, 1e-9)); // the end of the window, not its start
    expect(loop.lastHeard!.strong, isTrue);
  });
}
