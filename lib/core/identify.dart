/// Identify the song playing in the room with Shazam.
///
/// Port of the PoC's livechords/identify.py. Runs until the first match and is never called
/// again: after that, sync is local. Only the signature computed here leaves the device, not
/// the audio.
library;

import 'dart:async';

import 'capture.dart';
import 'dsp/resample.dart';
import 'shazam.dart';
import 'wav.dart';

const schedule = [5.0, 8.0, 12.0]; // seconds of audio sent on the first attempts; short ones often suffice
const maxWindow = 12.0;
const retryEvery = 6.0; // after the schedule: a fresh 12 s window this often
const maxAttempts = 10;
const lookupTimeout = Duration(seconds: 8); // fresh audio is worth more than waiting on a busy server
const quietDb = -60.0; // below this the room is silent and Shazam is not asked

class SongMatch {
  SongMatch({
    required this.title,
    required this.artist,
    required this.key,
    required this.offset,
    required this.at,
    required this.timeSkew,
    required this.window,
    required this.attempts,
    this.link,
    this.lookupMs = 0,
  });

  final String title;
  final String artist;
  final String key; // Shazam's track id
  final double offset; // song position at the first sample of the window, seconds
  final double at; // clock time that sample was captured
  final double timeSkew; // how much faster (+) or slower the room plays than Shazam's copy
  final double window; // seconds of audio it took
  final int attempts;
  final Uri? link; // a recording of the song Shazam lists; only a hint
  final int lookupMs; // how long the successful lookup took

  double position(double now) => offset + (now - at);
}

/// Listen through [capture] until Shazam names the song. Null after [attempts] tries, or when
/// [cancelled] turns true.
Future<SongMatch?> identify(
  MicCapture capture, {
  void Function(String status)? onStatus,
  int attempts = maxAttempts,
  bool wantLink = true,
  ShazamClient? client,
  bool Function()? cancelled,
}) async {
  final status = onStatus ?? (_) {};
  final shazam = client ?? ShazamClient();
  final start = capture.totalFrames;
  final sr = capture.sampleRate;
  try {
    for (var attempt = 1; attempt <= attempts; attempt++) {
      final scheduled = attempt <= schedule.length;
      final window = scheduled ? schedule[attempt - 1] : maxWindow;
      final readyAfter = scheduled ? window : maxWindow + retryEvery * (attempt - schedule.length);
      while (capture.totalFrames - start < readyAfter * sr) {
        if (cancelled?.call() ?? false) return null;
        status('Listening (${((capture.totalFrames - start) / sr).toStringAsFixed(0)} s)');
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }

      final (samples, first) = capture.readLast(window);
      if (capture.levelDb(window) < quietDb) {
        status('Waiting for sound');
        continue;
      }
      status('Asking Shazam (${window.toStringAsFixed(0)} s of audio)');
      final clock = Stopwatch()..start();
      final ShazamTrack? track;
      try {
        final pcm = toPcm16(sr == shazamSampleRate ? samples : resampleTo(samples, sr, shazamSampleRate));
        track = await shazam.recognize(pcm).timeout(lookupTimeout);
      } on TimeoutException {
        status('Shazam is slow, trying again');
        continue;
      } catch (error) {
        // network trouble or an answer that cannot be read: try again
        status('Shazam lookup failed: $error');
        continue;
      }
      if (track == null) continue;
      final lookupMs = clock.elapsedMilliseconds;
      return SongMatch(
        title: track.title,
        artist: track.artist,
        key: track.key,
        offset: track.offset,
        at: capture.frameTime(first),
        timeSkew: track.timeSkew,
        window: window,
        attempts: attempt,
        link: wantLink ? await shazam.link(track) : null,
        lookupMs: lookupMs,
      );
    }
    return null;
  } finally {
    if (client == null) shazam.close();
  }
}
