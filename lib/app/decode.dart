import 'package:audio_decoder/audio_decoder.dart';

/// Decode a compressed audio file with the platform's own decoder (MediaCodec on Android) to a
/// mono 16-bit WAV at the file's own sample rate. The plugin can resample too, but only by
/// linear interpolation; the analysis does its own.
Future<void> decodeToWav(String inputPath, String wavPath) async {
  await AudioDecoder.convertToWav(inputPath, wavPath, channels: 1, bitDepth: 16);
}
