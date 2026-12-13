import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/stage.dart';
import 'package:circalog/features/editor/editor_controller.dart';
import 'package:circalog/features/editor/event_editor.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 3.1 editor journeys: the default night shows no invented onset, the
/// optional four stages persist through Save and reopen, and a missed stage is
/// accepted only when its order is valid.
void main() {
  testWidgets('the editor can store a four-stage night and reopen it', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final closed = await _closedNight(store, person.id);

    final controller = EditorController(
      store: store,
      event: closed,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('open-editor'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (context) =>
                        EventEditor(controller: controller),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-editor')));
    await tester.pumpAndSettle();

    expect(find.text('Sleep stages'), findsOneWidget);
    expect(find.byKey(const Key('stage-inBed')), findsOneWidget);
    expect(find.byKey(const Key('stage-sleepStart')), findsOneWidget);
    expect(find.byKey(const Key('stage-wake')), findsOneWidget);
    expect(find.byKey(const Key('stage-outOfBed')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('stage-inBed')),
      '2026-12-11 22:50',
    );
    await tester.enterText(
      find.byKey(const Key('stage-sleepStart')),
      '2026-12-11 23:10',
    );
    await tester.enterText(
      find.byKey(const Key('stage-wake')),
      '2026-12-12 07:00',
    );
    await tester.enterText(
      find.byKey(const Key('stage-outOfBed')),
      '2026-12-12 07:10',
    );
    await tester.pump();
    expect(find.byKey(const Key('editor-issue')), findsNothing);
    expect(controller.canSave, isTrue);

    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pumpAndSettle();

    final stored = await store.stagesFor(closed.id);
    expect(stored, hasLength(4));
    expect(stored.map((stage) => stage.kind), <StageKind>[
      StageKind.inBed,
      StageKind.sleepStart,
      StageKind.wake,
      StageKind.outOfBed,
    ]);
    expect(
      stored.singleWhere((stage) => stage.kind == StageKind.sleepStart).at.local
          .hour,
      23,
    );

    final reopened = EditorController(
      store: store,
      event: (await store.eventById(closed.id))!,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 9, 0, 60)),
    );
    addTearDown(reopened.dispose);
    await reopened.loadDetails();
    expect(reopened.stageFor(StageKind.inBed), isNotNull);
    expect(reopened.stageFor(StageKind.sleepStart), isNotNull);
    expect(reopened.stageFor(StageKind.wake), isNotNull);
    expect(reopened.stageFor(StageKind.outOfBed), isNotNull);
  });

  test('a default night keeps no stage rows when only the start changes', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final closed = await _closedNight(store, person.id);

    final controller = EditorController(
      store: store,
      event: closed,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(controller.dispose);
    await controller.loadDetails();
    expect(controller.stageFor(StageKind.inBed), isNull);

    controller.setStartWallClock(DateTime.utc(2026, 12, 11, 23, 0));
    expect(controller.canSave, isTrue);
    expect(await controller.save(), isTrue);

    final stored = await store.eventById(closed.id);
    expect(stored!.start.local.minute, 0);
    expect(await store.stagesFor(closed.id), isEmpty);
  });

  test('a missed stage after the wake is an issue, not a reorder', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    var closed = await _closedNight(store, person.id);
    final sleepStart = await store.apply(
      SetStage(
        operationId: OperationId('op-editor-stage-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: closed.id,
        kind: StageKind.sleepStart,
        at: atUtc(2026, 12, 11, 23, 20, 60, 'Europe/Paris'),
        expectedRevision: closed.revisionId,
      ),
    );
    closed = (sleepStart as Committed).event;

    final controller = EditorController(
      store: store,
      event: closed,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 5, 60)),
    );
    addTearDown(controller.dispose);
    await controller.loadDetails();

    // The missed in-bed stage is valid and accepted.
    controller.setStageWallClock(
      StageKind.inBed,
      DateTime.utc(2026, 12, 11, 23, 10),
    );
    expect(controller.issue, isNull);
    expect(controller.canSave, isTrue);

    // A sleep start after the fixed end is invalid and blocks Save.
    controller.setStageWallClock(
      StageKind.sleepStart,
      DateTime.utc(2026, 12, 12, 8, 0),
    );
    expect(controller.issue, isNotNull);
    expect(controller.issue!.field, 'stage');
    expect(controller.canSave, isFalse);
    expect(await controller.save(), isFalse);
    final stored = await store.stagesFor(closed.id);
    expect(
      stored.singleWhere((stage) => stage.kind == StageKind.sleepStart).at.local
          .minute,
      20,
    );
  });
}

Future<EventRecord> _closedNight(SqliteStore store, PersonId personId) async {
  final opened = (await store.apply(
    StartEvent(
      operationId: OperationId('op-editor-stage-night-start'),
      personId: personId,
      requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
      typeId: const EventTypeId('t-sleep'),
      start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
    ),
  ) as Committed).event;
  final closed = (await store.apply(
    EndEvent(
      operationId: OperationId('op-editor-stage-night-end'),
      personId: personId,
      requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
      eventId: opened.id,
      end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
      expectedRevision: opened.revisionId,
    ),
  ) as Committed).event;
  return closed;
}
