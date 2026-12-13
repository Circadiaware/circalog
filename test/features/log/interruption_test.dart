import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

final class _MutableClock implements Clock {
  _MutableClock(this.instant);

  Instant instant;

  @override
  Instant now() => instant;
}

void main() {
  test('start interruption and resume record a known gap', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final clock = _MutableClock(atUtc(2026, 12, 11, 23, 10, 60));
    final controller = LogController(store: store, clock: clock);
    addTearDown(controller.dispose);
    await controller.load();
    await controller.onTapType(const EventTypeId('t-sleep'));
    final active = controller.activeEventFor(const EventTypeId('t-sleep'))!;

    clock.instant = atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris');
    await controller.startInterruption(active.id);
    expect(controller.receipt, isA<Noted>());
    expect(
      (controller.receipt as Noted).text,
      'Interruption started 02:00',
    );
    final open = controller.interruptionsFor(active).single;
    expect(open.isOpen, isTrue);

    clock.instant = atUtc(2026, 12, 12, 2, 20, 60, 'Europe/Paris');
    await controller.resumeSleep(active.id, open.id);
    expect(
      (controller.receipt as Noted).text,
      'Sleep resumed 02:20',
    );
    final stored = await store.interruptionsFor(active.id);
    expect(stored.single.end!.local.minute, 20);
    expect(stored.single.knownDuration, const Duration(minutes: 20));

    clock.instant = atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris');
    expect(
      controller.sleepDurationFor(active),
      const Duration(hours: 7, minutes: 40),
    );
  });

  test('end at wake closes the night and the open interruption at one instant', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final clock = _MutableClock(atUtc(2026, 12, 11, 23, 10, 60));
    final controller = LogController(store: store, clock: clock);
    addTearDown(controller.dispose);
    await controller.load();
    await controller.onTapType(const EventTypeId('t-sleep'));
    final active = controller.activeEventFor(const EventTypeId('t-sleep'))!;

    clock.instant = atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris');
    await controller.startInterruption(active.id);
    clock.instant = atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris');
    await controller.endAtWake(active.id);

    expect(controller.receipt, isA<Saved>());
    expect(
      (controller.receipt as Saved).text,
      'Me · Sleep ended at wake 07:10',
    );
    expect(controller.activeEventFor(const EventTypeId('t-sleep')), isNull);
    final stored = await store.eventById(active.id);
    expect(stored!.end!.local.hour, 7);
    expect(stored.end!.local.minute, 10);
    final gaps = await store.interruptionsFor(active.id);
    expect(gaps.single.end!.utc, stored.end!.utc);
    expect(gaps.single.knownDuration, const Duration(hours: 5, minutes: 10));
  });

  test('an unknown duration is saved as a labelled gap', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris')),
    );
    addTearDown(controller.dispose);
    await controller.load();
    final person = controller.person!;
    final opened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-feature-unknown-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    await controller.load();

    await controller.addUnknownInterruption(opened.id, 20);
    expect(
      (controller.receipt as Noted).text,
      'About 20 min saved · placement unknown',
    );
    expect(
      controller.uncertainDurationFor(opened),
      const Duration(minutes: 20),
    );
    final gaps = await store.interruptionsFor(opened.id);
    expect(gaps.single.placementUnknown, isTrue);
    expect(gaps.single.start, isNull);
  });

  testWidgets('two independent starts show two tiles and end only the chosen one', (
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
    final first = (await store.apply(
      StartEvent(
        operationId: OperationId('op-widget-double-one'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final second = (await store.apply(
      StartEvent(
        operationId: OperationId('op-widget-double-two'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 23, 40),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 40, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris')),
    );
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.activeEvents, hasLength(2));

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(Key('active-${first.id.value}')), findsOneWidget);
    expect(find.byKey(Key('active-${second.id.value}')), findsOneWidget);

    await tester.tap(find.byKey(Key('end-active-${first.id.value}')));
    await tester.pumpAndSettle();
    expect(controller.activeEvents.single.id, second.id);
    expect(find.byKey(Key('active-${first.id.value}')), findsNothing);
  });

  testWidgets('a manual closed entry never closes the running tile', (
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
    final open = (await store.apply(
      StartEvent(
        operationId: OperationId('op-widget-manual-open'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final manual = (await store.apply(
      StartEvent(
        operationId: OperationId('op-widget-manual-closed-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 10, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 10, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    await store.apply(
      EndEvent(
        operationId: OperationId('op-widget-manual-closed-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 6, 10),
        eventId: manual.id,
        end: atUtc(2026, 12, 11, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: manual.revisionId,
      ),
    );

    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris')),
    );
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.activeEventFor(const EventTypeId('t-sleep'))!.id, open.id);

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('End sleep'), findsOneWidget);
    expect(find.text('Start sleep'), findsNothing);
    final stored = await store.eventById(open.id);
    expect(stored!.end, isNull);
  });
}
