/// How far getting a song ready has come: what the screen shows while the pipeline works.
library;

import 'chords.dart';
import 'sheet.dart';
import 'timeline.dart';

/// Where one step is.
enum Progress { waiting, running, done, skipped, failed }

/// One look at the steps. The recording and the sheet are fetched side by side, so either can
/// be done first.
class PrepareStatus {
  const PrepareStatus({
    this.artist = '',
    this.title = '',
    this.recording = Progress.waiting,
    this.recordingFrom,
    this.downloaded,
    this.sheetStep,
    this.sheetFrom,
    this.sheet,
    this.beats = Progress.waiting,
    this.duration,
    this.timeline,
    this.chords = Progress.waiting,
    this.segments = const [],
  });

  final String artist, title; // empty until known: a link may only name the song along the way
  final Progress recording;
  final String? recordingFrom; // the song provider's name; null for a file of the user's
  final double? downloaded; // share of the download, 0..1

  final Progress? sheetStep; // null when no chord provider is asked; skipped when it has no sheet
  final String? sheetFrom; // the chord provider's name
  final Sheet? sheet;

  final Progress beats;
  final double? duration; // seconds, known before the timeline
  final Timeline? timeline;

  final Progress chords;
  final List<ChordSegment> segments; // the recording's own chords, then the ones that will be played

  PrepareStatus copyWith({
    String? artist,
    String? title,
    Progress? recording,
    String? recordingFrom,
    double? downloaded,
    Progress? sheetStep,
    String? sheetFrom,
    Sheet? sheet,
    Progress? beats,
    double? duration,
    Timeline? timeline,
    Progress? chords,
    List<ChordSegment>? segments,
  }) =>
      PrepareStatus(
        artist: artist ?? this.artist,
        title: title ?? this.title,
        recording: recording ?? this.recording,
        recordingFrom: recordingFrom ?? this.recordingFrom,
        downloaded: downloaded ?? this.downloaded,
        sheetStep: sheetStep ?? this.sheetStep,
        sheetFrom: sheetFrom ?? this.sheetFrom,
        sheet: sheet ?? this.sheet,
        beats: beats ?? this.beats,
        duration: duration ?? this.duration,
        timeline: timeline ?? this.timeline,
        chords: chords ?? this.chords,
        segments: segments ?? this.segments,
      );
}
