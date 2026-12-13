import 'event.dart';
import 'ids.dart';
import 'instant.dart';

/// One idempotent write, bound to a person, the original instant and a unique
/// operation ID. Replaying the same operation must never duplicate a record.
sealed class DiaryOperation {
  DiaryOperation({
    required this.operationId,
    required this.personId,
    required this.requestedAt,
  }) : assert(requestedAt.isUtc, 'requestedAt must be UTC');

  final OperationId operationId;
  final PersonId personId;

  /// When the person asked for the change, before any database work.
  final DateTime requestedAt;
}

/// Starts an event. An instant type is complete at [start]; an interval type
/// stays open until an EndEvent.
final class StartEvent extends DiaryOperation {
  StartEvent({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.typeId,
    required this.start,
  });

  final EventTypeId typeId;
  final Instant start;
}

/// Ends an open interval. The expected revision prevents overwriting a newer
/// change.
final class EndEvent extends DiaryOperation {
  EndEvent({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.end,
    required this.expectedRevision,
  });

  final EventId eventId;
  final Instant end;
  final RevisionId expectedRevision;
}

/// Corrects only the start. The end is never part of this operation, so a
/// corrected start can never silently move it.
final class CorrectStart extends DiaryOperation {
  CorrectStart({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.start,
    required this.expectedRevision,
  });

  final EventId eventId;
  final Instant start;
  final RevisionId expectedRevision;
}

sealed class CommitResult {
  const CommitResult();
}

final class Committed extends CommitResult {
  const Committed(this.event);

  final EventRecord event;
}

final class AlreadyApplied extends CommitResult {
  const AlreadyApplied(this.event);

  final EventRecord event;
}

final class RevisionConflict extends CommitResult {
  const RevisionConflict(this.current);

  final EventRecord current;
}

final class Rejected extends CommitResult {
  const Rejected(this.issue);

  final DiaryIssue issue;
}
