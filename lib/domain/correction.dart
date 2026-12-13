import 'event.dart';
import 'ids.dart';
import 'instant.dart';
import 'interruption.dart';
import 'stage.dart';

/// The result of planning a start correction. The end is always the stored end;
/// dated gaps keep their own instants and are only classified, never moved.
final class CorrectionPreview {
  const CorrectionPreview({
    required this.newStart,
    required this.end,
    required this.moved,
    required this.anchoredGaps,
    required this.outsideGaps,
    required this.invalidGaps,
    required this.unknownGaps,
    required this.flags,
  });

  final Instant newStart;
  final Instant? end;

  /// Positive when the start moves later.
  final Duration moved;

  final List<Interruption> anchoredGaps;
  final List<Interruption> outsideGaps;
  final List<Interruption> invalidGaps;
  final List<Interruption> unknownGaps;

  /// Non-blocking findings. The correction may still be saved; no gap is
  /// repaired, shifted or deleted because of a flag.
  final List<DiaryIssue> flags;

  Duration? get duration {
    final fixedEnd = end;
    if (fixedEnd == null || !fixedEnd.utc.isAfter(newStart.utc)) {
      return null;
    }
    return fixedEnd.utc.difference(newStart.utc);
  }
}

/// Plans a start correction against the stored gaps. A dated gap is "anchored"
/// when it stays inside the corrected interval; a gap that now falls outside is
/// listed in [CorrectionPreview.outsideGaps] and flagged. An unknown placement
/// carries no instants, so it is neither moved nor flagged as inside/outside.
CorrectionPreview planStartCorrection({
  required EventRecord event,
  required Instant newStart,
  required List<Interruption> interruptions,
}) {
  final end = event.end;
  final anchored = <Interruption>[];
  final outside = <Interruption>[];
  final invalid = <Interruption>[];
  final unknown = <Interruption>[];
  final flags = <DiaryIssue>[];

  for (final interruption in interruptions) {
    if (interruption.placementUnknown) {
      unknown.add(interruption);
      continue;
    }
    final issue = interruption.validate();
    if (issue != null) {
      invalid.add(interruption);
      flags.add(issue);
      continue;
    }
    final gapStart = interruption.start!;
    final gapEnd = interruption.end;
    final startsBefore = gapStart.utc.isBefore(newStart.utc);
    final endsAfter = end != null &&
        gapEnd != null &&
        gapEnd.utc.isAfter(end.utc);
    if (startsBefore || endsAfter) {
      outside.add(interruption);
      flags.add(
        DiaryIssue(
          'gap',
          'The gap ${_gapLabel(interruption)} falls outside the corrected '
          'interval; it was kept at its recorded time.',
        ),
      );
      continue;
    }
    anchored.add(interruption);
  }

  return CorrectionPreview(
    newStart: newStart,
    end: end,
    moved: newStart.utc.difference(event.start.utc),
    anchoredGaps: anchored,
    outsideGaps: outside,
    invalidGaps: invalid,
    unknownGaps: unknown,
    flags: flags,
  );
}

String _gapLabel(Interruption interruption) {
  final start = interruption.start;
  final end = interruption.end;
  if (start == null) {
    return 'with unknown placement';
  }
  final startText = _clock(start);
  if (end == null) {
    return 'from $startText';
  }
  return '$startText–${_clock(end)}';
}

String _clock(Instant instant) {
  final local = instant.local;
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

/// The outcome of importing one interruption from an interchange document.
final class InterruptionImportResult {
  const InterruptionImportResult({this.interruption, this.issue});

  final Interruption? interruption;
  final DiaryIssue? issue;

  bool get isFlagged => issue != null;
}

/// Reads an absolute interruption or converts a relative one. A relative gap
/// carries minutes after the event start; converting it needs the named zone
/// and the recorded offset, so a missing zone is flagged instead of guessed.
InterruptionImportResult interruptionFromInterchange(
  Map<String, Object?> json, {
  required Instant eventStart,
}) {
  final eventId = json['eventId'];
  final id = json['id'];
  if (eventId is! String || id is! String) {
    return const InterruptionImportResult(
      issue: DiaryIssue(
        'interruption',
        'An imported interruption needs its id and eventId.',
      ),
    );
  }
  final kind = InterruptionKind.values.firstWhere(
    (kind) => kind.name == json['kind'],
    orElse: () => InterruptionKind.awake,
  );
  if (json['placementUnknown'] == true) {
    final duration = json['durationMinutes'];
    if (duration is! int || duration <= 0) {
      return const InterruptionImportResult(
        issue: DiaryIssue(
          'interruption',
          'An unknown placement needs a positive duration.',
        ),
      );
    }
    return InterruptionImportResult(
      interruption: Interruption(
        id: InterruptionId(id),
        eventId: EventId(eventId),
        kind: kind,
        placementUnknown: true,
        durationMinutes: duration,
        source: StageSource.import,
      ),
    );
  }

  final startJson = json['start'];
  if (startJson is Map<String, Object?>) {
    final endJson = json['end'];
    return InterruptionImportResult(
      interruption: Interruption(
        id: InterruptionId(id),
        eventId: EventId(eventId),
        kind: kind,
        placementUnknown: false,
        start: Instant.fromJson(startJson),
        end: endJson is Map<String, Object?>
            ? Instant.fromJson(endJson)
            : null,
        source: StageSource.import,
      ),
    );
  }

  final relativeStart = json['startOffsetMinutes'];
  if (relativeStart is int) {
    final zoneName = json['zoneName'];
    if (zoneName is! String || zoneName.trim().isEmpty) {
      return const InterruptionImportResult(
        issue: DiaryIssue(
          'zone',
          'A relative gap needs its named zone; the offset alone is not enough.',
        ),
      );
    }
    final relativeEnd = json['endOffsetMinutes'];
    final offset = json['offsetMinutes'] is int
        ? json['offsetMinutes']! as int
        : eventStart.offsetMinutes;
    final start = Instant(
      utc: eventStart.utc.add(Duration(minutes: relativeStart)),
      offsetMinutes: offset,
      zoneName: zoneName,
    );
    Instant? end;
    if (relativeEnd is int) {
      if (relativeEnd <= relativeStart) {
        return const InterruptionImportResult(
          issue: DiaryIssue(
            'interruption',
            'The relative gap must end after it starts.',
          ),
        );
      }
      end = Instant(
        utc: eventStart.utc.add(Duration(minutes: relativeEnd)),
        offsetMinutes: offset,
        zoneName: zoneName,
      );
    }
    return InterruptionImportResult(
      interruption: Interruption(
        id: InterruptionId(id),
        eventId: EventId(eventId),
        kind: kind,
        placementUnknown: false,
        start: start,
        end: end,
        source: StageSource.import,
      ),
    );
  }

  return const InterruptionImportResult(
    issue: DiaryIssue(
      'interruption',
      'The imported interruption has no dated or relative placement.',
    ),
  );
}

/// A link between two sleep sessions. It records the relationship, not a filled
/// interval: the gap between the earlier end and the later start remains.
final class EventSessionLink {
  const EventSessionLink({
    required this.id,
    required this.earlierId,
    required this.laterId,
  });

  final SessionLinkId id;
  final EventId earlierId;
  final EventId laterId;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id.value,
      'earlierId': earlierId.value,
      'laterId': laterId.value,
    };
  }

  static EventSessionLink fromJson(Map<String, Object?> json) {
    return EventSessionLink(
      id: SessionLinkId(json['id']! as String),
      earlierId: EventId(json['earlierId']! as String),
      laterId: EventId(json['laterId']! as String),
    );
  }
}
