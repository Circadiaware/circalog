import 'diary_issue.dart';
import 'event_type.dart';
import 'ids.dart';
import 'instant.dart';

export 'diary_issue.dart';

/// One recorded diary event. The start and end keep their original UTC instant,
/// offset and zone; a correction changes only the field it targets.
final class EventRecord {
  const EventRecord({
    required this.id,
    required this.personId,
    required this.typeId,
    required this.start,
    this.end,
    required this.createdAtUtc,
    required this.modifiedAtUtc,
    required this.revisionId,
    this.parentRevisionId,
    this.note = '',
    this.deletedAtUtc,
    this.deletionKind,
  });

  final EventId id;
  final PersonId personId;
  final EventTypeId typeId;
  final Instant start;
  final Instant? end;
  final DateTime createdAtUtc;
  final DateTime modifiedAtUtc;
  final RevisionId revisionId;
  final RevisionId? parentRevisionId;
  final String note;

  /// Set for a recoverable tombstone. The row and its revision chain remain.
  final DateTime? deletedAtUtc;
  final String? deletionKind;

  bool get isDeleted => deletedAtUtc != null;

  bool get hasEnd => end != null;

  /// An interval without an end is open. An instant event is complete at its
  /// start and never carries an end.
  bool isOpenFor(EventType type) {
    return type.kind == EventTypeKind.interval && end == null;
  }

  Duration? get duration => end?.utc.difference(start.utc);

  DiaryIssue? validate(EventType type) {
    if (type.id != typeId) {
      return const DiaryIssue('type', 'The event type does not match.');
    }
    if (end != null && !end!.utc.isAfter(start.utc)) {
      return const DiaryIssue('end', 'The end must follow the start.');
    }
    if (type.kind == EventTypeKind.instant && end != null) {
      return const DiaryIssue('end', 'An instant event has no end.');
    }
    return null;
  }

  EventRecord withStart(
    Instant newStart, {
    required DateTime modifiedAtUtc,
    required RevisionId revisionId,
    required RevisionId parentRevisionId,
  }) {
    return EventRecord(
      id: id,
      personId: personId,
      typeId: typeId,
      start: newStart,
      end: end,
      createdAtUtc: createdAtUtc,
      modifiedAtUtc: modifiedAtUtc,
      revisionId: revisionId,
      parentRevisionId: parentRevisionId,
      note: note,
      deletedAtUtc: deletedAtUtc,
      deletionKind: deletionKind,
    );
  }

  EventRecord withEnd(
    Instant newEnd, {
    required DateTime modifiedAtUtc,
    required RevisionId revisionId,
    required RevisionId parentRevisionId,
  }) {
    return EventRecord(
      id: id,
      personId: personId,
      typeId: typeId,
      start: start,
      end: newEnd,
      createdAtUtc: createdAtUtc,
      modifiedAtUtc: modifiedAtUtc,
      revisionId: revisionId,
      parentRevisionId: parentRevisionId,
      note: note,
      deletedAtUtc: deletedAtUtc,
      deletionKind: deletionKind,
    );
  }

  EventRecord withoutEnd({
    required DateTime modifiedAtUtc,
    required RevisionId revisionId,
    required RevisionId parentRevisionId,
  }) {
    return EventRecord(
      id: id,
      personId: personId,
      typeId: typeId,
      start: start,
      createdAtUtc: createdAtUtc,
      modifiedAtUtc: modifiedAtUtc,
      revisionId: revisionId,
      parentRevisionId: parentRevisionId,
      note: note,
      deletedAtUtc: deletedAtUtc,
      deletionKind: deletionKind,
    );
  }

  EventRecord withDeletion(
    DateTime deletedAtUtc, {
    required String deletionKind,
    required DateTime modifiedAtUtc,
    required RevisionId revisionId,
    required RevisionId parentRevisionId,
  }) {
    return EventRecord(
      id: id,
      personId: personId,
      typeId: typeId,
      start: start,
      end: end,
      createdAtUtc: createdAtUtc,
      modifiedAtUtc: modifiedAtUtc,
      revisionId: revisionId,
      parentRevisionId: parentRevisionId,
      note: note,
      deletedAtUtc: deletedAtUtc,
      deletionKind: deletionKind,
    );
  }

