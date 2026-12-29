# CLAUDE.md

Jazam is an Android app in Flutter. It names the song in the room and shows its chords in time with the music. `README.md` has the overview and how to build. Release signing is explained in `android/app/build.gradle.kts`.

## Rules

- **Never name a chord service on the web in this repo.** That covers code, comments, tests, test data, docs and commit messages. Code for one belongs in a module under `external/`, which git ignores. Check `git status` and the diff before each commit. Example credits in tests are made up ("transcribed by Anna").
- **The app must make sense without an external provider.** Chords then come from the recording.
- **`lib/main.dart` is the only app file that names the YouTube provider.** Elsewhere, use the `SongProvider` and `ChordProvider` interfaces.
- **When an interface in `lib/core/*_provider.dart` changes, update `docs/EXTERNAL_PROVIDERS.md`.** Modules outside this repo depend on it.
- **The code is GPL-3.0-only.** Add a dependency only if its licence allows that. Code ported from elsewhere goes into `THIRD_PARTY_NOTICES.md`.
- **Never commit** recordings, keys, `android/key.properties` or anything from `external/`.

## Commands

```
flutter analyze
flutter test
flutter test test/storage_test.dart
flutter test --update-goldens test/storage_test.dart
flutter build apk                                  # open build, lib/main.dart
dart run tool/external.dart                        # after adding or removing a module
flutter build apk -t external/main.dart            # build with the modules
dart run tool/sheet.dart <link or search words>    # the pipeline without a phone, needs ffmpeg
dart run tool/room.dart <link or audio file>       # a song played as the room: uploads tried and sync, asks Shazam
```

The whole loop on a device, with live Shazam and YouTube (takes minutes):

```
flutter drive --driver=test_driver/integration_test.dart --target=integration_test/main_loop_test.dart --profile -d <device>
```

`flutter analyze` also checks `external/`. `flutter test` does not run the modules' tests: use `flutter test external/<module>/test`.

## How it fits together

`docs/CHORD_DETECTION.md` explains detection and sync in detail, with the main constants. Update it when you change them.

`Session` (`lib/app/session.dart`) runs everything. Its `phase` is idle, listening, preparing or live, and `Home` shows the screen for it. A failed run ends idle with a `Failure`, which has its own screen.

1. `identify.dart` and `shazam.dart` name the song and give the place in it.
2. `pipeline.dart` gets the recording through a `SongProvider`, decodes it, and analyses it in an isolate (`timeline.dart`, `dsp/`). A recording that was searched for is first checked against the microphone (`roomHas` in `tracker.dart`), and another is tried when the room does not play it. A chord sheet, if a `ChordProvider` has one, is placed on the beats by `align.dart`. If none fits, the chords decoded from the audio are used.
3. `tracker.dart` follows the song: `SyncLoop` matches microphone audio against the recording with `fingerprint.dart`, and `SyncTracker` holds the position.
4. `live.dart` turns the position into what the screens show. Screens read it on a timer.

The Quick Settings tile (`ListenTile.kt`) and the shortcut on the app icon open `MainActivity` with the action `LISTEN`. `launch.dart` passes this to `Home`, which listens from any screen.

`lib/core` is plain Dart without Flutter imports. Keep it that way, so tools and tests can use it alone.

`recordings.dart` tracks every cached file, and `settings.dart` is one JSON file outside the cache. A recording is on record before its files exist and until they are gone, so that nothing is left behind. A song being prepared or played is never deleted.

## Traps

- After an `await` in `Session`, check `stale()`: the user may have left or started another song.
- The analysis is a port of Python code (librosa and a private prototype) and is checked against its numbers. Odd rounding is often deliberate, so do not tidy it without the golden tests. Those need `test/goldens/local/`, which is not in git, and skip without it: a pass may mean they did not run.
- Import `package:material_ui/material_ui.dart`, not Flutter's own `material.dart`.
- Archivo is a variable font. Style text with `archivo(...)` or `Styles` from `theme.dart`, which set weight and width.
- Only Play along may turn sideways. Every other screen is upright.
- `uiautomator dump` does not work while chords are moving. Use screenshots and taps by position.

## Tests

- Screens: `show`, `looksLike` and `fitsSmallAndLarge` in `test/ui.dart`. A new screen or state gets a picture, and a check on small screens and with large text. Look at a changed picture before you accept it. Pictures are only compared on Windows.
- Sessions: use the fakes in `test/fakes.dart`. Tests never use the network or a real microphone.
- Pass a clock in for anything that depends on time.

## Style

- Lines may be long (about 120). The code is not run through `dart format`, so do not reformat files.
- Comments say why, in plain words. Doc comments are short.
- Text in the app is short, plain and in British spelling. It says what the user can do next.
- Commit messages have a short imperative title, and a body on what changes for the user.
