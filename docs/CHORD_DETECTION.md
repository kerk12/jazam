# How Jazam finds the chords and stays in time

Jazam does not work the chords out from what the microphone hears. A phone in a room hears talking, echo and a small speaker, which is a poor start for that. Instead, it finds out which song is playing, gets a clean recording of it, and works the chords out from that. The microphone is then only needed to know where in the song the room is.

```mermaid
flowchart LR
  mic[Microphone] --> name[Name the song]
  name --> rec[Get a recording]
  rec --> chords[Beats and chords]
  rec --> index[Fingerprint index]
  mic --> match[Match the last 8 seconds]
  index --> match
  match --> pos[Position in the song]
  chords --> show[Chord on screen]
  pos --> show
```

The code is in `lib/core`. The numbers below are constants at the top of the files named.

## 1. Name the song

`identify.dart`, `shazam.dart`

The microphone records at 16 kHz, with Android's gain control, noise suppression and echo cancelling off, because they damage music. The last 30 seconds are kept in memory.

After 5 seconds Jazam turns the sound into a fingerprint and sends that to Shazam. If there is no match, it tries again with 8 and then 12 seconds, and after that with the newest 12 seconds, every 6 seconds. It gives up after 10 tries, about 54 seconds. Silent clips are not sent.

Shazam answers with the song and the place in it. Jazam knows when that clip was recorded, so it knows where the song is now, and lets that position run on while it gets the rest ready. Shazam is not asked again.

Shazam also says how much faster or slower the room plays than its own copy. A match that is more than 1% off (`maxSkew`) is not believed, and Jazam keeps listening. The same record plays at the same speed, so another speed means another cut of the song, or now and then another song altogether. Neither could be followed.

A song started from a link or a file skips this step. Its position is unknown until step 5 first hears it.

## 2. Get a recording

`pipeline.dart`

A song provider searches for a recording, by default on YouTube. Uploads whose title says live, cover, karaoke, remix and the like are passed over there, unless the song is called that itself. Shazam lists a video for the song as well, but that is often a live take or a cover, so it is used only when the search finds nothing.

The phone decodes the recording, and two things are made from it: the chords on a beat grid (steps 3 and 4) and an index to follow the song with (step 5). The analysis is kept with the recording, so the next time is faster.

### Check it against the room

`roomHas` in `tracker.dart`

Step 5 can only follow the recording that the room plays, and a search can still bring another one. So the index is made first, and the last 24 seconds from the microphone are looked up in it, as three clips of 8 seconds. One confident match is enough.

- **Heard:** the recording is analysed and used. It is also remembered for this song, and taken next time without a search.
- **Not heard:** Jazam searches for the next upload, and tries up to 3 (`maxUploads`). If none is heard, it uses the first one.
- **Too quiet to tell:** the recording is used, but not remembered.

A remembered recording is checked like any other, and forgotten when the room does not play it. A link or a file from the user is never checked or swapped.

## 3. Find the beats and the notes

`timeline.dart`, `dsp/`

This step turns the recording into a *timeline*: when each beat falls, and which notes sound during it. It works on mono audio at 22,050 Hz. Spectra are taken over 2048 samples (93 ms), every 512 samples (23 ms), which gives about 43 frames a second. Beats are placed on these frames.

### Split the sound

`separate.dart`

In a spectrogram, with time going right and pitch going up, a held note is a horizontal line and a drum hit is a vertical one. A median filter keeps what continues in its direction and drops the rest, so two of them tell the two kinds of sound apart:

- along time, over 31 frames (0.7 s): keeps held notes, *h*
- along pitch, over 31 frequency bins (330 Hz): keeps drums and attacks, *p*

Each cell of the spectrogram then goes to the harmonic part in the share h² / (h² + p²), and to the percussive part for the rest. The beats come from the percussive part, the notes from the harmonic part.

### Find the beats

`beat.dart`

