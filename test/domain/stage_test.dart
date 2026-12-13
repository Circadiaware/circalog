import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/stage.dart';

import '../support/fixtures.dart';
import '../support/temp_database.dart';

/// Task 3.1: explicit stages. The default night stays a start and an end; a
/// four-stage night stores four independent observations; a late stage is
/// accepted only when its order is valid and is never silently reordered.
void main() {
  test('a default two-tap night records start and end only', () async {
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
        operationId: OperationId('op-stage-default-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final closed = (await store.apply(
      EndEvent(
        operationId: OperationId('op-stage-default-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;

    expect(await store.stagesFor(closed.id), isEmpty);
    expect(closed.start.local.hour, 23);
    expect(closed.end!.local.hour, 7);
  });

  test('a four-stage night survives close and reopen', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() => removeDatabaseFiles(path));
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();

    var event = (await store.apply(
      StartEvent(
        operationId: OperationId('op-stage-four-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 21, 50),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 22, 50, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    event = (await store.apply(
      EndEvent(
        operationId: OperationId('op-stage-four-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: event.id,
        end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: event.revisionId,
      ),
    ) as Committed).event;

    final stages = <StageKind, DateTime>{
      StageKind.inBed: atUtc(
        2026,
        12,
        11,
        22,
        50,
        60,
        'Europe/Paris',
      ).utc,
      StageKind.sleepStart: atUtc(
        2026,
        12,
        11,
        23,
        10,
        60,
        'Europe/Paris',
      ).utc,
      StageKind.wake: atUtc(
        2026,
        12,
        12,
        7,
        0,
        60,
        'Europe/Paris',
      ).utc,
      StageKind.outOfBed: atUtc(
        2026,
        12,
        12,
        7,
        10,
        60,
        'Europe/Paris',
      ).utc,
    };
    for (final entry in stages.entries) {
      final result = await store.apply(
        SetStage(
          operationId: OperationId('op-stage-${entry.key.name}'),
          personId: person.id,
          requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
          eventId: event.id,
          kind: entry.key,
          at: Instant(
            utc: entry.value,
            offsetMinutes: 60,
            zoneName: 'Europe/Paris',
          ),
          expectedRevision: event.revisionId,
        ),
      );
      expect(result, isA<Committed>());
      event = (result as Committed).event;
    }
    await store.close();

    final reopened = await SqliteStore.open(path);
    addTearDown(reopened.close);
    final stored = await reopened.stagesFor(event.id);
    expect(stored, hasLength(4));
    expect(stored.map((stage) => stage.kind), <StageKind>[
      StageKind.inBed,
      StageKind.sleepStart,
      StageKind.wake,
      StageKind.outOfBed,
    ]);
    for (final stage in stored) {
      expect(stage.at.utc, stages[stage.kind]);
      expect(stage.at.offsetMinutes, 60);
      expect(stage.at.zoneName, 'Europe/Paris');
      expect(stage.source, StageSource.manual);
    }
  });

  test('a late missed stage is accepted only when its order is valid', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();

    var event = (await store.apply(
      StartEvent(
        operationId: OperationId('op-stage-late-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 0),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 0, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    event = (await store.apply(
      EndEvent(
        operationId: OperationId('op-stage-late-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 0),
        eventId: event.id,
        end: atUtc(2026, 12, 12, 7, 0, 60, 'Europe/Paris'),
        expectedRevision: event.revisionId,
      ),
    ) as Committed).event;

    // Sleep start and wake are recorded first; in bed is the missed stage.
    final withSleepStart = await store.apply(
      SetStage(
        operationId: OperationId('op-stage-late-sleep-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: event.id,
        kind: StageKind.sleepStart,
        at: atUtc(2026, 12, 11, 23, 20, 60, 'Europe/Paris'),
        expectedRevision: event.revisionId,
      ),
    );
    expect(withSleepStart, isA<Committed>());
    event = (withSleepStart as Committed).event;
    final withWake = await store.apply(
      SetStage(
        operationId: OperationId('op-stage-late-wake'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 1),
        eventId: event.id,
        kind: StageKind.wake,
        at: atUtc(2026, 12, 12, 7, 0, 60, 'Europe/Paris'),
        expectedRevision: event.revisionId,
      ),
    );
    expect(withWake, isA<Committed>());
    event = (withWake as Committed).event;

    // The missed in-bed stage is valid because it precedes the sleep start.
    final inserted = await store.apply(
      SetStage(
        operationId: OperationId('op-stage-late-in-bed'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 2),
        eventId: event.id,
        kind: StageKind.inBed,
        at: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
        expectedRevision: event.revisionId,
      ),
    );
    expect(inserted, isA<Committed>());
    event = (inserted as Committed).event;
    expect(
      (await store.stagesFor(event.id)).map((stage) => stage.kind),
      <StageKind>[StageKind.inBed, StageKind.sleepStart, StageKind.wake],
    );

    // A sleep start after the recorded wake is an order issue, not a reorder.
    final rejected = await store.apply(
      SetStage(
        operationId: OperationId('op-stage-late-invalid'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 3),
        eventId: event.id,
        kind: StageKind.sleepStart,
        at: atUtc(2026, 12, 12, 8, 0, 60, 'Europe/Paris'),
        expectedRevision: event.revisionId,
      ),
    );
    expect(rejected, isA<Rejected>());
    expect((rejected as Rejected).issue.field, 'stage');
    final unchanged = await store.stagesFor(event.id);
    expect(
      unchanged.singleWhere((stage) => stage.kind == StageKind.sleepStart).at
          .local
          .minute,
      20,
    );
    expect(
      (await store.eventById(event.id))!.revisionId,
      event.revisionId,
    );
  });

  test('an open bedtime-only event carries inBed without inferring onset', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();

    var event = (await store.apply(
      StartEvent(
        operationId: OperationId('op-stage-open-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 55),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 0, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final inBed = await store.apply(
      SetStage(
        operationId: OperationId('op-stage-open-in-bed'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 56),
        eventId: event.id,
        kind: StageKind.inBed,
        at: atUtc(2026, 12, 11, 22, 50, 60, 'Europe/Paris'),
        expectedRevision: event.revisionId,
      ),
    );
    expect(inBed, isA<Committed>());
    event = (inBed as Committed).event;

    final stored = await store.stagesFor(event.id);
    expect(stored, hasLength(1));
    expect(stored.single.kind, StageKind.inBed);
    expect(
      stored.where((stage) => stage.kind == StageKind.sleepStart),
      isEmpty,
    );

    // A wake observation without an end cannot be stored on an open event.
    final wake = await store.apply(
      SetStage(
        operationId: OperationId('op-stage-open-wake'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 7, 0),
        eventId: event.id,
        kind: StageKind.wake,
        at: atUtc(2026, 12, 12, 7, 0, 60, 'Europe/Paris'),
        expectedRevision: event.revisionId,
      ),
    );
    expect(wake, isA<Rejected>());
    expect(await store.stagesFor(event.id), hasLength(1));
  });
}
