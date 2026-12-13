import 'event.dart';
import 'ids.dart';
import 'instant.dart';
import 'question.dart';
import 'stage.dart';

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
    this.anchorDatedGaps = false,
  });

  final EventId eventId;
  final Instant start;
  final RevisionId expectedRevision;

  /// When dated interruptions exist, the caller must explicitly state that
  /// their recorded instants are anchored (kept) rather than moved with the
  /// start. Without it the correction is refused instead of guessing.
  final bool anchorDatedGaps;
}

/// Records or replaces one explicit stage. The event revision is advanced, but
/// the event's own start and end columns are not written.
final class SetStage extends DiaryOperation {
  SetStage({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.kind,
    required this.at,
    this.source = StageSource.manual,
    required this.expectedRevision,
  });

  final EventId eventId;
  final StageKind kind;
  final Instant at;
  final StageSource source;
  final RevisionId expectedRevision;
}

/// Ends an interval at an explicitly supplied wake instant. It is used when a
/// person chooses "end at wake" instead of resuming sleep, so an open
/// interruption is closed at the same instant rather than left fictional.
final class EndAtWake extends DiaryOperation {
  EndAtWake({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.wake,
    required this.expectedRevision,
  });

  final EventId eventId;
  final Instant wake;
  final RevisionId expectedRevision;
}

/// Stores note text on one event and creates a new revision.
final class SetEventNote extends DiaryOperation {
  SetEventNote({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.note,
    required this.expectedRevision,
  });

  final EventId eventId;
  final String note;
  final RevisionId expectedRevision;
}

/// Replaces the shared tag links on one event. Tag definitions are shared by
/// all people; the links belong only to this event.
final class SetEventTags extends DiaryOperation {
  SetEventTags({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.tagNames,
    required this.expectedRevision,
  });

  final EventId eventId;
  final List<String> tagNames;
  final RevisionId expectedRevision;
}

/// Replaces the labelled links on one event. No URL is opened by the store.
final class SetEventLinks extends DiaryOperation {
  SetEventLinks({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.links,
    required this.expectedRevision,
  });

  final EventId eventId;
  final List<EventLinkDraft> links;
  final RevisionId expectedRevision;
}

/// Upserts or clears one answer. A null or blank value removes the answer; the
/// event itself is already saved, so a missing required answer never blocks
/// the diary entry.
final class AnswerQuestion extends DiaryOperation {
  AnswerQuestion({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.questionId,
    required this.value,
  });

  final EventId eventId;
  final QuestionId questionId;
  final String? value;
}

/// Reopens an interval ended by the last step. The end is cleared only here;
/// a normal correction never moves it.
final class UndoEnd extends DiaryOperation {
  UndoEnd({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.expectedRevision,
  });

  final EventId eventId;
  final RevisionId expectedRevision;
}

/// Retracts a start by writing a tombstone revision. The row, its revision
/// chain and its details remain recoverable.
final class UndoStart extends DiaryOperation {
  UndoStart({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.expectedRevision,
  });

  final EventId eventId;
  final RevisionId expectedRevision;
}

/// Marks an entry deleted without removing the row, so it can be restored.
final class DeleteEvent extends DiaryOperation {
  DeleteEvent({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.expectedRevision,
  });

  final EventId eventId;
  final RevisionId expectedRevision;
}

/// Clears a deletion marker by writing a new revision.
final class RestoreEvent extends DiaryOperation {
  RestoreEvent({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.expectedRevision,
  });

  final EventId eventId;
  final RevisionId expectedRevision;
}

sealed class CommitResult {
  const CommitResult();
}

final class Committed extends CommitResult {
  const Committed(this.event, {this.issues = const <DiaryIssue>[]});

  final EventRecord event;

  /// Non-blocking findings about the committed change, such as a dated
  /// interruption that now falls outside the corrected interval. They are
  /// reported, never repaired by guessing.
  final List<DiaryIssue> issues;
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
