/// Keep a running estimate of where the live song is.
///
/// Port of the PoC's livechords/tracker.py. The tracker holds one anchor: "the song was at
/// position P at clock time T". Between observations the position simply runs on the clock,
/// since a song plays at constant speed. Observations come from fingerprint matches of recent
/// mic audio ([SyncLoop]); the first anchor can also come from Shazam's offset, and the user
/// can set one by hand.
library;

import 'dart:async';
import 'dart:typed_data';

import 'capture.dart';
import 'fingerprint.dart';
import 'identify.dart' show quietDb;

const slewWindow = 0.25; // an observation this close to the prediction just corrects it
const slewRate = 0.5; // share of that error taken up per observation
const confirmWindow = 0.25; // two observations agree when they put the song on the same timeline this closely
const lostAfter = 15.0; // seconds without an agreeing observation before the lock counts as lost

class SyncTracker {
  SyncTracker({Clock? clock}) : _clock = clock ?? monotonicClock;

  final Clock _clock;
  (double, double)? _anchor; // (song position, clock time)
  (double, double)? _pending; // a far-off observation awaiting a second
  double? _lastHeard; // clock time; only the song itself sets it, never the user
  String? source; // where the current anchor came from
  double lastError = 0.0; // prediction error of the latest agreeing observation, seconds
  int observations = 0;
  int jumps = 0;

  /// Song position at clock time [now] (default: this instant); null before the first anchor.
  double? position([double? now]) {
    final anchor = _anchor;
    if (anchor == null) return null;
    return anchor.$1 + ((now ?? _clock()) - anchor.$2);
  }

  /// Seconds since the song was last heard where the display has it; null before the first time.
  double? get sinceHeard {
    final heard = _lastHeard;
    return heard == null ? null : _clock() - heard;
  }

  bool get locked => (sinceHeard ?? double.infinity) <= lostAfter;

  /// Declare the position outright (Shazam's offset, or the user re-syncing by hand). Only when
  /// the song was heard to be there, at [heardAt], does it count towards the lock.
  void setAnchor(double position, {double? at, String source = 'manual', double? heardAt}) {
    final when = at ?? _clock();
    _anchor = (position, when);
    _pending = null;
    if (heardAt != null) _lastHeard = heardAt;
    this.source = source;
  }

  /// Take a measured (position, clock time). [heardAt] is the end of the audio it was measured on.
  /// Returns what happened: locked, slewed, pending, jumped.
  String observe(double position, double at, {double? heardAt}) {
    observations++;
    final heard = heardAt ?? at;
    final anchor = _anchor;
    if (anchor == null) {
      _anchor = (position, at);
      _lastHeard = heard;
      source = 'local';
      return 'locked';
    }

    final predicted = anchor.$1 + (at - anchor.$2);
    final error = position - predicted;
    if (error.abs() <= slewWindow) {
      _anchor = (predicted + slewRate * error, at);
      _pending = null;
      _lastHeard = heard;
      source = 'local';
      lastError = error;
      return 'slewed';
    }

    // Far from where we thought: the source was paused or seeked, or this match is wrong.
    // Believe it once a second observation lands on the same new timeline.
    final pending = _pending;
    if (pending != null) {
      final drift = (position - pending.$1) - (at - pending.$2);
      if (drift.abs() <= confirmWindow) {
        _anchor = (position, at);
        _pending = null;
        _lastHeard = heard;
        source = 'local';
        lastError = error;
        jumps++;
        return 'jumped';
      }
    }
    _pending = (position, at);
    return 'pending';
  }

  /// A match attempt found nothing: a pending jump needs two observations in a row.
  void miss() => _pending = null;
}

/// What the display asks of a player, answered from a [SyncTracker].
class LivePlayer {
  LivePlayer(this.tracker, this.duration);

  final SyncTracker tracker;
  final double duration;
  double latencyOffset = 0.0; // shift the display against the sound

  double _clamp(double seconds) => seconds < 0 ? 0.0 : (seconds > duration ? duration : seconds);

  double get position => _clamp((tracker.position() ?? 0.0) - latencyOffset);

  bool get playing => tracker.locked;

  /// Whether the position means anything: not before the song was heard or placed by hand.
  bool get known => tracker.position() != null;

  /// Manual sync: the song is at this position now.
  void seek(double seconds) => tracker.setAnchor(_clamp(seconds) + latencyOffset, source: 'manual');

  void restart() => seek(0.0);
}

/// Whether the room plays what [index] holds, by the last [clips] clips of [window] seconds from
/// the microphone. Null when there is too little sound to tell.
///
/// A recording is checked with this before it is used: a search can bring a live take or a
/// cover of the song, and those never match.
bool? roomHas(MicCapture capture, Locator index, {int clips = 3, double window = 8.0}) {
  final (samples, _) = capture.readLast(clips * window);
  final rate = capture.sampleRate, size = (window * rate).toInt();
  if (samples.length < size ~/ 2 || capture.levelDb(clips * window) < quietDb) return null;
  // The newest clip first: it is the most likely to be the song.
  for (var end = samples.length; end >= size ~/ 2; end -= size) {
    final start = end > size ? end - size : 0;
    final match = index.locate(Float32List.sublistView(samples, start, end), rate);
    if (match != null && match.confident) return true;
  }
  return false;
}

/// Every [interval] seconds, match the last [window] seconds of mic audio and tell the tracker.
class SyncLoop {
  SyncLoop(this.capture, this.index, this.tracker, {this.interval = 2.0, this.window = 8.0});

  final MicCapture capture;
  final Locator index;
  final SyncTracker tracker;
  final double interval, window;
  Match? lastMatch;
  Match? lastHeard; // the latest match the tracker agreed with
  String lastResult = '';
  int lastStepMicros = 0; // how long the latest match took
  Timer? _timer;

  Match? _match(Float32List samples, int first) {
    final clock = Stopwatch()..start();
    final at = capture.frameTime(first);
    final match = index.locate(samples, capture.sampleRate, near: tracker.position(at));
    lastMatch = match;
    if (match != null && match.confident) {
      lastResult = tracker.observe(match.offset, at, heardAt: at + samples.length / capture.sampleRate);
      if (lastResult != 'pending') lastHeard = match;
    } else {
      tracker.miss();
      lastResult = 'no match';
    }
    lastStepMicros = clock.elapsedMicroseconds;
    return match;
  }

  Match? step() {
    if (capture.totalFrames < capture.sampleRate * window / 2) return null;
    final (samples, first) = capture.readLast(window);
    return _match(samples, first);
  }

  /// Lock on to audio already in the buffer.
  ///
  /// Two windows back to back, so a position that disagrees with the first anchor (Shazam's
  /// timeline is not always the recording's) is confirmed at once instead of a step later.
  void prime() {
    final (samples, first) = capture.readLast(2 * window);
    final half = samples.length ~/ 2;
    if (half < capture.sampleRate * window / 2) {
      step();
      return;
    }
    _match(Float32List.sublistView(samples, 0, half), first);
    _match(Float32List.sublistView(samples, half), first + half);
  }

  void start() {
    _timer ??= Timer.periodic(Duration(milliseconds: (interval * 1000).round()), (_) => step());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
