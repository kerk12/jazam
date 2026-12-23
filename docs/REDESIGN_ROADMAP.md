# Redesign roadmap

How to take Jazam from its bare first UI to the "Jazam mobile app" mockups, in 15 batches. Each batch can be built, tested and checked on a phone alone.

Three rules hold throughout:

1. **Chords from outside come through `ChordProvider`.** Code that fetches chords from an outside service is never part of this package. It is added at build time, as described below. Keep this repo free of them: no code, comment, test, data file or document names such a service.
2. **The app is complete without a provider.** It then works the chords out from the recording. Every screen has to make sense in that build.
3. **Recordings come through `SongProvider`.** The YouTube provider ships with the app for now. Only `lib/main.dart` names it, so it can move out later without touching the rest.

Status: batches 1 to 14 are done. Next is batch 15.

## Chord providers

### Adding one to a build

[EXTERNAL_PROVIDERS.md](EXTERNAL_PROVIDERS.md) explains it in full. In short: each provider module has its own folder under `external/`, which git ignores, with a `provider.dart` in it. `tool/external.dart` finds them and generates `external/main.dart`, the entry point:

| Task | Command |
|---|---|
| Open build | `flutter build apk` |
| Find the modules | `dart run tool/external.dart` |
| Build with providers | `flutter build apk -t external/main.dart` |
| Run with providers | `flutter run -t external/main.dart` |
| Test a module | `flutter test external/<module>/test` |

A module has no `pubspec.yaml`. It uses the app's packages, so it cannot add its own. That is deliberate: a package dependency, even one set in `pubspec_overrides.yaml`, would write the module's name into the committed `pubspec.lock`.

### The contract

`lib/core/chord_provider.dart`:

```dart
/// An outside source of chord sheets, given to the app at build time.
abstract interface class ChordProvider {
  /// Settings and cache key: lower-case letters, digits and '-'.
  String get id;

  /// The name shown in the app.
  String get name;

  /// One line under the name in Chord settings.
  String get description;

  /// A warning shown under the description, or null.
  String? get notice;

  /// Whether [link] is a sheet this provider can read.
  bool accepts(Uri link);

  /// The best sheet for a song, or the one at [SheetRequest.link].
  /// Null when there is none. Throws when the lookup failed.
  Future<Sheet?> find(SheetRequest request);
}

class SheetRequest {
  const SheetRequest({required this.artist, required this.title, this.link});
  final String artist, title;
  final Uri? link;
}
```

`lib/core/sheet.dart` holds what a provider returns:

| Field | Meaning |
|---|---|
| `sections` | name, first token, one past the last token |
| `tokens` | chord label as written, section index, line index |
| `capo` | 0 for none |
| `credit` | short text for the UI, such as "Transcribed by Anna"; may be empty |
| `link` | where the sheet came from; may be null |

`Sheet.fromSections` builds one from section names and lines of chord labels. It drops labels `parseChord` cannot read, because `align` relies on every label being valid. `toJson` and `fromJson` are for the app's cache.

### How the app uses it

- `runJazam({List<ChordProvider> chordProviders = const []})` passes the list to `JazamApp`, `Session` and `SongPipeline`.
- **The chord source is a saved setting** that applies to every song. It is either `recording` or a provider's `id`. Its starting value is the first provider when the build has one, else `recording`. If the saved provider is not in the build, the app uses `recording`.
- **The app caches sheets, not the module**, at `sheets/<provider id>/<recording id>.json`. Deleting a recording then deletes its sheet too. The recording id is defined under Song providers.
- The provider runs on the main isolate. Only the `Sheet` is sent to the alignment isolate.
- A lookup that fails or finds nothing is a normal outcome. The app falls back to the recording.
- UI code asks two questions only: "does this build have a provider?" and "is this song using a sheet?".

### What the UI shows

