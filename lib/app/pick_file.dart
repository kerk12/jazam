import 'dart:io';

import 'package:file_selector/file_selector.dart';

/// Shows the system's file picker for audio. Gives the path of a copy in the app's cache, which
/// is the app's to move or delete; null when the user picked nothing.
Future<String?> pickAudioFile() async =>
    (await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Audio', mimeTypes: ['audio/*'])]))?.path;

/// Deletes copies the picker made in [cache] of files that were never used. Each lies in a
/// folder of its own with a random name.
void deleteLeftCopies(Directory cache) {
  final random = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
  try {
    for (final folder in cache.listSync().whereType<Directory>()) {
      if (random.hasMatch(folder.path.split(RegExp(r'[\\/]')).last)) folder.deleteSync(recursive: true);
    }
  } catch (_) {
    // At the next start then.
  }
}
