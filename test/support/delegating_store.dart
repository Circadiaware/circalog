import 'package:circalog/data/local_store.dart';
import 'package:circalog/data/settings_store.dart';
import 'package:circalog/domain/correction.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/interruption.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/domain/stage.dart';

/// A test double that forwards every store call to a real delegate. Subclasses
/// override only the behavior they are testing, so the store port can grow
/// without every fake repeating the whole surface.
class DelegatingLocalStore implements LocalStore {
  DelegatingLocalStore(this.delegate);

  final LocalStore delegate;

  @override
  Future<void> saveObservation(Observation observation) =>
      delegate.saveObservation(observation);

  @override
  Stream<void> observationChanges(PersonId personId, EventId eventId) =>
      delegate.observationChanges(personId, eventId);

  @override
  Future<List<Observation>> observationsFor(PersonId personId, {EventId? eventId}) =>
      delegate.observationsFor(personId, eventId: eventId);

  @override
  Future<CommitResult> apply(DiaryOperation operation) => delegate.apply(operation);

  @override
  Future<void> close() => delegate.close();

  @override
  Future<int> countEvents(PersonId personId) => delegate.countEvents(personId);

  @override
  Future<int> countPersons() => delegate.countPersons();

  @override
  Future<Person> ensureDefaultPerson() => delegate.ensureDefaultPerson();

  @override
  Future<List<EventType>> ensureDefaultTypes() => delegate.ensureDefaultTypes();

  @override
  Future<EventType> createEventType(EventType type) =>
      delegate.createEventType(type);

  @override
  Future<EventType> updateEventType(EventType type) =>
      delegate.updateEventType(type);

  @override
  Future<Map<EventTypeId, int>> usageCounts(
    PersonId personId,
    DateTime fromUtc,
  ) => delegate.usageCounts(personId, fromUtc);

  @override
  String get engineVersion => delegate.engineVersion;

  @override
  Future<EventRecord?> eventById(EventId eventId) => delegate.eventById(eventId);

  @override
  Future<List<EventStage>> stagesFor(EventId eventId) =>
      delegate.stagesFor(eventId);

  @override
  Future<List<Interruption>> interruptionsFor(EventId eventId) =>
      delegate.interruptionsFor(eventId);

  @override
  Future<List<EventSessionLink>> sessionLinksFor(EventId eventId) =>
      delegate.sessionLinksFor(eventId);

  @override
  Future<EventType?> eventTypeById(EventTypeId typeId) =>
      delegate.eventTypeById(typeId);

  @override
  Future<List<EventRecord>> eventsInRange(
    PersonId personId,
    DateTime fromUtc,
    DateTime toUtc,
  ) => delegate.eventsInRange(personId, fromUtc, toUtc);

  @override
  Future<Set<EventId>> disputedEventIds(PersonId personId) =>
      delegate.disputedEventIds(personId);

  @override
  Future<List<EventRecord>> history(
    PersonId personId, {
    bool includeDeleted = false,
  }) => delegate.history(personId, includeDeleted: includeDeleted);

  @override
  Future<Person?> personById(PersonId personId) =>
      delegate.personById(personId);

  @override
  Future<Person> createPerson(Person person) => delegate.createPerson(person);

  @override
  Future<List<Person>> people() => delegate.people();

  @override
  Future<Person> renamePerson(PersonId personId, String displayName) =>
      delegate.renamePerson(personId, displayName);

  @override
  SettingsStore get settings => delegate.settings;

  @override
  Future<List<EventType>> types() => delegate.types();

  @override
  Future<List<Tag>> tags() => delegate.tags();

  @override
  Future<Tag> ensureTag(String name) => delegate.ensureTag(name);

  @override
  Future<List<Tag>> ensureTags(Iterable<String> names) =>
      delegate.ensureTags(names);

  @override
  Future<EventDetails> detailsFor(EventRecord event) =>
      delegate.detailsFor(event);

  @override
  Future<List<EventLink>> linksFor(EventId eventId) =>
      delegate.linksFor(eventId);

  @override
  Future<List<QuestionAnswer>> answersFor(EventId eventId) =>
      delegate.answersFor(eventId);

  @override
  Future<List<Question>> questions() => delegate.questions();

  @override
  Future<Question> saveQuestion(Question question) =>
      delegate.saveQuestion(question);

  @override
  Future<void> deleteQuestion(QuestionId questionId) =>
      delegate.deleteQuestion(questionId);

  @override
  Future<Set<EventId>> incompleteEventIds(PersonId personId) =>
      delegate.incompleteEventIds(personId);

  @override
  Future<List<Question>> dueQuestionsFor(
    PersonId personId,
    EventRecord event, {
    bool forEdit = false,
  }) => delegate.dueQuestionsFor(personId, event, forEdit: forEdit);

  @override
  Future<EventRecord?> previousEventFor(
    PersonId personId,
    EventTypeId typeId,
    Instant before,
  ) => delegate.previousEventFor(personId, typeId, before);
}
