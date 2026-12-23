import 'dart:io';
import 'dart:typed_data';

/// Python's round(): halves go to the even neighbour.
int roundHalfEven(double x) {
  final floor = x.floorToDouble();
  final diff = x - floor;
  final base = floor.toInt();
  if (diff > 0.5) return base + 1;
  if (diff < 0.5) return base;
  return base.isEven ? base : base + 1;
}

/// FNV-1a over a file's bytes, as 16 hex digits: names a file by its content.
String contentHash(File file) {
  var hash = 0xcbf29ce484222325;
  final input = file.openSync();
  try {
    final buffer = Uint8List(1 << 16);
    for (var n = input.readIntoSync(buffer); n > 0; n = input.readIntoSync(buffer)) {
      for (var i = 0; i < n; i++) {
        hash = (hash ^ buffer[i]) * 0x100000001b3; // wraps at 64 bits
      }
    }
  } finally {
    input.closeSync();
  }
  String hex(int half) => half.toRadixString(16).padLeft(8, '0');
  return hex(hash >>> 32) + hex(hash & 0xffffffff);
}
