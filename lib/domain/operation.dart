import 'event.dart';
import 'ids.dart';
import 'instant.dart';
import 'interruption.dart';
import 'question.dart';
import 'stage.dart';

/// The unlink operation receipt carries the pair without a schema change:
/// `operations.event_id` is the earlier session and the kind suffix names the
/// later session. Export/import and pairing read this receipt as an ordered
/// tombstone so a removed link cannot be revived by an older snapshot.
const String sessionUnlinkKindPrefix = 'session-unlink:';

String sessionUnlinkKind(EventId laterId) =>
    '$sessionUnlinkKindPrefix${laterId.value}';

EventId? sessionUnlinkLaterId(String kind) {
  if (!kind.startsWith(sessionUnlinkKindPrefix)) {
    return null;
  }
  final value = kind.substring(sessionUnlinkKindPrefix.length);
  return value.isEmpty ? null : EventId(value);
}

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

/// Creates one event with its complete endpoints in a single transaction. A
/// dated interval draft uses this operation so an interrupted, failed or
/// retried save can never leave a duplicate start or an orphan open event.
final class CreateEvent extends DiaryOperation {
  CreateEvent({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.typeId,
    required this.start,
    this.end,
  });

  final EventTypeId typeId;
  final Instant start;
  final Instant? end;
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

/// Adds one interruption with a known span, or a duration whose placement is
/// unknown. The unknown form carries no instants, so no fictional notch can be
/// stored.
final class AddInterruption extends DiaryOperation {
  AddInterruption.known({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.start,
    required this.end,
    this.kind = InterruptionKind.awake,
    this.source = StageSource.manual,
    required this.expectedRevision,
  }) : placementUnknown = false,
       durationMinutes = null;

  AddInterruption.unknown({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.durationMinutes,
    this.kind = InterruptionKind.awake,
    this.source = StageSource.manual,
    required this.expectedRevision,
  }) : placementUnknown = true,
       start = null,
       end = null;

  final EventId eventId;
  final InterruptionKind kind;
  final bool placementUnknown;
  final Instant? start;
  final Instant? end;
  final int? durationMinutes;
  final StageSource source;
  final RevisionId expectedRevision;
}

/// Starts an interruption now. It stays open until [ResumeSleep] closes it or
/// [EndAtWake] closes both the night and the interruption at the wake instant.
final class StartInterruption extends DiaryOperation {
  StartInterruption({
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

/// Resumes sleep and closes the selected open interruption.
final class ResumeSleep extends DiaryOperation {
  ResumeSleep({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.eventId,
    required this.interruptionId,
    required this.end,
    required this.expectedRevision,
  });

  final EventId eventId;
  final InterruptionId interruptionId;
  final Instant end;
  final RevisionId expectedRevision;
}

/// Links two sleep sessions without filling the time between them. Both
/// expected revisions are checked so a stale link never attaches a rewritten
/// session.
final class LinkSessions extends DiaryOperation {
  LinkSessions({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.earlierId,
    required this.laterId,
    required this.expectedEarlierRevision,
    required this.expectedLaterRevision,
  });

  final EventId earlierId;
  final EventId laterId;
  final RevisionId expectedEarlierRevision;
  final RevisionId expectedLaterRevision;
}

/// Removes an explicit link between two sleep sessions without changing either
/// session's times, revision or any gap between them.
final class UnlinkSessions extends DiaryOperation {
  UnlinkSessions({
    required super.operationId,
    required super.personId,
    required super.requestedAt,
    required this.earlierId,
    required this.laterId,
  });

  final EventId earlierId;
  final EventId laterId;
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
    this.tagNames = const [],
    this.tagIds = const {},
    required this.expectedRevision,
  });

  final EventId eventId;
  final List<String> tagNames;
  /// Existing selections travel by identity. Independently created tags can share a name.
  final Set<TagId> tagIds;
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
