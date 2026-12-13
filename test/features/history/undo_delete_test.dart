import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/history/history_screen.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  test('the Undo window defaults to 15 minutes and persists', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    expect(store.settings.undoWindowMinutes, 15);
    store.settings.undoWindowMinutes = 5;
    expect(store.settings.undoWindowMinutes, 5);
    store.settings.undoWindowMinutes = 9999;
    expect(store.settings.undoWindowMinutes, 1440);
    await store.close();

    final reopened = await SqliteStore.open(path);
    addTearDown(() async {
      await reopened.close();
      await removeDatabaseFiles(path);
    });
    expect(reopened.settings.undoWindowMinutes, 1440);
  });

  test('undo end inside the window reopens the interval', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final clock = _MutableClock(atUtc(2026, 12, 11, 23, 10, 60));
    final controller = LogController(store: store, clock: clock);
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await removeDatabaseFiles(path);
    });
    await controller.load();

    await controller.onTapType(const EventTypeId('t-sleep'));
    expect(controller.receipt, isA<Saved>());
    clock.instant = atUtc(2026, 12, 12, 7, 10, 60);
    await controller.onTapType(const EventTypeId('t-sleep'));
    expect(controller.receipt, isA<Saved>());
    expect(
      controller.activeEventFor(const EventTypeId('t-sleep')),
      isNull,
    );

    await controller.undoLastStep();

    expect(controller.receipt, isA<Undone>());
    expect(
      controller.activeEventFor(const EventTypeId('t-sleep')),
      isNotNull,
    );
    final events = await store.history(controller.person!.id);
    expect(events.single.end, isNull);
  });

  test('undo after the configured window writes nothing', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final clock = _MutableClock(atUtc(2026, 12, 11, 16, 5, 60));
    final controller = LogController(store: store, clock: clock);
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await removeDatabaseFiles(path);
    });
    await controller.load();
    await controller.onTapType(const EventTypeId('t-coffee'));

    clock.instant = atUtc(2026, 12, 11, 16, 21, 60);
    await controller.undoLastStep();

    expect(controller.receipt, isA<Failed>());
    expect(
      (controller.receipt as Failed).text,
      'The 15 min Undo window has passed.',
    );
    expect(
      await store.history(controller.person!.id),
      hasLength(1),
    );
    expect(
      (await store.history(
        controller.person!.id,
        includeDeleted: true,
      )).single.isDeleted,
      isFalse,
    );
  });

  test('undo start retracts the tile but keeps a tombstone row', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 23, 10, 60)),
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await removeDatabaseFiles(path);
    });
    await controller.load();
    await controller.onTapType(const EventTypeId('t-sleep'));
    final started = controller.activeEventFor(const EventTypeId('t-sleep'))!;

    await controller.undoLastStep();

    expect(controller.receipt, isA<Undone>());
    expect(
      controller.activeEventFor(const EventTypeId('t-sleep')),
      isNull,
    );
    expect(await store.history(controller.person!.id), isEmpty);
    final all = await store.history(
      controller.person!.id,
      includeDeleted: true,
    );
    expect(all, hasLength(1));
    expect(all.single.id, started.id);
    expect(all.single.isDeleted, isTrue);
    expect(all.single.deletionKind, 'undo-start');
    expect(all.single.parentRevisionId, started.revisionId);
    expect(await store.countEvents(controller.person!.id), 0);
  });

  testWidgets('a changed entry shows its difference before undo', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 23, 10, 60)),
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await removeDatabaseFiles(path);
    });
    await controller.load();
    await controller.onTapType(const EventTypeId('t-sleep'));
    final started = controller.activeEventFor(const EventTypeId('t-sleep'))!;
    final ended = await store.apply(
      EndEvent(
        operationId: OperationId('op-changed-end'),
        personId: controller.person!.id,
        requestedAt: DateTime.utc(2026, 12, 12, 7, 10),
        eventId: started.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: started.revisionId,
      ),
    );
    expect(ended, isA<Committed>());

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('undo-difference')), findsOneWidget);
    expect(find.textContaining('End added'), findsOneWidget);
    expect(
      (await store.eventById(started.id))!.isDeleted,
      isFalse,
    );

    await tester.tap(find.byKey(const Key('undo-confirm')));
    await tester.pumpAndSettle();

    expect(controller.pendingUndoDifference, isNull);
    expect(
      (await store.eventById(started.id))!.isDeleted,
      isTrue,
    );
    expect(find.textContaining('start retracted'), findsOneWidget);
  });

  test('Delete writes a marker and Restore recovers the same row', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final event = (await store.apply(
      StartEvent(
        operationId: OperationId('op-delete-coffee'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;

    await store.apply(
      DeleteEvent(
        operationId: OperationId('op-delete'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 16, 10),
        eventId: event.id,
        expectedRevision: event.revisionId,
      ),
    );
    expect(await store.history(person.id), isEmpty);
    expect(await store.countEvents(person.id), 0);
    final tombstone = (await store.history(
      person.id,
      includeDeleted: true,
    )).single;
    expect(tombstone.isDeleted, isTrue);
    expect(tombstone.deletionKind, 'delete');
    expect(tombstone.start.utc, event.start.utc);

    await store.apply(
      RestoreEvent(
        operationId: OperationId('op-restore'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 16, 11),
        eventId: tombstone.id,
        expectedRevision: tombstone.revisionId,
      ),
    );
    final restored = await store.eventById(event.id);
    expect(restored!.isDeleted, isFalse);
    expect(restored.start.utc, event.start.utc);
    expect(await store.history(person.id), hasLength(1));
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
  });

  testWidgets('History offers recoverable Delete and Restore', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final person = await store.ensureDefaultPerson();
    final types = await store.ensureDefaultTypes();
    final event = (await store.apply(
      StartEvent(
        operationId: OperationId('op-history-delete'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: HistoryScreen(
            store: store,
            person: person,
            types: types,
            clock: fakeClockAt(atUtc(2026, 12, 11, 17, 0, 60)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${event.id.value}')), findsOneWidget);

    await tester.tap(find.byKey(Key('history-delete-${event.id.value}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('history-delete-confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(Key('history-${event.id.value}')), findsNothing);
    expect(
      (await store.eventById(event.id))!.isDeleted,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('history-show-deleted')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${event.id.value}')), findsOneWidget);
    expect(find.textContaining('Deleted'), findsOneWidget);

    await tester.tap(find.byKey(Key('history-restore-${event.id.value}')));
    await tester.pumpAndSettle();
    expect(
      (await store.eventById(event.id))!.isDeleted,
      isFalse,
    );
    expect(find.byKey(Key('history-${event.id.value}')), findsOneWidget);
  });
}

final class _MutableClock implements Clock {
  _MutableClock(this.instant);

  Instant instant;

  @override
  Instant now() => instant;
}
