import 'dart:convert';

import '../domain/event.dart';
import '../domain/event_type.dart';
import '../domain/ids.dart';
import '../domain/instant.dart';
import '../domain/interruption.dart';
import '../domain/light.dart';
import '../domain/person.dart';
import '../domain/stage.dart';

/// Row to domain and domain to row mapping. Every stored event keeps its UTC
/// instant, original offset and optional zone at each endpoint.
Instant instantFromRow(Map<String, Object?> row, String prefix) {
  return Instant(
    utc: DateTime.parse(row['${prefix}_utc']! as String).toUtc(),
    offsetMinutes: row['${prefix}_offset_minutes']! as int,
    zoneName: row['${prefix}_zone'] as String?,
  );
}

/// Live rows and the same rows stored with a revision must show identical dated gaps.
Interruption interruptionFromRow(Map<String, Object?> row) {
  Instant? endpoint(String prefix) {
    final utc = row['${prefix}_utc'] as String?;
    if (utc == null) return null;
    return Instant(
      utc: DateTime.parse(utc).toUtc(),
      offsetMinutes: row['${prefix}_offset_minutes'] as int? ?? 0,
      zoneName: row['${prefix}_zone'] as String?,
    );
  }

  return Interruption(
    id: InterruptionId(row['id']! as String),
    eventId: EventId(row['event_id']! as String),
    kind: InterruptionKind.values.firstWhere(
      (kind) => kind.name == row['kind'],
      orElse: () => InterruptionKind.awake,
    ),
    placementUnknown: (row['placement_unknown']! as int) == 1,
    start: endpoint('start'),
    end: endpoint('end'),
    durationMinutes: row['duration_minutes'] as int?,
    source: StageSource.values.firstWhere(
      (source) => source.name == row['source'],
      orElse: () => StageSource.manual,
    ),
  );
}

Person personFromRow(Map<String, Object?> row) {
  return Person(
    id: PersonId(row['id']! as String),
    displayName: row['display_name']! as String,
  );
}

Observation observationFromRow(Map<String, Object?> row) {
  final source = row['source']! as String;
  final lux = row['lux'] as double?;
  final received = instantFromRow(row, 'received');
  final sampled = row['sampled_utc'] == null ? null : instantFromRow(row, 'sampled');
  return Observation(
    id: ObservationId.fromJson(row['id']),
    personId: PersonId.fromJson(row['person_id']),
    eventId: row['event_id'] == null ? null : EventId.fromJson(row['event_id']),
    operationId: row['operation_id'] == null ? null : OperationId.fromJson(row['operation_id']),
    action: row['action'] as String?,
    reading: lux == null
        ? LightReading.missing(LightStatus.values.byName(row['status']! as String), source: source, received: received, sampled: sampled)
        : LightReading.measured(source: source, lux: lux, received: received, sampled: sampled),
  );
}

EventType eventTypeFromRow(Map<String, Object?> row) {
  return EventType(
    id: EventTypeId(row['id']! as String),
    name: row['name']! as String,
    kind: (row['kind']! as String) == 'instant'
        ? EventTypeKind.instant
        : EventTypeKind.interval,
    pinned: (row['pinned']! as int) == 1,
    pinnedPosition: row['pinned_position']! as int,
    isDayMilestone: (row['is_day_milestone']! as int) == 1,
    stageLabels: <String>[
      for (final label
          in jsonDecode(row['stage_labels']! as String) as List<Object?>)
        label! as String,
    ],
  );
}

Map<String, Object?> eventTypeToRow(EventType type) {
  return <String, Object?>{
    'id': type.id.value,
    'name': type.name,
    'kind': eventTypeKindToRow(type.kind),
    'pinned': type.pinned ? 1 : 0,
    'pinned_position': type.pinnedPosition,
    'is_day_milestone': type.isDayMilestone ? 1 : 0,
    'stage_labels': jsonEncode(type.stageLabels),
  };
}

EventRecord eventFromRow(Map<String, Object?> row) {
  final endUtc = row['end_utc'] as String?;
  return EventRecord(
    id: EventId(row['id']! as String),
    personId: PersonId(row['person_id']! as String),
    typeId: EventTypeId(row['type_id']! as String),
    start: instantFromRow(row, 'start'),
    end: endUtc == null ? null : instantFromRow(row, 'end'),
    createdAtUtc: DateTime.parse(row['created_at_utc']! as String).toUtc(),
    modifiedAtUtc: DateTime.parse(row['modified_at_utc']! as String).toUtc(),
    revisionId: RevisionId(row['revision_id']! as String),
    parentRevisionId: row['parent_revision_id'] == null
        ? null
        : RevisionId(row['parent_revision_id']! as String),
    note: row['note']! as String,
    deletedAtUtc: row['deleted_at_utc'] == null
        ? null
        : DateTime.parse(row['deleted_at_utc']! as String).toUtc(),
    deletionKind: row['deletion_kind'] as String?,
  );
}

Map<String, Object?> eventToRow(EventRecord event) {
  return <String, Object?>{
    'id': event.id.value,
    'person_id': event.personId.value,
    'type_id': event.typeId.value,
    'start_utc': event.start.utc.toIso8601String(),
    'start_offset_minutes': event.start.offsetMinutes,
    'start_zone': event.start.zoneName,
    'end_utc': event.end?.utc.toIso8601String(),
    'end_offset_minutes': event.end?.offsetMinutes,
    'end_zone': event.end?.zoneName,
    'created_at_utc': event.createdAtUtc.toUtc().toIso8601String(),
    'modified_at_utc': event.modifiedAtUtc.toUtc().toIso8601String(),
    'revision_id': event.revisionId.value,
    'parent_revision_id': event.parentRevisionId?.value,
    'note': event.note,
    'deleted_at_utc': event.deletedAtUtc?.toIso8601String(),
    'deletion_kind': event.deletionKind,
  };
}

String eventTypeKindToRow(EventTypeKind kind) {
  return kind == EventTypeKind.instant ? 'instant' : 'interval';
}
