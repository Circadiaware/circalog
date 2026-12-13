import 'event.dart';
import 'ids.dart';
import 'instant.dart';
import 'stage.dart';

/// How a recorded gap is described. An awake span and two sleep spans describe
/// the same interruption; the second form is normalized by
/// [Interruption.fromSleepSpans] and never stored as two records.
enum InterruptionKind { awake, sleep }

/// One interruption inside an interval event. A dated interruption keeps its
/// own start and end instants; an unknown placement keeps only a labelled
/// duration and deliberately has no fictional notch. A null end means the
/// interruption is still open because sleep has not resumed.
final class Interruption {
  const Interruption({
    required this.id,
    required this.eventId,
    required this.kind,
    required this.placementUnknown,
    this.start,
    this.end,
    this.durationMinutes,
    this.source = StageSource.manual,
  });

  final InterruptionId id;
  final EventId eventId;
  final InterruptionKind kind;

  /// True for "about 20 min" with no recorded placement. In that case [start]
  /// and [end] are null and [durationMinutes] carries the labelled duration.
  final bool placementUnknown;

  final Instant? start;
  final Instant? end;

  /// Duration only for an unknown placement; null for a dated interruption.
  final int? durationMinutes;

  final StageSource source;

  /// A dated interruption without an end is still running.
  bool get isOpen => !placementUnknown && start != null && end == null;

  bool get hasKnownPlacement => !placementUnknown && start != null;

  Duration? get knownDuration {
    final from = start;
    final to = end;
    if (from == null || to == null) {
      return null;
    }
    return to.utc.difference(from.utc);
  }

  /// What the person sees: the dated span's duration or the labelled duration.
  Duration get labelledDuration {
    final known = knownDuration;
    if (known != null) {
      return known;
    }
    return Duration(minutes: durationMinutes ?? 0);
  }

  /// Normalizes two sleep spans into the awake gap between them. The resulting
  /// row is one interruption from the end of the first sleep span to the start
  /// of the second; no time is filled or invented.
  factory Interruption.fromSleepSpans({
    required EventId eventId,
    required Instant sleepEnd,
    required Instant sleepStart,
    StageSource source = StageSource.manual,
  }) {
    if (!sleepStart.utc.isAfter(sleepEnd.utc)) {
      throw ArgumentError('The second sleep span must start after the first.');
    }
    return Interruption(
      id: InterruptionId(newId()),
      eventId: eventId,
      kind: InterruptionKind.awake,
      placementUnknown: false,
      start: sleepEnd,
      end: sleepStart,
      source: source,
    );
  }

  DiaryIssue? validate() {
    if (placementUnknown) {
      if (start != null || end != null) {
        return const DiaryIssue(
          'interruption',
          'An unknown placement cannot carry start or end instants.',
        );
      }
      if (durationMinutes == null || durationMinutes! <= 0) {
        return const DiaryIssue(
          'interruption',
          'An unknown placement needs a positive duration.',
        );
      }
      return null;
    }
    if (start == null) {
      return const DiaryIssue(
        'interruption',
        'A dated interruption needs a start.',
      );
    }
    if (durationMinutes != null) {
      return const DiaryIssue(
        'interruption',
        'A dated interruption uses its instants, not a duration.',
      );
    }
    final to = end;
    if (to != null && !to.utc.isAfter(start!.utc)) {
      return const DiaryIssue(
        'interruption',
        'The interruption must end after it starts.',
      );
    }
    return null;
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id.value,
      'eventId': eventId.value,
      'kind': kind.name,
      if (start != null) 'start': start!.toJson(),
      if (end != null) 'end': end!.toJson(),
      if (durationMinutes != null) 'durationMinutes': durationMinutes,
      'placementUnknown': placementUnknown,
      'source': source.name,
    };
  }

  static Interruption fromJson(Map<String, Object?> json) {
    final startJson = json['start'];
    final endJson = json['end'];
    return Interruption(
      id: InterruptionId(json['id']! as String),
      eventId: EventId(json['eventId']! as String),
      kind: InterruptionKind.values.firstWhere(
        (kind) => kind.name == json['kind'],
        orElse: () => InterruptionKind.awake,
      ),
      placementUnknown: json['placementUnknown'] == true,
      start: startJson is Map<String, Object?>
          ? Instant.fromJson(startJson)
          : null,
      end: endJson is Map<String, Object?> ? Instant.fromJson(endJson) : null,
      durationMinutes: json['durationMinutes'] as int?,
      source: StageSource.values.firstWhere(
        (source) => source.name == json['source'],
        orElse: () => StageSource.manual,
      ),
    );
  }
}

/// Dated interruptions first, ordered by their start instant; unknown
/// placements follow as labelled durations. The function returns a new list and
/// never changes a recorded instant.
List<Interruption> sortInterruptions(Iterable<Interruption> interruptions) {
  final sorted = interruptions.toList();
  sorted.sort((a, b) {
    final aStart = a.start?.utc;
    final bStart = b.start?.utc;
    if (aStart != null && bStart != null) {
      final byStart = aStart.compareTo(bStart);
      if (byStart != 0) {
        return byStart;
      }
      return a.id.value.compareTo(b.id.value);
    }
    if (aStart != null) {
      return -1;
    }
    if (bStart != null) {
      return 1;
    }
    final byDuration = (b.durationMinutes ?? 0).compareTo(
      a.durationMinutes ?? 0,
    );
    if (byDuration != 0) {
      return byDuration;
    }
    return a.id.value.compareTo(b.id.value);
  });
  return sorted;
}

Duration knownInterruptionTotal(Iterable<Interruption> interruptions) {
  var total = Duration.zero;
  for (final interruption in interruptions) {
    final duration = interruption.knownDuration;
    if (duration != null) {
      total += duration;
    }
  }
  return total;
}

Duration uncertainInterruptionTotal(Iterable<Interruption> interruptions) {
  var total = Duration.zero;
  for (final interruption in interruptions) {
    if (interruption.placementUnknown) {
      final minutes = interruption.durationMinutes;
      if (minutes != null && minutes > 0) {
        total += Duration(minutes: minutes);
      }
    }
  }
  return total;
}

/// Remaining sleep after the dated gaps are cut out. Unknown placements are
/// reported separately and never subtracted by guessing where they belong.
Duration interruptedElapsed(
  Duration total,
  Iterable<Interruption> interruptions,
) {
  final remaining = total - knownInterruptionTotal(interruptions);
  return remaining.isNegative ? Duration.zero : remaining;
}

/// The same calculation for a closed event. An open event has no final duration;
/// the caller passes the elapsed time to [interruptedElapsed].
Duration interruptedSleep(
  EventRecord event,
  Iterable<Interruption> interruptions,
) {
  return interruptedElapsed(event.duration ?? Duration.zero, interruptions);
}