1. **Onsets.** The percussive part is divided into 128 bands, spaced the way we hear pitch. For each frame, the rises in level (in dB) are averaged over the bands. Falls do not count. The result is a curve with a spike wherever something is struck.
2. **Tempo.** If the curve is shifted by exactly one beat, its spikes line up with themselves again. Jazam measures how well it lines up for every shift, in windows of 8 seconds, and averages that over the song. One, two and four beats all line up, so the answer is ambiguous. To settle it, a tempo loses points the further it is from 120 BPM, counted in octaves: 60 and 240 lose the same.
3. **Beats.** A search over the whole song picks the series of beats that has the most onset strength under it while keeping an even pace. A gap between two beats costs `100 x ln(gap / expected gap)²`. A gap that is 5% off costs 0.24, one that is 20% off costs 3.3. So the beats can follow a drummer who drifts a little, but do not leap to every off-beat hit.
4. **Ends.** Weak beats at the start and the end are dropped, such as those in a fade-out.

If fewer than 8 beats are found, a fixed grid of 120 BPM takes their place.

### Measure the notes

`cqt.dart`

1. **Tuning.** Not every recording is tuned to A = 440 Hz. Jazam finds the clear pitches between 150 and 4000 Hz, and sees how far most of them are from the nearest step of the scale (in thirds of a semitone). The whole scale is then moved by that much.
2. **Constant-Q transform.** An ordinary spectrum has bins of equal width in Hz, which is too coarse for low notes. This one has 36 bins in every octave, three to a semitone, over seven octaves from C1 (33 Hz).
3. **Chroma.** The bins of the same note are added up over all octaves. That leaves 12 numbers per frame, one each for C, C#, D and so on, scaled so that the strongest is 1.
4. **One chroma per beat.** For each note, the median over the frames of the beat. A note that sounds for less than half of the beat mostly disappears, and so do short glitches.

Chroma forgets the octave on purpose: a C chord is a C chord wherever it is played. The price is that C and C/E look almost alike.

### Estimate the key

Music theory has measured profiles of how much each note of the scale is used in major and in minor keys (Krumhansl). Jazam averages the chroma over the song, compares it with the profile of all 24 keys, and takes the one that correlates best. The key is shown on screen, and it helps to choose chords below.

## 4. Find the chords

There are two ways. Without a chord provider, only the first is used.

### From the recording alone

`chords.dart`, `viterbi.dart`

**Compare each beat with every chord.** There are 24 templates, a major and a minor chord on each of the 12 notes. A template has 1 for the root, 1 for the third, 0.8 for the fifth, and 0 for all other notes. The score is the *cosine similarity* between template and chroma: 1 when they have the same shape, 0 when they have no note in common.

An example, with a beat where someone plays G (the notes G, B and D):

| Note | C | C# | D | Eb | E | F | F# | G | Ab | A | Bb | B |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Chroma | 0.2 | 0.1 | **0.8** | 0.1 | 0.3 | 0.1 | 0.2 | **1.0** | 0.1 | 0.2 | 0.1 | **0.7** |

| Chord | Similarity | Probability |
|---|---|---|
| G | 0.93 | 99.0% |
| Em | 0.74 | 0.8% |
| Bm | 0.66 | 0.1% |
| Gm | 0.69 | 0.1% |

**Turn scores into probabilities.** The probability grows with `exp(25 x similarity)`, so a small lead in similarity becomes a clear one. The six major and minor chords that belong to the key keep their value, and all others are multiplied by 0.3. That is why Gm ends up below Bm in the example, although it is more similar: the key is G major. A chord from outside the key can still win, if it is about 0.05 more similar.

**Silence.** A beat more than 35 dB below the loudest beat of the song gets "no chord".

**Find the best sequence.** Choosing the best chord for each beat on its own would flicker, as one loud melody note can tip a beat. Instead, a Viterbi search finds the sequence of chords that is most likely as a whole. From one beat to the next, a chord stays with a probability of 0.7. The other 0.3 is shared by the 24 other states.

