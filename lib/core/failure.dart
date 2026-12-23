/// Why a run ended without chords: one case per screen.
library;

import 'identify.dart';
import 'pipeline.dart';
import 'song_provider.dart';

enum Trouble {
  microphone, // not allowed to use it
  noMatch, // the song has no name
  recording, // named, but its recording cannot be had
  offline, // nobody could be reached
  audio, // the recording cannot be read
  other,
}

/// The microphone cannot be used. [denied] when it is the permission that is missing.
class MicError implements Exception {
  const MicError(this.message, {this.denied = false});
  final String message;
  final bool denied;
  @override
  String toString() => message;
}

class Failure {
  const Failure(this.trouble, {this.message = '', this.seconds = 0, this.silent = false, this.another = false});

  /// For what a run threw.
  factory Failure.of(Object problem) => switch (problem) {
        MicError(denied: true) => const Failure(Trouble.microphone),
        MicError(:final message) => Failure(Trouble.other, message: message),
        SongNotFound(:final message) => Failure(Trouble.recording, message: message),
        SongUnavailable(:final message) => Failure(Trouble.recording, message: message, another: true),
        LookupFailed(:final who) => Failure(Trouble.offline, message: who),
        UnreadableAudio() => const Failure(Trouble.audio),
        _ => const Failure(Trouble.other),
      };

  /// For a song that got no name after [seconds], from everything that happened on the way.
  factory Failure.notNamed(Set<Hearing> seen, int seconds) {
    if (!seen.contains(Hearing.noMatch) && (seen.contains(Hearing.failed) || seen.contains(Hearing.slow))) {
      return const Failure(Trouble.offline, message: 'Shazam');
    }
    return Failure(Trouble.noMatch, seconds: seconds, silent: !seen.contains(Hearing.noMatch) && seen.contains(Hearing.quiet));
  }

  final Trouble trouble;
  final String message; // for the user: what exactly went wrong, or who could not be reached
  final int seconds; // how long the app listened
  final bool silent; // and heard nothing at all
  final bool another; // another recording of the song may work

  @override
  String toString() => '${trouble.name}${message.isEmpty ? '' : ': $message'}';
}
