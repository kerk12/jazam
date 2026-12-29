# External providers

Jazam can take chords and recordings from sources that are not part of this repo. You add them when you build the app, without changing any of its files.

| Provider | What it gives | Interface | Without one |
|---|---|---|---|
| Chord provider | a chord sheet for a song | `ChordProvider` in `lib/core/chord_provider.dart` | the app works the chords out from the recording |
| Song provider | a recording of a song, to analyse and follow | `SongProvider` in `lib/core/song_provider.dart` | YouTube, which ships with the app |

## Set up

Each module is a folder in `external/`, which git ignores. It has a `provider.dart`:

```
external/
  main.dart            generated, do not edit
  my_chords/           one folder per module, often its own git repo
    provider.dart
    my_chords.dart
  my_songs/
    provider.dart
    my_songs.dart
```

1. Put the module's folder in `external/`.
2. Generate `external/main.dart`, from the app's folder:

   ```
   dart run tool/external.dart
   ```

   It finds every `external/*/provider.dart` and prints the modules it used.
3. Build or run with that file as the entry point:

   ```
   flutter run -t external/main.dart
   flutter build apk -t external/main.dart
   ```

Repeat step 2 only when you add, remove or rename a module. Changes inside a module need nothing. A new module is not in the build until you do, and a removed one makes the build fail.

In an IDE, set `external/main.dart` as the Dart entry point of the run configuration.

### provider.dart

It defines `provider`, with everything the module adds. A module can add any number of either kind:

```dart
// external/my_chords/provider.dart
import 'package:jazam/core/external_providers.dart';

import 'my_chords.dart';

final provider = ExternalProviders(chords: [MyChords()]);
```

```dart
// external/my_songs/provider.dart
import 'package:jazam/core/external_providers.dart';

import 'my_songs.dart';

final provider = ExternalProviders(songs: [MySongs()]);
```

## Build without them

Leave `-t` out:

```
flutter build apk
```

This uses `lib/main.dart`, which knows nothing about `external/`. Only code that is imported gets compiled, so nothing from your modules is in the APK, even with their folders still there.

Both builds write `build/app/outputs/flutter-apk/app-release.apk` and have the same app id. The later build replaces the file, and installing one replaces the other on the phone. Rename an APK you want to keep.

## Order

Modules are used in alphabetical order of their folder names, and a module's own lists in the order written.

- **Chord providers:** the user chooses one in Chord settings, or the recording itself. Until they do, the first one is used. When it finds nothing, fails, or its sheet does not fit the recording, the app works the chords out from the recording.
- **Song providers:** they are searched in order until one finds the song, and one that fails does not stop the next. YouTube comes last. A link goes to the first provider that accepts it.

For another order, or a build without YouTube, write an entry point of your own that calls `runJazam` from `package:jazam/main.dart`. Give it another name, such as `external/custom.dart`, and pass that to `-t`.

## Write a chord provider

```dart
// external/my_chords/my_chords.dart
import 'package:jazam/core/chord_provider.dart';
import 'package:jazam/core/sheet.dart';
import 'package:jazam/core/titles.dart';

class MyChords implements ChordProvider {
  @override
  String get id => 'my-chords';

  @override
  String get name => 'My chords';

  @override
  String get description => 'Songs I wrote down myself.';

  @override
  String? get notice => null;

  @override
  bool accepts(Uri link) => false;

  @override
  Future<Sheet?> find(SheetRequest request) async {
    if (similarity(cleanTitle(request.title), 'My Song') < 0.8) return null;
    return Sheet.fromSections([
      ('Verse', [
        ['G', 'Em'],
        ['C', 'D7'],
      ]),
      ('Chorus', [
        ['C', 'G/B', 'Am', 'D'],
      ]),
    ], capo: 2, credit: 'Written down by me');
  }
}
```

- A sheet needs no timing. It lists the chords in the order they are written, and the app places them on the beats.
- Write the chords as they are fingered, and give the capo separately. The app finds the sounding key itself.
- Labels the app cannot read are dropped. It reads names such as `Am`, `F#m7`, `Cadd9` and `D/F#`.
- Return null when there is no sheet, and throw when the lookup failed. The app stops waiting after 40 seconds.
- `accepts` says whether a link points to a sheet you can read. If you accept links, `find` gets one in `request.link`.
- `notice` is a warning for the user, for example about a service's terms.

