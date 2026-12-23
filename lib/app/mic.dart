import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

import '../core/capture.dart';

class MicError implements Exception {
  MicError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The device microphone, feeding a [MicCapture]: 16 kHz mono, with the system's gain control,
/// noise suppression and echo cancelling switched off (they wreck music).
class Microphone {
  Microphone({this.sampleRate = 16000});

  final int sampleRate;
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _subscription;
  int _carry = -1; // first byte of a sample split across two blocks

  Future<MicCapture> start() async {
    await stop();
    if (!await _recorder.hasPermission()) throw MicError('The microphone permission was not granted.');
    final capture = MicCapture(sampleRate: sampleRate);
    final stream = await _recorder.startStream(RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: sampleRate,
      numChannels: 1,
      autoGain: false,
      echoCancel: false,
      noiseSuppress: false,
      androidConfig: const AndroidRecordConfig(audioSource: AndroidAudioSource.unprocessed, manageBluetooth: false),
    ));
    _carry = -1;
    _subscription = stream.listen((bytes) => capture.add(_samples(bytes)));
    return capture;
  }

  /// Little-endian 16-bit PCM to floats in -1..1.
  Float32List _samples(Uint8List bytes) {
    var at = 0;
    final out = Float32List((bytes.length + (_carry >= 0 ? 1 : 0)) ~/ 2);
    var n = 0;
    int signed(int low, int high) {
      final value = low | (high << 8);
      return value >= 0x8000 ? value - 0x10000 : value;
    }

    if (_carry >= 0 && bytes.isNotEmpty) {
      out[n++] = signed(_carry, bytes[0]) / 32768.0;
      _carry = -1;
      at = 1;
    }
    for (; at + 1 < bytes.length; at += 2) {
      out[n++] = signed(bytes[at], bytes[at + 1]) / 32768.0;
    }
    if (at < bytes.length) _carry = bytes[at];
    return out;
  }

  Future<void> stop() async {
    final subscription = _subscription;
    _subscription = null;
    if (subscription == null) return;
    await subscription.cancel();
    await _recorder.stop();
  }

  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
  }
}
