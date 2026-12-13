import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/editor/editor_controller.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  test('corrects the start and never moves the fixed end', () async {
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
        operationId: OperationId('op-correct-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final closed = (await store.apply(
      EndEvent(
        operationId: OperationId('op-correct-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;

    final editor = EditorController(
      store: store,
      event: closed,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(editor.dispose);

    expect(editor.canSave, isFalse);
    editor.setStartWallClock(DateTime.utc(2026, 12, 11, 23, 0));
    expect(editor.issue, isNull);
    expect(editor.canSave, isTrue);
    expect(
      editor.previewText,
      '11 Dec 23:00 → 12 Dec 07:10 · 8 h 10 · End unchanged',
    );

    expect(await editor.save(), isTrue);

    final stored = await store.eventById(closed.id);
    expect(stored, isNotNull);
    expect(stored!.start.local.hour, 23);
    expect(stored.start.local.minute, 0);
    expect(stored.start.offsetMinutes, 60);
    expect(stored.start.zoneName, 'Europe/Paris');
    expect(stored.end!.utc, closed.end!.utc);
    expect(stored.end!.local.hour, 7);
    expect(stored.end!.local.minute, 10);
    expect(stored.end!.offsetMinutes, 60);
    expect(stored.end!.zoneName, 'Europe/Paris');
    expect(stored.revisionId, isNot(closed.revisionId));
    expect(stored.parentRevisionId, closed.revisionId);
  });

  test('an invalid order shows an issue and writes nothing', () async {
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
        operationId: OperationId('op-invalid-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    ) as Committed).event;
    final closed = (await store.apply(
      EndEvent(
        operationId: OperationId('op-invalid-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;

    final editor = EditorController(
      store: store,
      event: closed,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(editor.dispose);

    editor.setStartWallClock(DateTime.utc(2026, 12, 12, 8, 0));
    expect(editor.issue, isNotNull);
    expect(editor.issue!.message, contains('before the end'));
    expect(editor.canSave, isFalse);
    expect(await editor.save(), isFalse);
    final stored = await store.eventById(closed.id);
    expect(stored!.start.utc, closed.start.utc);
  });

  test('a stale revision is reported and never overwrites the newer start', () async {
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
        operationId: OperationId('op-stale-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    ) as Committed).event;
    final closed = (await store.apply(
      EndEvent(
        operationId: OperationId('op-stale-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;

    final editor = EditorController(
      store: store,
      event: closed,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(editor.dispose);

    final newer = await store.apply(
      CorrectStart(
        operationId: OperationId('op-newer-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 7, 30),
        eventId: closed.id,
        start: atUtc(2026, 12, 11, 23, 5, 60),
        expectedRevision: closed.revisionId,
      ),
    );
    expect(newer, isA<Committed>());

    editor.setStartWallClock(DateTime.utc(2026, 12, 11, 23, 0));
    expect(await editor.save(), isFalse);
    expect(editor.issue?.message, contains('changed'));
    final stored = await store.eventById(closed.id);
    expect(stored!.start.local.hour, 23);
    expect(stored.start.local.minute, 5);
  });
}
