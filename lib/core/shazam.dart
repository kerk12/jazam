/// Shazam through its unofficial discovery endpoint: the audio signature and the lookup.
///
/// The signature is the published format SongRec documents: 16 kHz mono, a 2048-point FFT
/// every 128 samples, spectral peaks in four bands, packed with a CRC-32 into a data URI. Only
/// that signature leaves the device, not the audio. The request mirrors the shazamio client the
/// Python PoC uses.
///
/// The signature code is derived from SongRec by marin-m (GPL-3.0) and was rewritten in Dart in
/// 2026. See THIRD_PARTY_NOTICES.md.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'dsp/fft.dart';

const shazamSampleRate = 16000;
const _dataUriPrefix = 'data:audio/vnd.shazam.sig;base64,';

class FrequencyPeak {
  const FrequencyPeak(this.fftPass, this.magnitude, this.bin);
  final int fftPass;
  final int magnitude;
  final int bin; // corrected frequency bin, in 1/64ths of an FFT bin

  @override
  bool operator ==(Object other) =>
      other is FrequencyPeak && other.fftPass == fftPass && other.magnitude == magnitude && other.bin == bin;

  @override
  int get hashCode => Object.hash(fftPass, magnitude, bin);

  @override
  String toString() => '($fftPass, $magnitude, $bin)';
}

Uint32List? _crcTable;

