import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  testWidgets('long-press on a saved Log entry duplicates Edit without breaking taps or semantics', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final person = await store.ensureDefaultPerson();
    final result = await store.apply(
      StartEvent(
        operationId: const OperationId('long-press-coffee'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed;
    final EventRecord event = result.event;
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 10, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    final edited = <EventId>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: LogScreen(
            controller: controller,
            onEditEvent: (row) => edited.add(row.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final handle = tester.ensureSemantics();

    final recent = find.byKey(Key('recent-${event.id.value}'));
    expect(recent, findsOneWidget);
    final recentNode = tester.getSemantics(recent);
    expect(recentNode.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(
      recentNode.getSemanticsData().hasAction(SemanticsAction.longPress),
      isTrue,
    );

    await tester.longPress(recent);
    await tester.pumpAndSettle();
    expect(edited, [event.id]);

    await tester.tap(recent);
    await tester.pumpAndSettle();
    expect(edited, [event.id, event.id]);

    await tester.tap(find.byKey(const Key('tile-t-coffee')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('log-receipt')), findsOneWidget);
    expect(find.bySemanticsLabel('Me, Coffee, Edit.'), findsOneWidget);

    edited.clear();
    // Holding a child action button must not be claimed by the parent receipt
    // long-press gesture.
    final held = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('receipt-edit'))),
    );
    await tester.pump(const Duration(milliseconds: 700));
    expect(edited, isEmpty);
    await held.cancel();
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const Key('log-receipt-longpress')));
    await tester.pumpAndSettle();
    expect(edited, hasLength(1));

    await tester.tap(find.byKey(const Key('receipt-edit')));
    await tester.pumpAndSettle();
    expect(edited, hasLength(2));

    handle.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('long-press does nothing when no editor route is wired', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final person = await store.ensureDefaultPerson();
    final event = (await store.apply(
      StartEvent(
        operationId: const OperationId('long-press-no-route'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 10, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    final recent = find.byKey(Key('recent-${event.id.value}'));
    expect(recent, findsOneWidget);
    await tester.longPress(recent);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
