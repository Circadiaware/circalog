import 'event.dart';
import 'ids.dart';
import 'instant.dart';

/// The four optional sleep stages. Their order is fixed; a stage is only ever
/// stored because a person recorded it, never because another endpoint implies
/// it.
enum StageKind { inBed, sleepStart, wake, outOfBed }

/// Where a recorded stage came from. A source describes the observation, not a
/// claim that the stage was detected.
enum StageSource { manual, tap, import }

/// One explicit stage instant with its own UTC time, original offset and named
/// zone. Each stage is independent: changing one never moves another.
final class EventStage {
  const EventStage({
    required this.id,
    required this.eventId,
    required this.kind,
    required this.at,
    required this.source,
  });

  final StageId id;
  final EventId eventId;
  final StageKind kind;
  final Instant at;
  final StageSource source;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id.value,
      'eventId': eventId.value,
      'kind': kind.name,
      'at': at.toJson(),
      'source': source.name,
    };
  }

  static EventStage fromJson(Map<String, Object?> json) {
    final at = json['at'];
    if (at is! Map<String, Object?>) {
      throw const FormatException('Stage JSON needs an instant');
    }
    return EventStage(
      id: StageId(json['id']! as String),
      eventId: EventId(json['eventId']! as String),
      kind: StageKind.values.firstWhere(
        (kind) => kind.name == json['kind'],
        orElse: () => throw const FormatException('Unknown stage kind'),
      ),
      at: Instant.fromJson(at),
      source: StageSource.values.firstWhere(
        (source) => source.name == json['source'],
        orElse: () => StageSource.manual,
      ),
    );
  }
}

/// Validates the recorded order without ever moving a stage. A missing stage is
/// allowed; a stage after the event end or a wake before the end exists is an
/// issue. [event] is optional for pure stage-list checks.
DiaryIssue? validateStageOrder(
  Iterable<EventStage> stages, {
  EventRecord? event,
}) {
  final byKind = <StageKind, EventStage>{
    for (final stage in stages) stage.kind: stage,
  };
  Instant? previous;
  for (final kind in StageKind.values) {
    final stage = byKind[kind];
    if (stage == null) {
      continue;
    }
    if (previous != null && stage.at.utc.isBefore(previous.utc)) {
      return DiaryIssue(
        'stage',
        'The ${stageKindName(kind)} stage cannot precede the earlier stage.',
      );
    }
    previous = stage.at;
  }
  if (event != null) {
    final end = event.end;
    for (final kind in StageKind.values) {
      final stage = byKind[kind];
      if (stage == null) {
        continue;
      }
      if (end == null &&
          (kind == StageKind.wake || kind == StageKind.outOfBed)) {
        return DiaryIssue(
          'stage',
          'A ${stageKindName(kind)} stage needs a recorded end first.',
        );
      }
      if (end != null && stage.at.utc.isAfter(end.utc)) {
        return DiaryIssue(
          'stage',
          'The ${stageKindName(kind)} stage cannot follow the end.',
        );
      }
    }
  }
  return null;
}

/// A short human label used in messages and the editor.
String stageKindName(StageKind kind) {
  return switch (kind) {
    StageKind.inBed => 'In bed',
    StageKind.sleepStart => 'Sleep start',
    StageKind.wake => 'Woke up',
    StageKind.outOfBed => 'Out of bed',
  };
}
