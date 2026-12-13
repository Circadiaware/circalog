import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';

import '../support/fixtures.dart';
import '../support/temp_database.dart';

void main() {
  test('a sleep start commits an open event and replay adds nothing', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();

    final operation = StartEvent(
      operationId: OperationId('op-start-1'),
      personId: person.id,
      requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
      typeId: EventTypeId('t-sleep'),
      start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
    );

    final first = await store.apply(operation);
    expect(first, isA<Committed>());
    final event = (first as Committed).event;
    expect(event.end, isNull);
    expect(event.start.offsetMinutes, 60);
    expect(event.start.zoneName, 'Europe/Paris');

    final replay = await store.apply(operation);
    expect(replay, isA<AlreadyApplied>());
    expect((replay as AlreadyApplied).event.id, event.id);
    expect(await store.countEvents(person.id), 1);
  });

  test('an instant type commits a complete event with no end', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();

    final result = await store.apply(
      StartEvent(
        operationId: OperationId('op-coffee-1'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    );

    expect(result, isA<Committed>());
    final event = (result as Committed).event;
    expect(event.end, isNull);
    expect(event.validate(coffeeType()), isNull);
    expect(event.isOpenFor(coffeeType()), isFalse);
    expect(await store.countEvents(person.id), 1);
  });

  test('a stale expected revision returns a conflict and writes nothing', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();

    final start = await store.apply(
      StartEvent(
        operationId: OperationId('op-start-2'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    );
    final opened = (start as Committed).event;
    final firstEnd = await store.apply(
      EndEvent(
        operationId: OperationId('op-end-1'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: opened.revisionId,
      ),
    );
    expect(firstEnd, isA<Committed>());
    final closed = (firstEnd as Committed).event;

    final stale = await store.apply(
      EndEvent(
        operationId: OperationId('op-end-2'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 20),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 20, 60),
        expectedRevision: opened.revisionId,
      ),
    );
    expect(stale, isA<RevisionConflict>());
    final stored = await store.eventById(opened.id);
    expect(stored!.end, closed.end);
    expect(stored.revisionId, closed.revisionId);
    expect(await store.countEvents(person.id), 1);
  });

  test('an unknown person is rejected without a partial event', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();

    final result = await store.apply(
      StartEvent(
        operationId: OperationId('op-unknown-person'),
        personId: const PersonId('p-missing'),
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    );

    expect(result, isA<Rejected>());
    expect(await store.countEvents(person.id), 0);
  });

  test('range queries include intervals crossing the edge and exclude others', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();

    await store.apply(
      StartEvent(
        operationId: OperationId('op-night-range'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    );
    await store.apply(
      StartEvent(
        operationId: OperationId('op-coffee-range'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    );

    final crossing = await store.eventsInRange(
      person.id,
      DateTime.utc(2026, 12, 12, 0),
      DateTime.utc(2026, 12, 12, 8),
    );
    expect(crossing.map((event) => event.typeId), <EventTypeId>[
      const EventTypeId('t-sleep'),
    ]);

    final coffeeHour = await store.eventsInRange(
      person.id,
      DateTime.utc(2026, 12, 11, 15),
      DateTime.utc(2026, 12, 11, 16),
    );
    expect(coffeeHour.map((event) => event.typeId), <EventTypeId>[
      const EventTypeId('t-coffee'),
    ]);

    final later = await store.eventsInRange(
      person.id,
      DateTime.utc(2026, 12, 11, 17),
      DateTime.utc(2026, 12, 11, 18),
    );
    expect(later, isEmpty);
  });
}
