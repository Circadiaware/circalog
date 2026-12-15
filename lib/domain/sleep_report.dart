import 'event.dart';
import 'instant.dart';
import 'interruption.dart';
import 'stage.dart';

typedef SleepRange = ({DateTime start, DateTime end});

/// One recorded session, never the gap between linked sessions. Share its UTC cuts across the dial, trend, type/tag summaries and wake comparisons.
final class SleepReport {
  SleepReport._(
    this.onset,
    this.wake,
    this.inBed,
    this.spans,
    this.gaps,
    this.unplaced,
  );

  final Instant? onset;
  final Instant? wake;
  final Duration? inBed;
  final List<SleepRange> spans;
  final List<SleepRange> gaps;
  final Duration unplaced;

  Duration? get asleep {
    if (onset == null ||
        wake == null ||
        unplaced != Duration.zero ||
        wake!.utc.isBefore(onset!.utc)) {
      return null;
    }
    return spans.fold<Duration>(
      Duration.zero,
      (sum, span) => sum + span.end.difference(span.start),
    );
  }

  factory SleepReport.from(
    EventRecord event, {
    List<EventStage> stages = const [],
    List<Interruption> interruptions = const [],
  }) {
    final times = {for (final stage in stages) stage.kind: stage.at};
    final bed = times[StageKind.inBed];
    final up = times[StageKind.outOfBed];
    // The two-tap endpoints report sleep directly. An endpoint explicitly used for bed alone is not evidence of sleep onset or waking.
    final onset =
        times[StageKind.sleepStart] ??
        (bed?.utc == event.start.utc ? null : event.start);
    final wake = event.end == null
        ? null
        : times[StageKind.wake] ??
              (up?.utc == event.end!.utc ? null : event.end);
    final inBed = bed == null ? null : up?.utc.difference(bed.utc);
    final spans = <SleepRange>[];
    final gaps = <SleepRange>[];
    if (onset != null && wake != null) {
      var cursor = onset.utc;
      final end = wake.utc;
      // As in the diary graph, clip dated gaps to the reported fill. Advance the cursor only forwards so overlapping cuts are never subtracted twice.
      for (final gap in sortInterruptions(interruptions)) {
        if (gap.placementUnknown ||
            gap.start == null ||
            gap.kind != InterruptionKind.awake) {
          continue;
        }
        final start = gap.start!.utc;
        if (!start.isBefore(end)) break;
        var resume = gap.end?.utc ?? end;
        if (resume.isAfter(end)) resume = end;
        if (!resume.isAfter(cursor)) continue;
        if (start.isAfter(cursor)) spans.add((start: cursor, end: start));
        gaps.add((start: start.isBefore(cursor) ? cursor : start, end: resume));
        cursor = resume;
      }
      if (end.isAfter(cursor)) spans.add((start: cursor, end: end));
    }
    return SleepReport._(
      onset,
      wake,
      inBed,
      List.unmodifiable(spans),
      List.unmodifiable(gaps),
      uncertainInterruptionTotal(interruptions),
    );
  }
}
