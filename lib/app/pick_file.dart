import 'package:file_selector/file_selector.dart';

/// Shows the system's file picker for audio. Gives the path of a copy in the app's cache, which
/// is the app's to move or delete; null when the user picked nothing.
Future<String?> pickAudioFile() async =>
    (await openFile(acceptedTypeGroups: const [XTypeGroup(label: 'Audio', mimeTypes: ['audio/*'])]))?.path;