In terms of similarity, a change costs about 0.16. To slip in another chord for a single beat takes two changes, so it must be better by 0.32 on that beat. If the other chord lasts four beats, 0.08 on each is enough. Real changes last, so they get through, and flicker does not.

**What it cannot do.** It only knows major and minor. G7 shows as G, and Gsus4 as whichever chord is closest. Bass notes, as in G/B, are not shown.

### From a chord sheet

`align.dart`, `vocab.dart`

A sheet from a chord provider has better chords, but says nothing about when they are played. It usually does not even list all of them: a chorus is written once and played three times, and the solo is missing. The task is to find the walk through the sheet that best explains the sound.

**Score the chords.** Every chord on the sheet gets a template as above. Sevenths, ninths and other added notes count 0.5, and the bass note of a slash chord adds 0.3. On each beat a chord scores

```
25 x (its similarity - the similarity of the best major or minor chord)
```

So 0 means "as good as any simple chord", and a wrong chord scores far below that. A chord with a seventh can score above 0, when the seventh is really heard.

**Walk through the sheet.** A Viterbi search goes over all beats and all chords of the sheet, and finds the walk with the highest total. Each move has a price:

| Move | Cost |
|---|---|
| to the next chord | 0 |
| skip one chord | 4 |
| from the end of a line back to its start | 8 |
| from the end of a section to the start of any section, also the same one | 8 |
| begin the song at another section than the first | 4 |
| stop following the sheet at the end of a section | 4 |
| stop following the sheet anywhere else | 8 |
| start again from any section after that | 0 |

And each time a chord is played, its length has a price too:

| Length | Cost |
|---|---|
| whole bars | 0 |
| half bars (only with 4 beats in a bar) | 1.5 |
| anything else | 4 |
| each time it goes on beyond 32 beats | 2 |

A price of 8 equals a similarity that is 0.32 better on one beat, or 0.02 better on each of 16 beats. So the walk jumps when a whole section fits better elsewhere, not because of a single odd beat.

While it is off the sheet, the walk shows no chord. That costs nothing in silence, and 6.25 a beat when there is sound, the same as a chord with a similarity 0.25 too low. It is the way through a solo with other chords, or talking before the song.

**Find the key.** A sheet with a capo on fret 2 has G where the recording has A, and some sheets are in another key altogether. The search is run for all 12 transpositions and the highest total wins. The one that the sheet's capo predicts gets 0.25 extra per beat, enough to decide between two that are nearly equal. Jazam then knows both sets of chords: the shapes as written, and the chords as they sound.

**Find the meter.** That search assumes 4 beats in a bar. For the winning transposition it is repeated with 3, where the lengths of whole bars are different, and the better one is kept.

**Check the result.** A sheet can be for another song or another version, and the search always finds *some* walk. The sheet is used only when both of these hold:

- It gives a chord to at least 60% of the beats that are not silent.
- On those beats, its chords are on average at most 0.08 less similar than the best major or minor chord.

Otherwise the chords come from the recording alone, and Play along says that no sheet fits.

The walk also tells which section is played when. That gives the chart its headings: "Verse 1", "Chorus 1" and so on, with repeats in place.

### Bars

The beat tracker finds beats, but not which of them is the first of a bar. Most chords change there. So Jazam counts the changes on every 1st, 2nd, 3rd and 4th beat, and starts the bars at the one with the most. Any beats before the first full bar are left out of the bar grid.

The sheet decides between 3 and 4 beats in a bar. Without a sheet it is 4. The user can change it in Chord settings, which moves the bar lines but not the chords.

## 5. Stay in time

This takes three parts: one that finds a few seconds of room sound in the recording, one that keeps the position between those finds, and one that knows exactly when each sound was heard.

### Match the room with the recording

`fingerprint.dart`

The method is called landmark fingerprinting, and is the one Shazam made famous. Here it searches only one song, on the phone.