  EventRecord withRestored({
    required DateTime modifiedAtUtc,
    required RevisionId revisionId,
    required RevisionId parentRevisionId,
  }) {
    return EventRecord(
      id: id,
      personId: personId,
      typeId: typeId,
      start: start,
      end: end,
      createdAtUtc: createdAtUtc,
      modifiedAtUtc: modifiedAtUtc,
      revisionId: revisionId,
      parentRevisionId: parentRevisionId,
      note: note,
    );
  }

  EventRecord withNote(
    String newNote, {
    required DateTime modifiedAtUtc,
    required RevisionId revisionId,
    required RevisionId parentRevisionId,
  }) {
    return EventRecord(
      id: id,
      personId: personId,
      typeId: typeId,
      start: start,
      end: end,
      createdAtUtc: createdAtUtc,
      modifiedAtUtc: modifiedAtUtc,
      revisionId: revisionId,
      parentRevisionId: parentRevisionId,
      note: newNote,
      deletedAtUtc: deletedAtUtc,
      deletionKind: deletionKind,
    );
  }

  /// Creates a new revision for a change to a child record, such as a stage or
  /// an interruption. The event's own start and end are copied unchanged, so a
  /// child edit can never move an endpoint.
  EventRecord withChildChange({
    required DateTime modifiedAtUtc,
    required RevisionId revisionId,
    required RevisionId parentRevisionId,
  }) {
    return EventRecord(
      id: id,
      personId: personId,
      typeId: typeId,
      start: start,
      end: end,
      createdAtUtc: createdAtUtc,
      modifiedAtUtc: modifiedAtUtc,
      revisionId: revisionId,
      parentRevisionId: parentRevisionId,
      note: note,
      deletedAtUtc: deletedAtUtc,
      deletionKind: deletionKind,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id.value,
      'personId': personId.value,
      'typeId': typeId.value,
      'start': start.toJson(),
      if (end != null) 'end': end!.toJson(),
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'modifiedAtUtc': modifiedAtUtc.toUtc().toIso8601String(),
      'revisionId': revisionId.value,
      if (parentRevisionId != null)
        'parentRevisionId': parentRevisionId!.value,
      if (note.isNotEmpty) 'note': note,
      if (deletedAtUtc != null)
        'deletedAtUtc': deletedAtUtc!.toUtc().toIso8601String(),
      if (deletionKind != null) 'deletionKind': deletionKind,
    };
  }

  static EventRecord fromJson(Map<String, Object?> json) {
    final startJson = json['start'];
    final endJson = json['end'];
    final createdAt = json['createdAtUtc'];
    final modifiedAt = json['modifiedAtUtc'];
    if (startJson is! Map<String, Object?> ||
        createdAt is! String ||
        modifiedAt is! String) {
      throw const FormatException('Event JSON is incomplete');
    }
    return EventRecord(
      id: EventId(json['id']! as String),
      personId: PersonId(json['personId']! as String),
      typeId: EventTypeId(json['typeId']! as String),
      start: Instant.fromJson(startJson),
      end: endJson is Map<String, Object?> ? Instant.fromJson(endJson) : null,
      createdAtUtc: DateTime.parse(createdAt).toUtc(),
      modifiedAtUtc: DateTime.parse(modifiedAt).toUtc(),
      revisionId: RevisionId(json['revisionId']! as String),
      parentRevisionId: json['parentRevisionId'] is String
          ? RevisionId(json['parentRevisionId']! as String)
          : null,
      note: json['note'] as String? ?? '',
      deletedAtUtc: json['deletedAtUtc'] is String
          ? DateTime.parse(json['deletedAtUtc']! as String).toUtc()
          : null,
      deletionKind: json['deletionKind'] as String?,
    );
  }
}