int crc32(List<int> bytes, [int start = 0]) {
  var table = _crcTable;
  if (table == null) {
    table = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      table[n] = c;
    }
    _crcTable = table;
  }
  var crc = 0xFFFFFFFF;
  for (var i = start; i < bytes.length; i++) {
    crc = table[(crc ^ bytes[i]) & 0xFF] ^ (crc >> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

class ShazamSignature {
  ShazamSignature(this.numberSamples, this.bands);

  final int numberSamples;

  /// Peaks of the bands 250-520, 520-1450, 1450-3500 and 3500-5500 Hz, in time order.
  final List<List<FrequencyPeak>> bands;

  int get sampleMs => numberSamples * 1000 ~/ shazamSampleRate;
  int get peakCount => bands.fold(0, (sum, band) => sum + band.length);

  Uint8List encode() {
    final contents = BytesBuilder();
    void u32(BytesBuilder to, int value) =>
        to.add([value & 0xFF, (value >> 8) & 0xFF, (value >> 16) & 0xFF, (value >> 24) & 0xFF]);
    for (var band = 0; band < bands.length; band++) {
      if (bands[band].isEmpty) continue;
      final peaks = BytesBuilder();
      var pass = 0;
      for (final peak in bands[band]) {
        if (peak.fftPass - pass >= 255) {
          peaks.addByte(0xFF);
          u32(peaks, peak.fftPass);
          pass = peak.fftPass;
        }
        peaks.addByte(peak.fftPass - pass);
        peaks.add([peak.magnitude & 0xFF, (peak.magnitude >> 8) & 0xFF]);
        peaks.add([peak.bin & 0xFF, (peak.bin >> 8) & 0xFF]);
        pass = peak.fftPass;
      }
      u32(contents, 0x60030040 + band);
      u32(contents, peaks.length);
      final body = peaks.takeBytes();
      contents.add(body);
      contents.add(List.filled((4 - body.length % 4) % 4, 0));
    }
    final body = contents.takeBytes();
    final sizeMinusHeader = body.length + 8;

    final out = BytesBuilder();
    u32(out, 0xCAFE2580); // magic1
    u32(out, 0); // crc32, filled in below
    u32(out, sizeMinusHeader);
    u32(out, 0x94119C00); // magic2
    u32(out, 0);
    u32(out, 0);
    u32(out, 0);
    u32(out, 3 << 27); // sample rate id of 16 kHz
    u32(out, 0);
    u32(out, 0);
    u32(out, numberSamples + (shazamSampleRate * 0.24).toInt());
    u32(out, (15 << 19) + 0x40000);
    u32(out, 0x40000000);
    u32(out, sizeMinusHeader);
    out.add(body);
    final bytes = out.takeBytes();
    ByteData.sublistView(bytes).setUint32(4, crc32(bytes, 8), Endian.little);
    return bytes;
  }

  String get uri => _dataUriPrefix + base64.encode(encode());

  static ShazamSignature decodeUri(String uri) => decode(base64.decode(uri.substring(_dataUriPrefix.length)));

  static ShazamSignature decode(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    if (data.getUint32(0, Endian.little) != 0xCAFE2580) throw const FormatException('not a Shazam signature');
    final samples = data.getUint32(40, Endian.little) - (shazamSampleRate * 0.24).toInt();
    final bands = List.generate(4, (_) => <FrequencyPeak>[]);
    var at = 56;
    while (at + 8 <= bytes.length) {
      final band = data.getUint32(at, Endian.little) - 0x60030040;
      final size = data.getUint32(at + 4, Endian.little);
      var p = at + 8;
      final end = p + size;
      var pass = 0;
      while (p < end) {
        final offset = bytes[p++];
        if (offset == 0xFF) {
          pass = data.getUint32(p, Endian.little);
          p += 4;
          continue;
        }
        pass += offset;
        final peak = FrequencyPeak(pass, data.getUint16(p, Endian.little), data.getUint16(p + 2, Endian.little));
        p += 4;
        if (band >= 0 && band < 4) bands[band].add(peak);
      }
      at = end + (4 - size % 4) % 4;
    }
    return ShazamSignature(samples, bands);
  }
}

const _neighbours49 = [-10, -7, -4, -3, 1, 2, 5, 8];
const _otherOffsets = [-53, -45, 165, 172, 179, 186, 193, 200, 214, 221, 228, 235, 242, 249];

/// The signature of 16 kHz mono 16-bit audio (whole 128-sample blocks of it).
ShazamSignature makeSignature(Int16List samples) {
  final fft = Fft(2048);
  final window = Float64List(2048); // numpy.hanning(2050)[1:-1]
  for (var i = 0; i < 2048; i++) {
    window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * (i + 1) / 2049);
  }
  final ring = Float64List(2048);
  var ringPos = 0;
  final fftOut = List.generate(256, (_) => Float64List(1025));
  final spread = List.generate(256, (_) => Float64List(1025));
  var fftPos = 0, spreadPos = 0, spreadWritten = 0;
  final re = Float64List(2048), im = Float64List(2048);
  final bands = List.generate(4, (_) => <FrequencyPeak>[]);
  const ln64 = 1 / 64;

  var processed = 0;
  while (samples.length - processed >= 128) {
    // A new FFT of the last 2048 samples.
    for (var i = 0; i < 128; i++) {
      ring[ringPos + i] = samples[processed + i].toDouble();
    }
    ringPos = (ringPos + 128) % 2048;
    for (var i = 0; i < 2048; i++) {
      re[i] = ring[(ringPos + i) % 2048] * window[i];
      im[i] = 0;
    }
    fft.forward(re, im);
    final latest = fftOut[fftPos];
    for (var k = 0; k < 1025; k++) {
      final v = (re[k] * re[k] + im[k] * im[k]) / 131072.0;
      latest[k] = v < 1e-10 ? 1e-10 : v;
    }
    fftPos = (fftPos + 1) & 255;

    // Spread its peaks over neighbouring bins, and back over earlier FFTs.
    final current = spread[spreadPos];
    current.setAll(0, latest);
    final f1 = spread[(spreadPos - 1) & 255];
    final f3 = spread[(spreadPos - 3) & 255];
    final f6 = spread[(spreadPos - 6) & 255];
    for (var p = 0; p < 1025; p++) {
      if (p < 1023) {
        var m = current[p];
        if (current[p + 1] > m) m = current[p + 1];
        if (current[p + 2] > m) m = current[p + 2];
        current[p] = m;
      }
      var top = current[p];
      if (f1[p] > top) top = f1[p];
      f1[p] = top;
      if (f3[p] > top) top = f3[p];
      f3[p] = top;
      if (f6[p] > top) top = f6[p];
      f6[p] = top;
    }
    spreadPos = (spreadPos + 1) & 255;
    spreadWritten++;

    // Peaks of the FFT 46 passes back, now that its future neighbours are known.
    if (spreadWritten >= 46) {
      final minus46 = fftOut[(fftPos - 46) & 255];
      final minus49 = spread[(spreadPos - 49) & 255];
      for (var bin = 10; bin < 1015; bin++) {
        final v = minus46[bin];
        if (v < ln64 || v < minus49[bin - 1]) continue;
        var around = 0.0;
        for (final offset in _neighbours49) {
          if (minus49[bin + offset] > around) around = minus49[bin + offset];
        }
        if (v <= around) continue;
        var others = around;
        for (final offset in _otherOffsets) {
          final value = spread[(spreadPos + offset) & 255][bin - 1];
          if (value > others) others = value;
        }
        if (v <= others) continue;

        double magnitude(double x) => math.log(x < ln64 ? ln64 : x) * 1477.3 + 6144;
        final peak = magnitude(v);
        final before = magnitude(minus46[bin - 1]);
        final after = magnitude(minus46[bin + 1]);
        final variation1 = peak * 2 - before - after;
        if (variation1 <= 0) continue;
        final variation2 = (after - before) * 32 / variation1;
        // The correction is cut to a whole number before it is added, as shazamio's generator
        // does (SongRec's Python port cuts the sum, which lands one lower for negative ones).
        final corrected = bin * 64 + variation2.truncate();
        final hz = corrected * (shazamSampleRate / 2 / 1024 / 64);
        final int band;
        if (hz < 250) {
          continue;
        } else if (hz < 520) {
          band = 0;
        } else if (hz < 1450) {
          band = 1;
        } else if (hz < 3500) {
          band = 2;
        } else if (hz <= 5500) {
          band = 3;
        } else {
          continue;
        }
        bands[band].add(FrequencyPeak(spreadWritten - 46, peak.toInt(), corrected));
      }
    }
    processed += 128;
  }
  return ShazamSignature(processed, bands);
}

class ShazamTrack {
  ShazamTrack({required this.key, required this.title, required this.artist, required this.offset, required this.timeSkew, required this.raw});
  final String key; // Shazam's track id
  final String title;
  final String artist;
  final double offset; // song position at the first sample sent, seconds
  final double timeSkew;
  final Map<String, dynamic> raw;
}

// Only an app User-Agent reaches the API (list from shazamio).
const _userAgents = [
  'Dalvik/2.1.0 (Linux; U; Android 5.0.2; VS980 4G Build/LRX22G)',
  'Dalvik/2.1.0 (Linux; U; Android 5.1.1; SM-P905V Build/LMY47X)',
  'Dalvik/2.1.0 (Linux; U; Android 5.0.2; SM-S920L Build/LRX22G)',
  'Dalvik/2.1.0 (Linux; U; Android 6.0.1; SM-G920F Build/MMB29K)',
  'Dalvik/2.1.0 (Linux; U; Android 5.0; SM-G900F Build/LRX21T)',
  'Dalvik/2.1.0 (Linux; U; Android 6.0.1; SM-G928F Build/MMB29K)',
];

class ShazamClient {
  ShazamClient({http.Client? client, this.language = 'en-US', this.country = 'GB'}) : _http = client ?? http.Client();

  final http.Client _http;
  final String language;
  final String country;
  final _random = math.Random();

  Map<String, String> get _headers => {
        'X-Shazam-Platform': 'IPHONE',
        'X-Shazam-AppVersion': '14.1.0',
        'Accept': '*/*',
        'Accept-Language': language,
        'User-Agent': _userAgents[_random.nextInt(_userAgents.length)],
      };

  String _uuid() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0F) | 0x40;
    b[8] = (b[8] & 0x3F) | 0x80;
    final hex = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// One lookup of 16 kHz mono audio. Null when Shazam does not know it.
  Future<ShazamTrack?> recognize(Int16List samples16k) async {
    final signature = makeSignature(samples16k);
    final url = Uri.parse(
      'https://amp.shazam.com/discovery/v5/$language/$country/iphone/-/tag/${_uuid()}/${_uuid()}'
      '?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3&sharehub=true'
      '&hubv5minorversion=v5.1&hidelb=true&video=v3',
    );
    final body = jsonEncode({
      'timezone': 'Europe/London',
      'signature': {'uri': signature.uri, 'samplems': signature.sampleMs},
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'context': <String, dynamic>{},
      'geolocation': <String, dynamic>{},
    });
    final response = await _http.post(url, headers: {..._headers, 'Content-Type': 'application/json'}, body: body);
    if (response.statusCode != 200) {
      throw http.ClientException('Shazam answered HTTP ${response.statusCode}', url);
    }
    final answer = (jsonDecode(utf8.decode(response.bodyBytes)) as Map).cast<String, dynamic>();
    final track = answer['track'];
    final matches = answer['matches'];
    if (track is! Map || matches is! List || matches.isEmpty) return null;
    final match = matches.first as Map;
    return ShazamTrack(
      key: '${track['key']}',
      title: '${track['title'] ?? ''}',
      artist: '${track['subtitle'] ?? ''}',
      offset: (match['offset'] as num?)?.toDouble() ?? 0,
      timeSkew: (match['timeskew'] as num?)?.toDouble() ?? 0,
      raw: answer,
    );
  }

  /// The video Shazam lists for a track, when it lists one.
  Future<Uri?> link(ShazamTrack track) async {
    try {
      String? link;
      for (final section in ((track.raw['track'] as Map)['sections'] as List?) ?? const []) {
        if (section is Map && section['type'] == 'VIDEO' && section['youtubeurl'] is String) {
          link = section['youtubeurl'] as String;
        }
      }
      final query = Uri.encodeQueryComponent('${track.artist} "${track.title}"');
      link ??= 'https://cdn.shazam.com/video/v3/-/GB/iphone/${track.key}/youtube/video?q=$query';
      final response = await _http.get(Uri.parse(link), headers: _headers).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final video = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      final actions = video['actions'];
      if (actions is! List || actions.isEmpty) return null;
      final uri = (actions.first as Map)['uri'];
      return uri is String && uri.isNotEmpty ? Uri.tryParse(uri.split('?').first) : null;
    } catch (_) {
      return null; // an optional extra: any failure just means "search instead"
    }
  }

  void close() => _http.close();
}