| Screen | Build has a provider | This song uses a sheet |
|---|---|---|
| Getting the chords, Download failed | | "Chord sheet found" step |
| Play along | | "Capo 2" / "Sounding" switch, capo shapes |
| Full chart | | "Capo 2" on the settings button, capo shapes |
| Start from a link or file | "Chord sheet link" field | |
| Chord settings | provider option with its notice | "Use a different sheet", "Show them as" |
| No chord sheet | "Choose a chord sheet" button | |

## Song providers

A song provider finds a recording of a song and downloads it. The app uses the recording to work out the beats and chords and to follow the room, and never plays it. `lib/core/youtube.dart` is the one that ships with the app.

### Adding one to a build

It works like a chord provider: same `external/` folder, same `provider.dart`, same build commands. It goes in the `songs` of the module's `ExternalProviders`.

- The list is in order of preference.
- Leaving `songProviders` out gives `[YoutubeProvider()]`. That default sits in `lib/main.dart`.
- Passing a list replaces the default, so name `YoutubeProvider()` to keep it. An empty list gives an app that works from audio files only.

### The contract

`lib/core/song_provider.dart`:

```dart
/// A source of song recordings.
abstract interface class SongProvider {
  /// Part of every recording id: lower-case letters, digits and '-'.
  String get id;

  /// The name shown in the app.
  String get name;

  /// Whether [link] points to a recording this provider can fetch.
  bool accepts(Uri link);

  /// The best recording for a request, without downloading it. Null when there is none.
  /// Throws when the lookup failed.
  Future<SongSource?> find(SongRequest request);

  /// Downloads [source] into [folder], which exists, and returns the path of the audio file.
  /// Throws [SongUnavailable] when this recording cannot be had. Once [cancelled] turns true
  /// it stops soon and may throw anything.
  Future<String> download(
    SongSource source,
    String folder, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  });

  void close();
}

class SongRequest {
  const SongRequest({this.artist = '', this.title = '', this.link, this.skip = const {}});
  final String artist, title;
  final Uri? link; // this recording, not a search
  final Set<String> skip; // SongSource ids that must not be returned
}

class SongSource {
  const SongSource({required this.id, required this.title, this.link});
  final String id; // stable, unique within the provider, safe as a file name
  final String title; // as the service writes it
  final Uri? link;
}

class SongUnavailable implements Exception {
  const SongUnavailable(this.message, {this.detail = ''});
  final String message; // shown on Download failed
  final String detail; // for the log
}
```

Finding and downloading are separate calls, for three reasons. The app learns the recording's id before the download, so it can use its cached audio, timeline and sheet. It can ask for another upload with `skip`. And it can show the title early.

`SongUnavailable` means "not this recording, but another may work". Any other exception means the lookup itself failed, for example with no network.

The audio file can be any format the phone can decode. The provider picks the format, and AAC in MP4 is the safest.

### How the app uses it

- **Recording id:** `<provider id>-<source id>`, for example `youtube-hwZNL7QVJjE`. It names the audio, timeline and sheet files.
- **Order for a song heard in the room:** the recording used last time, then the link Shazam lists if a provider accepts it, then a search with each provider in turn.
- **When a recording is unavailable,** the app adds its id to `skip` and searches once more by itself. After that it shows Download failed, where "Find another upload" does the same again.
- **A link from the user** goes to the first provider that accepts it. The app never swaps it for another recording.
- **Half-finished downloads never count.** The provider writes to a temporary folder, and the app moves the file into the cache when it is complete.
- **Cancel stops the download.**
- **An audio file from the phone is not a provider.** The app reads it directly, with `file-` and a hash of its content as the recording id.
- There is no setting for this. The order in the build decides, and a user can always give a link or a file.

### What the UI shows

| Screen | With a song provider | Without one |
|---|---|---|
| Start | "Start from a link or a file" | "Start from a file" |
| Getting the chords | "From YouTube", using the provider's `name` | step reads "Recording ready", "From your phone" |
| Start from a link or file | "YouTube link", or "Song link" with several providers | link field hidden |
| Download failed | the message from `SongUnavailable`; "Find another upload" | "Use my own file" only |

