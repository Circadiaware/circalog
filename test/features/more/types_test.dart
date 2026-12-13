import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  test('a definition edit preserves stored stage rows and the event', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final event = (await store.apply(
      StartEvent(
        operationId: OperationId('op-stage-preserve'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;

    final raw = sqlite.sqlite3.open(path);
    raw.execute(
      'INSERT INTO event_stages '
      '(id, event_id, stage_kind, at_utc, at_offset_minutes, at_zone, '
      'source, created_at_utc) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        'stage-1',
        event.id.value,
        'inBed',
        atUtc(2026, 12, 11, 23, 0, 60).utc.toIso8601String(),
        60,
        'Europe/Paris',
        'manual',
        DateTime.utc(2026, 12, 11, 22, 50).toIso8601String(),
      ],
    );
    raw.close();

    await store.updateEventType(
      sleepType().copyWith(
        kind: EventTypeKind.instant,
        pinned: true,
        pinnedPosition: 0,
        isDayMilestone: true,
        stageLabels: const <String>['In bed', 'Woke up'],
      ),
    );

    expect(await store.countStageRows(event.id), 1);
    final storedEvent = await store.eventById(event.id);
    expect(storedEvent!.start.utc, event.start.utc);
    expect(storedEvent.end, isNull);
    final storedType = await store.eventTypeById(const EventTypeId('t-sleep'));
    expect(storedType!.kind, EventTypeKind.instant);
    expect(storedType.isDayMilestone, isTrue);
    expect(storedType.stageLabels, <String>['In bed', 'Woke up']);
    await store.close();

    final reopened = await SqliteStore.open(path);
    addTearDown(() async {
      await reopened.close();
      await removeDatabaseFiles(path);
    });
    final persisted = await reopened.eventTypeById(
      const EventTypeId('t-sleep'),
    );
    expect(persisted!.isDayMilestone, isTrue);
    expect(persisted.stageLabels, <String>['In bed', 'Woke up']);
    expect(await reopened.countStageRows(event.id), 1);
  });

  test('tile order is deterministic after reopen and follows recent use', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    await store.createEventType(mealType());
    await store.createEventType(lightTherapyType());

    final clock = fakeClockAt(atUtc(2026, 12, 13, 12, 0, 60));
    final first = LogController(store: store, clock: clock);
    await first.load();
    final order = first.types.map((type) => type.id.value).toList();
    expect(order, <String>[
      't-sleep',
      't-coffee',
      't-light-therapy',
      't-meal',
    ]);
    first.dispose();
    await store.close();

    final reopened = await SqliteStore.open(path);
    final second = LogController(store: reopened, clock: clock);
    await second.load();
    expect(second.types.map((type) => type.id.value), order);
    second.dispose();
    await reopened.close();

    final recent = await SqliteStore.open(path);
    addTearDown(() async {
      await recent.close();
      await removeDatabaseFiles(path);
    });
    final third = LogController(store: recent, clock: clock);
    addTearDown(third.dispose);
    await third.load();

    final raw = sqlite.sqlite3.open(path);
    for (final suffix in <String>['1', '2']) {
      raw.execute(
        'INSERT INTO events (id, person_id, type_id, start_utc, '
        'start_offset_minutes, created_at_utc, modified_at_utc, revision_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        <Object?>[
          'event-meal-$suffix',
          person.id.value,
          't-meal',
          atUtc(2026, 12, 13, 11, 0, 60).utc.toIso8601String(),
          60,
          DateTime.utc(2026, 12, 13, 10, 0).toIso8601String(),
          DateTime.utc(2026, 12, 13, 10, 0).toIso8601String(),
          'revision-meal-$suffix',
        ],
      );
    }
    raw.close();
    await third.reloadTypes();
    expect(third.types.take(2).map((type) => type.id.value), <String>[
      't-sleep',
      't-coffee',
    ]);
    expect(third.types[2].id.value, 't-meal');

    recent.settings.usageWindowDays = 7;
    expect(recent.settings.usageWindowDays, 7);
  });
}
