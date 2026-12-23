import 'dart:io';
import 'dart:typed_data';

/// Mono audio in memory.
class Audio {
  Audio(this.samples, this.sampleRate);
  final Float32List samples;
  final int sampleRate;
  double get duration => samples.length / sampleRate;
}

class WavError implements Exception {
  WavError(this.message);
  final String message;
  @override
  String toString() => 'WavError: $message';
}

/// Decode a RIFF/WAVE file (PCM 8/16/24/32-bit or 32-bit float) to mono float samples in -1..1.
/// Channels are averaged, as librosa.load(mono=True) and the PoC's fingerprint loader do.
Audio decodeWavMono(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes, at, at + 4);
  if (bytes.length < 12 || tag(0) != 'RIFF' || tag(8) != 'WAVE') throw WavError('not a WAV file');
  var format = 0, channels = 0, rate = 0, bits = 0;
  var at = 12;
  while (at + 8 <= bytes.length) {
    final id = tag(at);
    var size = data.getUint32(at + 4, Endian.little);
    final body = at + 8;
    if (id == 'fmt ') {
      format = data.getUint16(body, Endian.little);
      channels = data.getUint16(body + 2, Endian.little);
      rate = data.getUint32(body + 4, Endian.little);
      bits = data.getUint16(body + 14, Endian.little);
      if (format == 0xFFFE && size >= 26) format = data.getUint16(body + 24, Endian.little);
    } else if (id == 'data') {
      if (channels == 0) throw WavError('data before fmt');
      if (size > bytes.length - body) size = bytes.length - body; // streamed files leave it at 0xFFFFFFFF
      final width = bits ~/ 8;
      final frames = size ~/ (width * channels);
      final out = Float32List(frames);
      final scale = 1.0 / channels;
      var p = body;
      for (var i = 0; i < frames; i++) {
        var acc = 0.0;
        for (var c = 0; c < channels; c++) {
          if (format == 3 && bits == 32) {
            acc += data.getFloat32(p, Endian.little);
          } else if (format == 3 && bits == 64) {
            acc += data.getFloat64(p, Endian.little);
          } else if (bits == 16) {
            acc += data.getInt16(p, Endian.little) / 32768.0;
          } else if (bits == 24) {
            final v = bytes[p] | (bytes[p + 1] << 8) | (bytes[p + 2] << 16);
            acc += (v >= 0x800000 ? v - 0x1000000 : v) / 8388608.0;
          } else if (bits == 32) {
            acc += data.getInt32(p, Endian.little) / 2147483648.0;
          } else if (bits == 8) {
            acc += (bytes[p] - 128) / 128.0;
          } else {
            throw WavError('unsupported sample format ($format, $bits bit)');
          }
          p += width;
        }
        out[i] = acc * scale;
      }
      return Audio(out, rate);
    }
    at = body + size + (size & 1);
  }
  throw WavError('no data chunk');
}

Future<Audio> readWavMono(String path) async => decodeWavMono(await File(path).readAsBytes());

/// Float samples as 16-bit PCM, clipped.
Int16List toPcm16(Float32List samples) {
  final out = Int16List(samples.length);
  for (var i = 0; i < samples.length; i++) {
    final v = (samples[i] * 32768.0).round();
    out[i] = v > 32767 ? 32767 : (v < -32768 ? -32768 : v);
  }
  return out;
}

/// 16-bit PCM as float samples in -1..1.
Float32List fromPcm16(Int16List samples) {
  final out = Float32List(samples.length);
  for (var i = 0; i < samples.length; i++) {
    out[i] = samples[i] / 32768.0;
  }
  return out;
}

/// A mono 16-bit WAV file image.
Uint8List encodeWavMono16(Int16List samples, int sampleRate) {
  final bytes = Uint8List(44 + samples.length * 2);
  final data = ByteData.sublistView(bytes);
  void tag(int at, String s) => bytes.setAll(at, s.codeUnits);
  tag(0, 'RIFF');
  data.setUint32(4, 36 + samples.length * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, sampleRate, Endian.little);
  data.setUint32(28, sampleRate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(44 + 2 * i, samples[i], Endian.little);
  }
  return bytes;
}
