import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/interruption.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';

import '../support/fixtures.dart';
import '../support/temp_database.dart';

/// Task 3.2: a known gap cuts the night, an unknown placement stays a labelled
/// duration with no fictional notch, interruptions normalize their order on
/// save, and independent starts or overlapping activities are never merged.
void main() {
  test('a known interruption cuts the night and keeps its own instants', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _night(store);

    final result = await store.apply(
      AddInterruption.known(
        operationId: OperationId('op-interruption-known'),
        personId: fixture.person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: fixture.event.id,
        start: atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris'),
        end: atUtc(2026, 12, 12, 2, 20, 60, 'Europe/Paris'),
        expectedRevision: fixture.event.revisionId,
      ),
    );
    expect(result, isA<Committed>());

    final gaps = await store.interruptionsFor(fixture.event.id);
    expect(gaps, hasLength(1));
    expect(gaps.single.start!.local.hour, 2);
    expect(gaps.single.start!.local.minute, 0);
    expect(gaps.single.end!.local.minute, 20);
    expect(gaps.single.knownDuration, const Duration(minutes: 20));
    expect(gaps.single.placementUnknown, isFalse);
    expect(
      knownInterruptionTotal(gaps),
      const Duration(minutes: 20),
    );
    expect(
      interruptedSleep(fixture.event, gaps),
      const Duration(hours: 7, minutes: 40),
    );
  });

  test('an unknown placement stays a labelled duration without a notch', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _night(store);

    final result = await store.apply(
      AddInterruption.unknown(
        operationId: OperationId('op-interruption-unknown'),
        personId: fixture.person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: fixture.event.id,
        durationMinutes: 20,
        expectedRevision: fixture.event.revisionId,
      ),
    );
    expect(result, isA<Committed>());

    final gaps = await store.interruptionsFor(fixture.event.id);
    expect(gaps, hasLength(1));
    expect(gaps.single.placementUnknown, isTrue);
    expect(gaps.single.start, isNull);
    expect(gaps.single.end, isNull);
    expect(gaps.single.labelledDuration, const Duration(minutes: 20));
    expect(knownInterruptionTotal(gaps), Duration.zero);
    expect(uncertainInterruptionTotal(gaps), const Duration(minutes: 20));
    expect(
      interruptedSleep(fixture.event, gaps),
      const Duration(hours: 8),
    );
  });

  test('interruptions are ordered by start on save', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _night(store);
    var revision = fixture.event.revisionId;

    final late = await store.apply(
      AddInterruption.known(
        operationId: OperationId('op-interruption-late'),
        personId: fixture.person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: fixture.event.id,
        start: atUtc(2026, 12, 12, 3, 0, 60, 'Europe/Paris'),
        end: atUtc(2026, 12, 12, 3, 15, 60, 'Europe/Paris'),
        expectedRevision: revision,
      ),
    );
    revision = (late as Committed).event.revisionId;
    final early = await store.apply(
      AddInterruption.known(
        operationId: OperationId('op-interruption-early'),
        personId: fixture.person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 1),
        eventId: fixture.event.id,
        start: atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris'),
        end: atUtc(2026, 12, 12, 2, 20, 60, 'Europe/Paris'),
        expectedRevision: revision,
      ),
    );
    expect(early, isA<Committed>());

    final gaps = await store.interruptionsFor(fixture.event.id);
    expect(gaps.map((gap) => gap.start!.local.hour), <int>[2, 3]);
  });

  test('two sleep spans become one interruption with the same gap', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _night(store);
    final sleepEnd = atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris');
    final sleepStart = atUtc(2026, 12, 12, 2, 20, 60, 'Europe/Paris');
    final normalized = Interruption.fromSleepSpans(
      eventId: fixture.event.id,
      sleepEnd: sleepEnd,
      sleepStart: sleepStart,
    );
    expect(normalized.start, sleepEnd);
    expect(normalized.end, sleepStart);
    expect(normalized.kind, InterruptionKind.awake);

    final result = await store.apply(
      AddInterruption.known(
        operationId: OperationId('op-interruption-spans'),
        personId: fixture.person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: fixture.event.id,
        start: sleepEnd,
        end: sleepStart,
        expectedRevision: fixture.event.revisionId,
      ),
    );
    expect(result, isA<Committed>());
    final gaps = await store.interruptionsFor(fixture.event.id);
    expect(gaps, hasLength(1));
    expect(gaps.single.knownDuration, const Duration(minutes: 20));
  });

  test('overlapping activities stay separate and a manual entry keeps the open tile', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    await store.createEventType(mealType());

    final sleep = (await store.apply(
      StartEvent(
        operationId: OperationId('op-overlap-sleep-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final meal = (await store.apply(
      StartEvent(
        operationId: OperationId('op-overlap-meal-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 23, 30),
        typeId: const EventTypeId('t-meal'),
        start: atUtc(2026, 12, 11, 23, 30, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    await store.apply(
      EndEvent(
        operationId: OperationId('op-overlap-meal-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 0, 0),
        eventId: meal.id,
        end: atUtc(2026, 12, 12, 0, 0, 60, 'Europe/Paris'),
        expectedRevision: meal.revisionId,
      ),
    );

    // A manual sleep entry from the previous night is closed on its own and
    // must not end the open sleep.
    final manual = (await store.apply(
      StartEvent(
        operationId: OperationId('op-overlap-manual-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 10, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 10, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    await store.apply(
      EndEvent(
        operationId: OperationId('op-overlap-manual-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 6, 10),
        eventId: manual.id,
        end: atUtc(2026, 12, 11, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: manual.revisionId,
      ),
    );

    final events = await store.history(person.id);
    final openSleeps = events.where(
      (event) => event.typeId.value == 't-sleep' && event.end == null,
    );
    expect(openSleeps.single.id, sleep.id);
    expect(events.where((event) => event.typeId.value == 't-meal'), hasLength(1));
    expect(
      events.where((event) => event.typeId.value == 't-sleep' && event.end != null),
      hasLength(1),
    );
  });

  test('a normal end closes an open interruption at the same instant', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final opened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-normal-end-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final interrupted = await store.apply(
      StartInterruption(
        operationId: OperationId('op-normal-end-interruption'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 1, 0),
        eventId: opened.id,
        start: atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris'),
        expectedRevision: opened.revisionId,
      ),
    );
    final current = (interrupted as Committed).event;
    final ended = await store.apply(
      EndEvent(
        operationId: OperationId('op-normal-end-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: current.id,
        end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: current.revisionId,
      ),
    );
    expect(ended, isA<Committed>());
    final gaps = await store.interruptionsFor(current.id);
    expect(gaps.single.end, isNotNull);
    expect(gaps.single.end!.utc, (ended as Committed).event.end!.utc);
    expect(gaps.single.knownDuration, const Duration(hours: 5, minutes: 10));
  });

  test('two independent open starts both remain and one end leaves the other', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final first = (await store.apply(
      StartEvent(
        operationId: OperationId('op-double-start-one'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final second = (await store.apply(
      StartEvent(
        operationId: OperationId('op-double-start-two'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 23, 40),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 40, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;

    final ended = await store.apply(
      EndEvent(
        operationId: OperationId('op-double-end-one'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 7, 10),
        eventId: first.id,
        end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: first.revisionId,
      ),
    );
    expect(ended, isA<Committed>());
    final events = await store.history(person.id);
    final open = events.where((event) => event.end == null).toList();
    expect(open.single.id, second.id);
  });
}

Future<({Person person, EventRecord event})> _night(SqliteStore store) async {
  final person = await store.ensureDefaultPerson();
  await store.ensureDefaultTypes();
  final opened = (await store.apply(
    StartEvent(
      operationId: OperationId('op-interruption-night-start'),
      personId: person.id,
      requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
      typeId: const EventTypeId('t-sleep'),
      start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
    ),
  ) as Committed).event;
  final closed = (await store.apply(
    EndEvent(
      operationId: OperationId('op-interruption-night-end'),
      personId: person.id,
      requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
      eventId: opened.id,
      end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
      expectedRevision: opened.revisionId,
    ),
  ) as Committed).event;
  return (person: person, event: closed);
}