Without a song provider, listening still names the song. Download failed then offers "Use my own file", with artist and song filled in.

## Design reference

The artboards are 390 x 844, or 844 x 390 in landscape. Treat those as the reference phone, not a fixed canvas. The 52 to 62 px at the top is the status bar plus a margin, so use the safe area. When the height differs, the chord area takes the difference.

**Neutrals**

| Use | Colour |
|---|---|
| Background, and dark letters on colour | `#12141A` |
| Text, primary buttons, playhead | `#F3F5F2` |
| Raised surface, empty track | `#262A35` |
| Button outline; filled button on a raised surface | `#4A5060` |
| Radio ring when off; outline on a raised surface | `#7A8090` |
| Secondary text | `#A9AEB9` |
| Body text under a title | `#C3C7D0` |
| No chord: fill / outline | `#3A3F4D` / `#8C92A0` |
| Behind a dialog | `rgba(8, 9, 12, 0.72)` |

**Chords.** Colour is used only for chords, plus the small status marks. The root picks the hue.

| Root | Major | Minor | Minor outline |
|---|---|---|---|
| C | `#11EACB` | `#2A408D` | `#6D8DE8` |
| C# | `#0CCEE4` | `#523383` | `#9D7DDC` |
| D | `#5FC2FF` | `#6B276A` | `#BF71BD` |
| Eb | `#8BAAFF` | `#7A1F47` | `#D46A92` |
| E | `#BA98FE` | `#7F211B` | `#DB6D60` |
| F | `#E882E5` | `#6C3803` | `#D0792A` |
| F# | `#FE8FB7` | `#5A4403` | `#B48C05` |
| G | `#FE796B` | `#444E02` | `#8B9D26` |
| Ab | `#FF9C47` | `#035720` | `#4CA95F` |
| A | `#F9C206` | `#045448` | `#0BAA92` |
| Bb | `#C1D93D` | `#02525B` | `#0BA5B6` |
| B | `#6FE986` | `#014D71` | `#1B9DDD` |

- Major takes dark letters. Minor takes light letters, and is the deep shade of its relative major.
- Sevenths, sus and added notes keep the root's colour. Any minor third takes the deep shade, so use `Chord.isMinor`. That covers diminished chords, which the mockup script misses.
- Slash chords follow the chord, not the bass note.
- No chord is grey and reads "N.C.".
- An outline in place of a fill means the app is counting on without hearing the song. A major chord's outline is its fill colour.

**Type.** Archivo, a variable font with weight 400 to 900 and width 62 to 125. Numbers that change use tabular figures.

| Use | Size / line | Weight | Width |
|---|---|---|---|
| Wordmark on Start | 34 / 40 | 800 | 118 |
| Song title while preparing | 84 / 74 | 800 | 78 |
| Listening | 58 / 58 | 800 | 80 |
| Error titles | 54 / 51 | 800 | 80 |
| Screen titles | 50 / 48 | 800 | 80 |
| Dialog titles, Download failed | 46 / 45 | 800 | 80 |
| Buttons | 17 | 700 | 100 |
| Body | 17 / 25 | 400 | 100 |

**Shapes.** Large buttons are 56 high with a radius of 28, small ones 44 with 22, and outlines are 2 px. Chord blocks have square corners and 3 px gaps. Touch targets are at least 44.

**Motion.** 160 ms, ease-out. When the system asks for reduced motion, sizes change at once and the petals stand still.

## Done means

Every batch meets these before the next one starts:

- [ ] `flutter analyze` is clean and `flutter test` passes.
- [ ] The open build runs with `external/` moved away.
- [ ] The build with a provider runs, when a module is at hand.
- [ ] Each new screen is compared with its artboard on the phone, and once with large system text.
- [ ] New controls have a spoken label. The artboards give the wording.
- [ ] The integration test passes on the phone, for batches that touch `lib/core` or `Session`.