**Peaks.** Both sounds are brought to 8 kHz mono, about the range that a phone's microphone and a small speaker share. A spectrogram is made from 512 samples (64 ms) at a time, every 128 samples (16 ms).

- The average level of each frequency is subtracted first. A boomy room or a tinny speaker then gives the same peaks as the recording.
- Everything below 125 Hz is ignored, as it is mostly rumble.
- A peak is a point that is the strongest within about 200 Hz above and below, and 80 ms before and after.
- The 32 strongest of each second are kept, so quiet passages get their share too.

Noise and echo add peaks and hide some, but the strongest ones of the music mostly survive.

**Hashes.** One peak says little, as the same note comes back all the time. Pairs say more. Each peak is paired with up to 10 later ones, from 32 ms to 1.5 s after it and within about 1000 Hz. A pair becomes one number, the hash, made of:

- the frequency of the first peak
- the step in frequency to the second
- the time between them

None of these depends on where in the song the pair is, so the same music gives the same hash in the room and in the recording. The index of a song is a sorted list of its hashes, each with the time of its first peak. For a song of 3 minutes that is up to some 58,000 hashes.

**Votes.** Every 2 seconds, the last 8 seconds from the microphone are turned into hashes too, and each is looked up. When a hash is found, the time in the recording minus the time in the clip says where the clip would start:

| Hash | Time in the clip | Time in the recording | The clip starts at |
|---|---|---|---|
| A | 1.20 s | 63.20 s | **62.00 s** |
| B | 2.75 s | 64.75 s | **62.00 s** |
| B again, in a later verse | 2.75 s | 121.30 s | 118.55 s |
| C, a chance hit | 4.10 s | 20.90 s | 16.80 s |
| D | 6.32 s | 68.32 s | **62.00 s** |

Right hits all vote for the same start, and wrong ones are scattered. The start with the most votes is the answer. Votes in neighbouring steps of 16 ms are counted together, and their average gives a position that is finer than one step.

**Whether to believe it.** The votes are compared with the best start that is more than half a second away:

| The match is | Votes needed | Compared with the best other place |
|---|---|---|
| anywhere in the song | 12 | 2 times as many |
| within 1 s of the expected position | 7 | 1.5 times as many |

**Repeated parts.** Some songs copy a chorus or a loop exactly, and then several places get equally many votes. The one near the expected position is preferred, if it has at least 12 votes and at least half as many as the best place in the song. The table above still applies after that, so a match with an equally good copy elsewhere is not believed. The effect is that the song does not jump to the copy. The position runs on, until something comes that is played only once.

### Keep the position

`tracker.dart`

The tracker holds one fact, the *anchor*: "the song was at position P at time T". A recording plays at a steady speed, so the position at any moment is

```
position = P + (now - T)
```

This needs no sound at all, so the chords keep moving smoothly while people talk over the music. Matches only correct it. What a match does depends on how far it is from the expected position:

| The match says | What happens |
|---|---|
| within 0.25 s | the position moves half of the way |
| further off | nothing yet. If the next match agrees with it to within 0.25 s, the position jumps there |
| nothing clear | the position runs on, and a jump that was waiting is forgotten |

**Small errors.** For example, the anchor says 30.0 s at time 100. At time 102, a match says 32.1 s where 32.0 was expected. The position becomes 32.05. Going only half of the way evens out the small errors of single matches, and the display never makes a visible jump. An error that is real is still mostly gone after a few matches: 0.2 s becomes 0.1, then 0.05, then 0.025.

**Skips.** Someone jumps from 0:40 to 1:20. The 8 seconds that are matched now hold a bit of both places:

1. At first the old place still has most of the votes, and nothing changes.
2. When both have a similar share, the match is not clear. The position runs on.
3. Once the new place has more than twice the votes of the old one, the match is believed, but it is far from the expected position, so it waits.
4. Two seconds later the next match agrees, and the position jumps.

In a simulation with two recordings, with and without added noise, this usually took 6 to 10 seconds, typically about 8. In 9 of 160 skips, all in the same song, the new place had not been found after 30 seconds. Shorter clips or no second match would make it faster, but then a single wrong match could throw the song to another verse.

