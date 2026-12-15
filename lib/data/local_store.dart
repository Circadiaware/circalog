import '../domain/event.dart';
import '../domain/event_type.dart';
import '../domain/ids.dart';
import '../domain/instant.dart';
import '../domain/correction.dart';
import '../domain/interruption.dart';
import '../domain/light.dart';
import '../domain/operation.dart';
import '../domain/person.dart';
import '../domain/question.dart';
import '../domain/stage.dart';
import 'settings_store.dart';

/// The store port used by controllers and tests. The shipped implementation is
/// a real durable SQLite file; an in-memory store is a test double only.
abstract interface class LocalStore {
  Future<void> close();

  Future<Person> ensureDefaultPerson();

  /// Every local person in creation order. Shared definitions are not people.
  Future<List<Person>> people();

  /// Inserts [person] unless its ID already exists, then returns the stored
  /// person. Repeating the same ID never creates a second person.
  Future<Person> createPerson(Person person);

  Future<Person> renamePerson(PersonId personId, String displayName);

  Future<List<EventType>> ensureDefaultTypes();

  /// Inserts a shared type definition unless its ID exists, then returns it.
  Future<EventType> createEventType(EventType type);

  /// Updates a definition only. Events and stored stage rows are never
  /// rewritten by a definition edit.
  Future<EventType> updateEventType(EventType type);

  /// Per-type counts for events starting at or after [fromUtc]. The caller
  /// chooses the usage window.
  Future<Map<EventTypeId, int>> usageCounts(
    PersonId personId,
    DateTime fromUtc,
  );

  Future<CommitResult> apply(DiaryOperation operation);

  Future<void> saveObservation(Observation observation);

  /// Invalidates this entry's snapshot only after a new observation is durable. Subscribe before taking the initial snapshot.
  Stream<void> observationChanges(PersonId personId, EventId eventId);

  Future<List<Observation>> observationsFor(PersonId personId, {EventId? eventId});

  Future<EventRecord?> eventById(EventId eventId);

  /// The explicit stages stored for one event, in stage order. An empty list
  /// means the night was recorded as a start and an end only; it never means an
  /// onset was inferred.
  Future<List<EventStage>> stagesFor(EventId eventId);

  /// Interruptions stored for one event: dated gaps ordered by start, then
  /// unknown placements as labelled durations.
  Future<List<Interruption>> interruptionsFor(EventId eventId);

  /// Session links touching [eventId]. A link records the relationship; the gap
  /// between the two sessions is never filled with an event.
  Future<List<EventSessionLink>> sessionLinksFor(EventId eventId);

  Future<List<EventRecord>> history(
    PersonId personId, {
    bool includeDeleted = false,
  });

  /// Events overlapping [fromUtc, toUtc). An interval that crosses an edge is
  /// included once; it is never split into two records.
  Future<List<EventRecord>> eventsInRange(
    PersonId personId,
    DateTime fromUtc,
    DateTime toUtc,
  );

  /// Events of [personId] whose revision history has divergent siblings for a
  /// shared parent, indicating an unresolved disputed night. Settled statistics
  /// exclude these entries until a resolution chooses a single revision.
  Future<Set<EventId>> disputedEventIds(PersonId personId);

  Future<int> countEvents(PersonId personId);

  Future<int> countPersons();

  /// Device-local settings, including the selected person.
  SettingsStore get settings;

  Future<Person?> personById(PersonId personId);

  Future<EventType?> eventTypeById(EventTypeId typeId);

  Future<List<EventType>> types();

  /// Shared tag definitions in alphabetical order.
  Future<List<Tag>> tags();

  Future<Tag> ensureTag(String name);

  Future<List<Tag>> ensureTags(Iterable<String> names);

  Future<EventDetails> detailsFor(EventRecord event);

  Future<List<EventLink>> linksFor(EventId eventId);

  Future<List<QuestionAnswer>> answersFor(EventId eventId);

  Future<List<Question>> questions();

  Future<Question> saveQuestion(Question question);

  Future<void> deleteQuestion(QuestionId questionId);

  /// Events with at least one due required question that has no answer.
  Future<Set<EventId>> incompleteEventIds(PersonId personId);

  /// Questions that should be prompted for [event] now. A next-start question
  /// is due only once a later event of the same person and type exists.
  Future<List<Question>> dueQuestionsFor(
    PersonId personId,
    EventRecord event, {
    bool forEdit = false,
  });

  /// The latest event of [personId] and [typeId] that starts before [before].
  Future<EventRecord?> previousEventFor(
    PersonId personId,
    EventTypeId typeId,
    Instant before,
  );

  /// The real SQLite library version, so a silent fallback to a system library
  /// is visible instead of assumed.
  String get engineVersion;
}