## Batches

| # | Batch | Artboards | Needs |
|---|---|---|---|
| 1 | Chord provider seam | none | |
| 2 | Song provider seam | none | 1 |
| 3 | Design foundations | Chord colours | |
| 4 | Start and Listening | Start; Listening | 3 |
| 5 | Getting the chords | Getting the chords | 1, 2, 4 |
| 6 | Play along | Play along | 3 |
| 7 | Staying in time | Lost the song; Fix the timing | 6 |
| 8 | Full chart | Full chart | 6 |
| 9 | Chord settings | Chord settings | 1, 8 |
| 10 | Chord diagrams | Play along, guitar diagrams; Play along, bass diagrams | 6, 9 |
| 11 | Music stand | On a music stand; On a music stand, diagrams | 6, 10 |
| 12 | Link or file | Start from a link or file | 1, 2, 5 |
| 13 | When something goes wrong | Microphone off; Song not recognised; Download failed; No chord sheet | 9, 12 |
| 14 | Storage | Storage; Delete recordings now | 1, 2, 4 |
| 15 | Open source release | none | all |

### Batch 1: Chord provider seam (done)

No visual change. The app knows only `ChordProvider`.

- `lib/core/chord_provider.dart`: the contract, and `chordProviderFor`, which turns the saved chord source into a provider. The setting itself comes with batch 9. Until then the first provider in the build is used.
- `lib/core/sheet.dart`: `Sheet`, `Sheet.fromSections` and its JSON.
- `lib/core/titles.dart`: `cleanTitle`, `splitTitle`, `similarity` and `sequenceRatio`, for providers too.
- `lib/core/pipeline.dart`: looks the sheet up while the recording downloads, waits at most 40 s for it, and keeps it in the sheet cache.
- `lib/main.dart`: `runJazam`.
- `tool/sheet.dart` has `run`, and `integration_test/main_loop.dart` has `mainLoopTest`. A module calls them with its provider. `flutter test` takes a file outside `integration_test/` for a host test, so run a module's device test with `flutter drive --target`.

Tests: `test/providers_test.dart` with made-up providers, `test/sheet_test.dart`, `test/titles_test.dart`.

### Batch 2: Song provider seam (done)

No visual change. YouTube works from behind `SongProvider`.

- `lib/core/song_provider.dart`: the contract.
- `lib/core/youtube.dart`: `YoutubeProvider`. Only `lib/main.dart` imports it within `lib/`.
- `lib/core/pipeline.dart`: `prepare` takes a `SongRequest` or an audio file, and owns the audio cache and the order in which recordings are tried. `prepareMatch` does it for a song Shazam named.
- The app keeps the provider, source id, title and link for each Shazam key, in `RecordingStore` since batch 14.
- `SongMatch.link` is the recording Shazam lists. It is only a hint.
- `PrepareCancelled` is thrown once the run was cancelled.

Tests: `test/providers_test.dart` and `test/youtube_test.dart`.

### Batch 3: Design foundations (done)

The pieces the screens are built from. `test/ui.dart` has the helpers for widget tests, and `test/goldens/ui/` the images, which are only compared on Windows. `flutter test --update-goldens` writes them again.

- Bundle Archivo as an asset, with its licence file registered in `LicenseRegistry`. Nothing is fetched at run time. Set width through `FontVariation('wdth', ...)`.
- `lib/app/theme.dart`: neutrals, chord colours and text styles from the tables above. `chordInk` gives a label's fill, letters and outline.
- `lib/app/widgets/`: primary and outlined buttons, back button, radio row, segmented switch, step row, bar cell, song strip (runs of chord colour with a playhead) and petal wheel.
- Petal wheel: 12 petals of 30 degrees in a 350 unit box, inner radius 64, gap 2.2. Outer radius is 172 for natural notes and 126 for the rest.
- `ChordText` and `fitChord`: a chord as large as its box allows, filled or outlined.
- App name "Jazam", the petal wheel as launcher icon (written by `tool/icon.py`), and a `#12141A` splash with no white flash.
- The app stays upright, except on Play along since batch 11.