## Write a song provider

This one takes songs from a server of your own:

```dart
// external/my_songs/my_songs.dart
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:jazam/core/song_provider.dart';

class MySongs implements SongProvider {
  final _server = Uri.parse('https://songs.example.com/');
  final _http = http.Client();

  @override
  String get id => 'my-songs';

  @override
  String get name => 'My songs';

  // https://songs.example.com/song/<id>
  @override
  bool accepts(Uri link) =>
      link.host == _server.host && link.pathSegments.length == 2 && link.pathSegments.first == 'song';

  @override
  Future<SongSource?> find(SongRequest request) async {
    final link = request.link;
    if (link != null) {
      final id = link.pathSegments.last;
      return request.skip.contains(id) ? null : SongSource(id: id, title: id, link: link);
    }
    final words = '${request.artist} ${request.title}';
    final response = await _http.get(_server.resolve('search').replace(queryParameters: {'q': words}));
    if (response.statusCode != 200) throw HttpException('Search answered ${response.statusCode}');
    for (final song in jsonDecode(response.body) as List) {
      final id = song['id'] as String;
      if (!request.skip.contains(id)) return SongSource(id: id, title: song['title'] as String);
    }
    return null;
  }

  @override
  Future<String> download(
    SongSource source,
    String folder, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final response = await _http.send(http.Request('GET', _server.resolve('audio/${source.id}.m4a')));
    if (response.statusCode == 404) throw const SongUnavailable('This song is no longer on the server.');
    if (response.statusCode != 200) throw HttpException('Download answered ${response.statusCode}');
    final file = File('$folder/${source.id}.m4a');
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.stream) {
        if (cancelled?.call() ?? false) throw const HttpException('Cancelled');
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, response.contentLength ?? 0);
      }
    } finally {
      await sink.close();
    }
    return file.path;
  }

  @override
  void close() => _http.close();
}
```

- `find` only looks the song up. `download` fetches it, and is skipped when the app already has the file.
- A `SongSource` id must always mean the same recording, and must be safe as a file name.
- Never return an id that is in `request.skip`. The app adds the ones that could not be downloaded, and the ones the room does not play: a song that Shazam named is checked against the microphone, and up to three recordings are tried.
- Throw `SongUnavailable` for "not this recording, but another may work". Its message is shown to the user, and `detail` goes to the log. The app then looks for one other recording, unless the user gave a link. Throw anything else when the lookup or the network failed.
- Write only inside `folder`. The app moves the finished file into its cache and clears the rest.
- Any format the phone can decode will do. AAC in MP4 (`.m4a`) is the safest.
- Check `cancelled` while downloading, and stop when it turns true.

## Rules for both

- **`id`** uses lower-case letters, digits and `-`, and no two providers of the same kind may share one. Cached files are named after it, so do not change it later.
- **Packages:** a module uses the app's packages and has no `pubspec.yaml`. If it needs another package, that package has to go into the app's `pubspec.yaml`.
- **Imports:** use `package:jazam/...` for the app's code, and relative paths within the module.
- **Caching** is the app's job. A provider does not need its own.
- **Private code:** `external/` is not in this repo. Keep each module in a repo of its own, or back it up.
- **Licence:** Jazam is under the GPL, version 3. You can keep a module to yourself as long as you only use the build yourself. If you give the APK to someone else, they have the right to the source of everything in it, your module included.

## Test a module

```
flutter analyze
flutter test external/my_chords/test
```

Run both from the app's folder. `flutter analyze` also checks what is in `external/`.

To test the whole loop on a device, call `mainLoopTest` from `integration_test/main_loop.dart` with your chord provider, in a file of your module:

```dart
// external/my_chords/integration_test/main_loop_test.dart
import '../../../integration_test/main_loop.dart';
import '../my_chords.dart';

void main() => mainLoopTest(chordProviders: [MyChords()], expectSheet: true);
```

```
flutter drive --driver=test_driver/integration_test.dart --target=external/my_chords/integration_test/main_loop_test.dart --profile -d <device>
```

The test plays "Stand By Me", so `expectSheet: true` only passes if your provider has a sheet for it.