**Pauses.** The app cannot tell a pause from a quiet passage, so it goes on counting. When the music returns, it is behind the expected position, and the same steps apply. After a long pause there is no old music left in the clip. In the same simulation, a pause of 20 seconds was usually made up for 3 to 10 seconds after the music came back.

**The first match.** When the position is not known at all, after a start from a link or a file, there is nothing to compare with. The first match that is believed sets the position. It takes at least 4 seconds of sound.

After Shazam, there is a position, but Shazam measures it in its own copy of the song. The recording may have a longer silence or intro. So as soon as the recording is ready, the last 16 seconds from the microphone are matched at once, as two clips of 8 seconds. The microphone has been on all along, so they are already there. If both clips agree on another position, the jump happens before the first chord is shown.

**Lost.** After 15 seconds without a match that agrees, the song counts as lost. The chords turn to outlines and keep counting, and return to normal once the song is heard again. Only the song itself can end this, not a correction by hand.

### Know when a sound was heard

`capture.dart`

A match says where the song was when the clip *began*, so the time of that moment has to be known. If it is 100 ms off, so are the chords.

Android hands over sound in blocks, and does so late when the phone is busy. Taking the time of arrival would put that jitter into the position. Instead, each block gives an estimate of when the very first sample was recorded: the time of arrival, minus the length of all sound so far. A block can come late but never early, so the *earliest* estimate is the best one. All other times are counted from it, sample by sample.

The clock of the sound hardware and that of the phone do not run at exactly the same speed. To follow that, the estimate may slip later by up to 1 ms per second.

What this cannot see is a delay that is always the same, such as inside the microphone. "Show chords later or sooner" corrects that by ear.

### Corrections by hand

In Fix the timing, or by tapping a bar, the user sets the anchor. The position moves at once, and later matches correct it as usual. If the user is wrong and the song is heard clearly, it jumps back after two matches.

"Show chords later or sooner" is different. It shifts only the display, in steps of 25 ms, and leaves the position alone. It stays while the song plays.

## 6. Show it

`live.dart`

About 30 times a second, Play along asks the tracker for the position and looks up the beat, the chord, the next chord and the beats until it changes.

## Where it falls short

- **Live versions and covers.** Jazam follows one particular recording. A band in the room does not match it, and Shazam often does not know it.
- **Another edit of the song.** When the room plays a version with a longer intro or a cut, Jazam has to jump at each difference.
- **A room too noisy to check.** When no upload is heard in the room, Jazam uses the first one it found. That may be another version, which Play along then never hears.
- **Changed speed or pitch.** The hashes no longer match when the song is played clearly faster, slower or in another key.
- **Loops.** When parts of a song are exactly the same sound, it can pick the wrong one until something different plays.
- **Beats.** The tracker can settle on half or double the tempo, and struggles with rhythm that is free or changes often.
- **Chords.** Dense or distorted music blurs the chroma, and so the chords found from the recording alone.

## Check a change

| Part | Tests |
|---|---|
| Naming | `identify_test.dart`, `shazam_golden_test.dart` |
| Choosing the recording | `providers_test.dart`, `titles_test.dart`, `tracker_test.dart` |
| Beats, notes and chords | `timeline_golden_test.dart` |
| Chord sheets | `align_test.dart` |
| Matching | `fingerprint_test.dart`, `sync_golden_test.dart` |
| Position | `tracker_test.dart` |

The golden tests compare with a Python prototype built on librosa. They need recordings that are not in this repo, and skip without them. To see the chords of a song without a phone, run `dart run tool/sheet.dart <link or search words>`.

To check the whole loop without a phone, run `dart run tool/room.dart <link or audio file>`. It plays the song as the room, asks Shazam, and prints the uploads that were tried and how well the place was kept to the end. `--noise 0` adds a small speaker, echoes, and noise as loud as the music.