Tests: the fill for all 24 triads, `A7sus4`, `F#m7`, `G/B`, `Bdim` and `N`. Golden images for the widgets.

### Batch 4: Start and Listening (done)

- `lib/app/home.dart` shows one of `lib/app/screens/`, picked by `Session.phase`. The system back gesture does what the on-screen button does.
- **Start:** wordmark, Storage button, a 382 px petal wheel with natural notes named, and a 128 px "Listen" disc. Below: "Play a song near your phone. Get its chords, in time with the music." and "Start from a link or a file".
- **Listening:** a seconds count in the wheel, a status line, three bars for the tries (5, 3 and 4 parts wide) and Stop. Copy: "Only a fingerprint of the sound is sent to name the song. The audio stays on your phone."
- `identify()` reports `IdentifyProgress`: what it is doing and on which attempt. `listeningStatus` writes the words. The seconds come from the audio in `MicCapture`, so they go on during a lookup.
- The petals follow the room: `lib/core/room_pitches.dart` gives 12 pitch-class levels from the newest half second, 8 times a second. Outer radius runs from 70 to 172.
- The mockup ends at 12 seconds, but `identify()` goes on to 54. After the third try the three bars stay full, and the status reads "Still listening".
- The run log leaves the screen. `Session.log` stays for `debugPrint` and the integration test.

Tests: progress events against a fake `ShazamClient`, and the status text for each.

### Batch 5: Getting the chords (done)

- "Found after 8 seconds", the song title at 84 px, then the artist. Long titles shrink to three lines at most.
- A 104 px song strip, uncovered from the left as work gets done, with a playhead at the live position. That position runs from Shazam's offset, which is known before the download starts.
- The strip is empty until the beats are found. It then shows the chords decoded from the recording, and the placed ones once they are ready.
- `SongPipeline.prepare` reports a `PrepareStatus`: each step waiting, running, done or skipped, with what is known so far. The analysis sends the duration and the timeline as soon as it has them. `prepareSteps` writes the words:

