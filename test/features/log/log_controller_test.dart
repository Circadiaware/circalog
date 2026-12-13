import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/local_store.dart';
import 'package:circalog/data/settings_store.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';
import 'package:circalog/features/log/log_controller.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  test('one tap commits one coffee and shows the receipt', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
    );
    addTearDown(controller.dispose);

    await controller.load();
    expect(controller.person?.displayName, 'Me');
    expect(controller.receipt, isNull);

    await controller.onTapType(const EventTypeId('t-coffee'));

    final receipt = controller.receipt;
    expect(receipt, isA<Saved>());
    expect((receipt as Saved).text, 'Me · Coffee saved 16:05');
    expect(receipt.event.typeId, const EventTypeId('t-coffee'));
    final history = await store.history(controller.person!.id);
    expect(history, hasLength(1));
    expect(history.single.start.local.hour, 16);
    expect(history.single.start.local.minute, 5);
    expect(controller.pendingOperation, isNull);
  });

  test('a retry after an uncertain commit never duplicates the coffee', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final flaky = _FailAfterApplyStore(store);
    final controller = LogController(
      store: flaky,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
    );
    addTearDown(controller.dispose);

    await controller.load();
    await controller.onTapType(const EventTypeId('t-coffee'));

    expect(controller.receipt, isA<Failed>());
    expect(controller.pendingOperation, isA<StartEvent>());

    await controller.retry();

    expect(controller.receipt, isA<Saved>());
    expect((controller.receipt as Saved).text, 'Me · Coffee saved 16:05');
    expect(controller.pendingOperation, isNull);
    expect(await store.countEvents(controller.person!.id), 1);
  });

  test('a failed tap keeps its operation ID and original time for retry', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final offline = _FailBeforeApplyStore(store);
    final controller = LogController(
      store: offline,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
    );
    addTearDown(controller.dispose);

    await controller.load();
    await controller.onTapType(const EventTypeId('t-coffee'));

    final failed = controller.receipt;
    expect(failed, isA<Failed>());
    expect((failed as Failed).text, 'Not saved · Retry 16:05');
    final pending = controller.pendingOperation;
    expect(pending, isA<StartEvent>());
    final pendingStart = pending as StartEvent;

    await controller.retry();

    expect(controller.receipt, isA<Saved>());
    expect(controller.pendingOperation, isNull);
    final retried = offline.firstOperation as StartEvent;
    expect(retried.operationId, pendingStart.operationId);
    expect(retried.start, pendingStart.start);
    expect(retried.start.local.hour, 16);
    expect(retried.start.local.minute, 5);
    expect(await store.countEvents(controller.person!.id), 1);
  });
}

class _FailAfterApplyStore implements LocalStore {
  _FailAfterApplyStore(this.delegate);

  final LocalStore delegate;
  bool _failed = false;

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    final result = await delegate.apply(operation);
    if (!_failed) {
      _failed = true;
      throw StateError('connection lost after commit');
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

class _FailBeforeApplyStore implements LocalStore {
  _FailBeforeApplyStore(this.delegate);

  final LocalStore delegate;
  bool _failed = false;
  DiaryOperation? firstOperation;

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    firstOperation ??= operation;
    if (!_failed) {
      _failed = true;
      throw StateError('offline before commit');
    }
    return delegate.apply(operation);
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
