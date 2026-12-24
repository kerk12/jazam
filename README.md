# Jazam

Jazam names the song playing in the room and shows its chords in time with the music. It is an Android app, written in Flutter.

<p>
  <img src="test/goldens/ui/start.png" width="200" alt="Start screen with a colour wheel of chords and a Listen button">
  <img src="test/goldens/ui/play_along_guitar.png" width="200" alt="The current and next chord with guitar diagrams, over the bars of the song">
  <img src="test/goldens/ui/chart.png" width="200" alt="The whole song as a chart of bars">
</p>

## What it does

1. **Listens** for a few seconds and asks Shazam for the song and the place in it.
2. **Fetches a recording** of the song from YouTube. You can also start from a link or an audio file.
3. **Works out the beats, the key and the chords** on the phone.
4. **Follows the room** through the microphone, so the chords stay in time when the song skips or pauses.

It also has guitar and bass diagrams, a full chart, a landscape layout for a music stand, and a way to fix the timing by hand.

Chords worked out from a recording are major and minor only, and can be wrong. A build can add other sources of chords or recordings, see [External providers](docs/EXTERNAL_PROVIDERS.md).

## Build

You need [Flutter](https://docs.flutter.dev/get-started/install) with Dart 3.14.3 or later, the Android SDK, and a phone or emulator with Android 7.0 or later.

```
flutter pub get
flutter run
flutter build apk
```

There are no API keys to set up. The `ios` folder is Flutter's template: the app has not been tried on iOS.

### Sign a release

Without a key of your own, release builds are signed with the debug key. That is fine for your own phone, but not for an APK you give to others.

1. Make a key. Keep the file and its password safe and backed up: without them you cannot update the app.

   ```
   keytool -genkeypair -v -keystore jazam.jks -alias jazam -keyalg RSA -keysize 4096 -validity 10000
   ```

2. Create `android/key.properties`, which git ignores:

   ```
   storeFile=C:/keys/jazam.jks
   storePassword=...
   keyAlias=jazam
   keyPassword=...
   ```

   Use forward slashes in the path, also on Windows.

3. Run `flutter build apk`.

Android does not update an app to one with another key. Uninstall a debug-signed Jazam first.

## Test

```
flutter analyze
flutter test
```

Some tests compare against recordings that are not in this repo, and skip without them. The screens are compared with the pictures in `test/goldens/ui`, which were made on Windows and may differ slightly elsewhere.

This plays a song through the whole app on a device, with the real services:

```
flutter drive --driver=test_driver/integration_test.dart --target=integration_test/main_loop_test.dart --profile -d <device>
```

## Code

| Folder | What is in it |
|---|---|
| `lib/core` | Everything but the screens, in plain Dart: naming, analysis, chords, following the song |
| `lib/app` | The session, screens and widgets |
| `tool` | Command-line tools. `tool/sheet.dart` prints the chords of a song without a phone |
| `docs` | [Chord detection and sync](docs/CHORD_DETECTION.md), [external providers](docs/EXTERNAL_PROVIDERS.md) |

Two rules for changes:

- The app must make sense without any external provider.
- Chord services on the web stay out of this repo. They belong in a module under `external/`.

## Privacy

- The microphone's sound stays on the phone. Shazam gets a fingerprint of it, which cannot be played back.
- YouTube sees the search and the download, as from any visitor. External providers have contacts of their own.
- Recordings are kept in the app's cache and are never played. They are deleted after a day, or after the time you choose in Storage, the next time the app runs.
- Jazam has no account, no ads and no tracking.

## Shazam and YouTube

Jazam is not connected to or endorsed by Shazam, Apple, YouTube or Google. It uses both services without an official API. They can change or block this at any time, and it may go against their terms of use. Whether you may download a recording depends on those terms and on the law where you live. That is for you to check before you use or share the app.

## Licence

Copyright (C) 2026 Kyriakos Giannakis

Jazam is free software: you can redistribute it and modify it under the terms of the GNU General Public License, version 3, as published by the Free Software Foundation. It comes without any warranty. See [LICENSE](LICENSE), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the work of others in it.