| Step | Detail when done |
|---|---|
| Recording downloaded | From YouTube (the song provider's name). Batch 14 adds "deleted after 1 day", from the Storage setting |
| Chord sheet found | provider name, credit, capo |
| Beats and key found | 117 BPM, A major |
| Placing the chords | Matching the sheet to every beat |
| Join the song | You come in wherever it is by then |

- Without a chord provider, the second step is left out. When the provider has no sheet, it reads "No chord sheet found". In both cases the fourth step reads "Working out the chords", with "Listening to every beat of the recording".
- The download and the lookup run side by side, so either can finish first. The order on screen is fixed.

Tests: step order with a sheet, without one, and with a failed lookup.

### Batch 6: Play along (done)

- **Header** on the chord colour: back, title, "artist · key · BPM", and an "In sync" pill with a `#6FE986` dot. Status bar icons switch between dark and light with the colour.
- **Now** fills the chord area, which is 540 of 844. **Next** is a panel at its foot that grows as the change nears:

| Beats left | More than 4 | 4 | 3 | 2 | 1 |
|---|---|---|---|---|---|
| Height | 122 | 150 | 182 | 220 | 262 |

- Changes animate over 160 ms. On the beat where the chord changes, nothing animates.
- Chord size: a single letter uses width 110, anything longer width 62. `fitChord` takes the largest size that fits the free height (capitals are 0.7 of the size) and the free width, 400 at most for a single letter.
- On a chord area shorter than 540, the panel shrinks with it. After the last chord there is no panel.
- Under it: the section name and "Bar 34 of 88", then two rows of four bars. Bars are 54 high and split when the chord changes inside them. The current bar has a double ring and one tick per beat. Tapping a bar says the song is there.
- A 22 px song strip with a playhead, then the time and the total.
- Controls, 50 high: the written / sounding switch, the diagram button and Chart.
- Switch labels: "Capo 2" when the sheet has a capo. A sheet with no capo can still sound in another key, so it then reads "As written". No switch when there is only one chord set.
- `LiveModel` gains bars, sections and beats per bar for the view. Section names come from `sectionWalk` in `align.dart`, carried on `Alignment`. Where the sheet does not cover the recording it reads "No chords". Without a sheet there is one section, "Whole song".
- With one chord set there is no switch, and Chart takes the whole row.

Keep the `current-chord` and `next-chord` keys, which the tests use. Tests: panel heights by beats left, split bars, 3 beats in a bar, and tap to resync, in `test/play_along_test.dart`.

### Batch 7: Staying in time (done)

- **Lost the song** shows when `SyncTracker.locked` turns false, 15 seconds after the last match. The background goes dark, chords and bars turn to outlines, and the pill reads "Listening" with a `#F9C206` ring.
- "Last heard 18 seconds ago. Still counting." sits under the header. "Set the timing by hand" takes the place of the switch.
- The screen returns to normal by itself at the next match.
- `SyncTracker.sinceHeard` counts from the end of the audio of the last match that agreed, or of Shazam's clip. A manual fix moves the position but does not count as hearing the song, so the screen stays as it is until the next match.
- **Fix the timing** (`fix_timing.dart`) slides over Play along, opened from the pill or that button. Going back closes it first.

| Control | Uses |
|---|---|
| Tap when this chord starts: Previous / Next | `prevChord`, `nextChord` |
| Where the song is: − 1 s / + 1 s | `seek` |
| Show chords later or sooner: − 25 ms / + 25 ms | `nudge` |

- The label on "Previous" must match what `prevChord` does. Within a second of a chord's start it goes one further back, so both read `LiveModel.prevTarget`.
- The line under the title says when the song was last heard and how strong the match was, from `Match.confident` and its votes.

Tests: lost and found again, a manual fix while lost, and the "Previous" label on both sides of the one-second limit.

### Batch 8: Full chart (done)

`lib/app/screens/chart.dart`, over `LiveModel.chart`. Screens opened from another one are routes of the `Navigator`; `Home` closes them when the session moves on. The bars are `BarGrid`, shared with Play along.

- Header: back, title, "A major · 117 BPM · 4 beats a bar", and a button to Chord settings.
- **That button is the only way into Chord settings**, so it always shows. It reads "Capo 2" when the sheet has a capo, else "Chords".
- Sections with name and start time, four bars a row, 44 high. A label shows at the start of a row, on a change, and on the current bar.
- A section begins at the bar nearest to where the sheet's walk enters it. Without a sheet there is one section, "Whole song".
- The chart follows the song until the user scrolls, then again after 4 seconds. Tapping a bar resyncs.
- A 92 px footer shows now and next, with the bar and time. It leads back to Play along.

Tests: labels and section splits, and follow and pause.

### Batch 9: Chord settings (done)

`lib/app/screens/chord_settings.dart`, with `Session.useSource`, `useBeatsPerBar` and `showSounding`.

- `lib/core/settings.dart`: one JSON file in the app's support folder so that clearing the cache keeps it. It holds the chord source, written or sounding, diagrams and retention.
- **Take them from:** "The recording itself", with "Worked out on this phone. Major and minor chords only.", and one option per provider with its name, description and notice. Without a provider the section is left out, as it would have one choice.
- **Use a different sheet** opens "Pick the recording" with the current one filled in.
- **Show them as:** "Shapes with capo 2" or "Sounding chords", each with a preview of the song's chords. With the recording as source, "Chords in this song" takes its place.
- The capo switch on Play along and "Show them as" are the same saved setting.
- A provider that has nothing for the song says so under its name, and the chords come from the recording.
- **Diagrams:** Off, Guitar or Bass.
- **Beats in a bar:** 4 or 3. It starts from the alignment's own answer, is kept per song, and moves the bar lines with `barAlignedBeats`.
- A change applies to the song being played. `SongPipeline.place` places the chords again from the timeline and the cached sheet, with no new download, and keeps the same `SyncTracker` so the position holds.

Tests: settings survive a restart, a missing provider falls back, and a source change keeps the position.

### Batch 10: Chord diagrams (done)

- `lib/core/shapes.dart`, plain Dart. The mockup has 13 guitar shapes and real songs need far more. The open shapes are written out, and the rest are movable shapes with the root on the E, A or D string.
- They cover major, minor, 7, maj7, m7, 6, m6, 9, add9, sus2, sus4, 7sus4, 5, dim, m7b5, dim7 and aug, on all 12 roots. A slash chord uses its plain shape. An unknown chord shows its name and no diagram.
- Bass: root on the E string up to the fourth fret, else on the A string. Then the third, fifth and octave closest to the hand. Take the tones from `Chord.intervals`, so sus and diminished chords come out right.
- Drawn with `CustomPainter` in a 114 x 134 box: 4 frets, nut, open and muted marks, barre, finger numbers (note names on bass), and the fret number when it starts higher up.
- With diagrams on, the next panel heights are 176, 196, 214, 232 and 250. Diagrams are at most 200 high and the beat count moves to the lower left.
- The button on Play along shows or hides them. With diagrams off in settings, the button is hidden. Choosing an instrument shows the diagrams at once.
- Bass always shows sounding chords, so it has no switch.

Tests: every shape sounds all the chord's notes (the fifth may be missing from a chord with four or more) and no other, stays within four frets, and can be fingered.

### Batch 11: Music stand (done)

- Landscape on Play along. Now is on the left, Next is a panel on the right that widens: 250, 290, 335, 380 and 430. With diagrams: 310, 334, 358, 380 and 400.
- The chord area is 312 of 390, over one row of eight bars, 46 high. Side margins are 44, or the cutout if larger.
- The header has title, key, BPM, the diagram button and the "In sync" pill. There is no back button, chart or switch, so back is the system gesture. Lost the song uses the same outlines.
- "Last heard 18 seconds ago. Still counting." then takes the place of artist, key and BPM.
- The other screens stay in portrait. So does Play along while Fix the timing is open.

Tests: both sizes at each beat count, and a turn of the phone in the middle of a song.

### Batch 12: Link or file (done)

`lib/app/screens/pick_recording.dart`, `Session.start` for a new song and `Session.change` for the one being played.

- "Pick the recording": a link field labelled as in Song providers above, or "Choose an audio file instead", then Artist and Song. "Chord sheet link" is optional and shows only with a provider. "Get the chords" starts.
- Checks: `accepts` of the song providers for the song link, and of the chord provider for the sheet link. Empty names are filled from `SongSource.title` by `splitTitle`.
- `Session` gains a start that skips Shazam. There is no offset, so `LiveState.known` is false until the first fingerprint match, or until the user sets the timing by hand. Until then Play along shows the first chord hollow, counts nothing, and says "Play the song. The chords start when Jazam hears it."
- It works without the microphone too. Play along then says "The microphone is off. Set the timing by hand."
- An artist and song without a link or a file are searched for.
- "Use a different sheet" in Chord settings opens the same screen for the current song. With the same recording only the sheet changes (`SongPipeline.placeSheet`), and one that cannot be read or does not fit leaves the chords as they are.
- A chord sheet link also chooses its provider as the source of chords.
- The file picker needs a new package (`file_selector`, from the Flutter team). A picked file is analysed from a copy in the cache, under its `file-` recording id.

Tests: every combination of fields, a bad link, and a lock without a first anchor.

### Batch 13: When something goes wrong (done)

`lib/core/failure.dart` types what went wrong, and `lib/app/screens/failures.dart` has a screen for each.

| Screen | When | Actions |
|---|---|---|
| Microphone off, "Let Jazam hear the room" | no permission | Turn on the microphone; Start from a link instead |
| Song not recognised, "No match for this one" | `identify()` gave up | Listen again; Start from a link or a file |
| Download failed, "The chords need a recording" | `SongUnavailable`, or no provider found the song | Find another upload; Use my own link or file |
| No chord sheet, a note on Play along | a provider was asked and nothing fitted | Choose a chord sheet |

- Once Android stops showing the permission dialog, "Turn on the microphone" opens the app's settings page.
- "Jazam listened for 54 seconds" uses the real time.
- "Find another upload" searches again, with the recordings that failed in `SongRequest.skip`. The app already tries one search by itself first.
- Download failed says "to time the sheet and follow the room" with a sheet, else "to work out the chords and follow the room".
- "No sheet fits this recording. These chords were worked out from the sound." shows only when a provider was asked. A user who chose the recording sees no note.
- The mockups do not cover these, so they use the layout of "No match": "No connection" when nobody could be reached, "Nothing to hear" when the room was silent, and "Something went wrong" for the rest.
- `identify()` stops after the third try when none got through, instead of after 54 seconds.
- A retry keeps the place in the song that Shazam gave.
- The note about the sheet shows upright only. On a music stand there is no room for it.

Tests: each failure leads to its screen, and each action to the right place.

### Batch 14: Storage (done)

`lib/core/recordings.dart` (`RecordingStore`) and `lib/app/screens/storage.dart`.

- A record per recording in `recordings.json`: id, title, source, download time and the songs it was used for. It takes over from `songs.json`. Sizes are read from the files (audio, timeline, sheets).
- The record is written before the audio is in place, and goes last, so a delete that was interrupted is finished at the next check.
- What the user set for a recording, its beats in a bar, goes with it.
- Choosing a shorter time deletes at once. Only "Delete all now" asks first.
- **Delete recordings:** When I leave the song, After 1 day (the default), After 1 week, After 1 month. Time counts from the download. Hearing a song again does not extend it.
- Deletion happens only while the app runs; there is no background job. It checks at launch, on return to the foreground, and when a song is left. The song being played is never deleted.
- The total, "3 recordings. The next is deleted in 5 hours.", and "Delete all now". When empty: "Nothing is saved." and "Listen to the room".
- The dialog: "Delete all recordings?", "Delete 119 MB" and "Keep them". Chords, timing and sheets go too.
- Files from older versions with no record are deleted at the first launch.

Tests: each retention choice with a fake clock, the total, and an interrupted delete.

### Batch 15: Open source release

- [ ] Settle the open decisions below.
- [ ] Add a licence, third-party notices and a real README.
- [ ] Check that `docs/EXTERNAL_PROVIDERS.md` still matches the two contracts.
- [ ] Cut this roadmap down to what is still ahead, or remove it.
- [ ] Set up release signing. Release builds use the debug key today.
- [ ] Check that `test/goldens/local/`, `external/` and `.claude/` are not in the commit.
- [ ] Check that no file, commit message or string in the open APK names an outside chord service.

## Open decisions

| Decision | Why it matters | Needed by |
|---|---|---|
| Keep the YouTube download and Shazam's unofficial endpoint in the open package? | Both stay for now, because the app needs them to name and follow a song. They may break those services' terms. Confirm before publishing. YouTube can move to `external/` as a `SongProvider`, but Shazam has no seam yet. | 15 |
| If YouTube moves out, where does its package go? | A module cannot add packages, and YouTube needs `youtube_explode_dart`. Either it stays in the app's `pubspec.yaml` unused, or the module carries a copy of its source. | 15 |
| Which licence? | `shazam.dart` cites SongRec and shazamio. SongRec is believed to be GPL-3. Check whether any code was taken from it, as that would limit the choice. | 15 |
