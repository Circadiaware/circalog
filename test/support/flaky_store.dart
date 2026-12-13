import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/local_store.dart';
import 'package:circalog/data/settings_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';

/// A test double that can lose the acknowledgement of an End write, either
/// before or after the delegate committed it.
final class FlakyStore implements LocalStore {
  FlakyStore(this.delegate);

  final LocalStore delegate;

  bool failNextEndBeforeCommit = false;
  bool failNextEndAfterCommit = false;

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    final isEnd = operation is EndEvent;
    if (isEnd && failNextEndBeforeCommit) {
      failNextEndBeforeCommit = false;
      throw StateError('offline before commit');
    }
    final result = await delegate.apply(operation);
    if (isEnd && failNextEndAfterCommit) {
      failNextEndAfterCommit = false;
      throw StateError('acknowledgement lost after commit');
    }
    return result;
  }

  @override
  Future<void> close() => delegate.close();

  @override
  Future<int> countEvents(PersonId personId) => delegate.countEvents(personId);

  @override
  Future<int> countPersons() => delegate.countPersons();

  @override
  Future<Person> ensureDefaultPerson() => delegate.ensureDefaultPerson();

  @override
  Future<Person> createPerson(Person person) => delegate.createPerson(person);

  @override
  Future<List<Person>> people() => delegate.people();

  @override
  Future<Person> renamePerson(PersonId personId, String displayName) =>
      delegate.renamePerson(personId, displayName);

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
  Future<EventType?> eventTypeById(EventTypeId typeId) =>
      delegate.eventTypeById(typeId);

  @override
  Future<List<EventRecord>> eventsInRange(
    PersonId personId,
    DateTime fromUtc,
    DateTime toUtc,
  ) => delegate.eventsInRange(personId, fromUtc, toUtc);

  @override
  Future<List<EventRecord>> history(PersonId personId) =>
      delegate.history(personId);

  @override
  Future<Person?> personById(PersonId personId) =>
      delegate.personById(personId);

  @override
  SettingsStore get settings => delegate.settings;

  @override
  Future<List<EventType>> types() => delegate.types();
}
