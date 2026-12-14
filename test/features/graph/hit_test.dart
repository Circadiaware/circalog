import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/graph/graph_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 5.2: drawing and hit testing share one geometry. Every drawn rect maps
/// back to the owning EventId, split records resolve to one event at either
/// side of a day boundary, overlap lanes stay separately hittable, and List
/// selection agrees with the plot.
void main() {
  final clock = fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60));

  Future<({SqliteStore store, EventRecord sleep})> seedNight() async {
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
        operationId: OperationId('op-hit-sleep-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    ) as Committed).event;
    final sleep = (await store.apply(
      EndEvent(
        operationId: OperationId('op-hit-sleep-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    return (store: store, sleep: sleep);
  }

  Future<GraphScreenState> pumpGraph(
    WidgetTester tester,
    SqliteStore store, {
    Size size = const Size(1200, 800),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final person = await store.ensureDefaultPerson();
    final types = await store.types();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: types,
            clock: clock,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<GraphScreenState>(find.byType(GraphScreen));
  }

  testWidgets('a sleep rect crossing midnight is painted and hit under one EventId', (
    tester,
  ) async {
    final data = await seedNight();
    final state = await pumpGraph(tester, data.store);
    final controller = state.controller;
    expect(controller.error, isNull);
    expect(controller.records, hasLength(1));

    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    final rect = geometry.rects[data.sleep.id];
    expect(rect, isNotNull);
    expect(rect!.height, greaterThan(20));
    expect(geometry.hitTest(rect.center), data.sleep.id);
    final mark = geometry.segments
        .singleWhere((segment) => segment.mark.eventId == data.sleep.id)
        .mark;
    expect(mark.start.local.day, 11);
    expect(mark.end!.local.day, 12);

    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    await tester.tapAt(origin + rect.center);
    await tester.pumpAndSettle();
    expect(controller.selectedId, data.sleep.id);
    expect(geometry.segmentsFor(data.sleep.id), hasLength(1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('overlap lanes draw separate rects and each centre hits its own event', (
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
    await store.createEventType(mealType());
    await store.createEventType(lightTherapyType());
    final mealOpened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-hit-meal-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 12, 0),
        typeId: const EventTypeId('t-meal'),
        start: atUtc(2026, 12, 11, 14, 0, 60),
      ),
    ) as Committed).event;
    final meal = (await store.apply(
      EndEvent(
        operationId: OperationId('op-hit-meal-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 13, 0),
        eventId: mealOpened.id,
        end: atUtc(2026, 12, 11, 15, 0, 60),
        expectedRevision: mealOpened.revisionId,
      ),
    ) as Committed).event;
    final lightOpened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-hit-light-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 12, 30),
        typeId: const EventTypeId('t-light-therapy'),
        start: atUtc(2026, 12, 11, 14, 30, 60),
      ),
    ) as Committed).event;
    final light = (await store.apply(
      EndEvent(
        operationId: OperationId('op-hit-light-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 13, 30),
        eventId: lightOpened.id,
        end: atUtc(2026, 12, 11, 15, 30, 60),
        expectedRevision: lightOpened.revisionId,
      ),
    ) as Committed).event;

    final state = await pumpGraph(tester, store);
    final controller = state.controller;
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    final mealRect = geometry.rects[meal.id]!;
    final lightRect = geometry.rects[light.id]!;
    expect(mealRect.left, isNot(lightRect.left));
    expect(geometry.hitTest(mealRect.center), meal.id);
    expect(geometry.hitTest(lightRect.center), light.id);
    final lanes = geometry.segments
        .where(
          (segment) =>
              segment.mark.eventId == meal.id ||
              segment.mark.eventId == light.id,
        )
        .map((segment) => segment.mark.lane)
        .toSet();
    expect(lanes, <int>{0, 1});

    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    await tester.tapAt(origin + lightRect.center);
    await tester.pumpAndSettle();
    expect(controller.selectedId, light.id);
    await tester.tapAt(origin + mealRect.center);
    await tester.pumpAndSettle();
    expect(controller.selectedId, meal.id);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('either side of a day boundary selects one record and List agrees', (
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
    await store.createEventType(mealType());
    final opened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-hit-boundary-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 10, 0),
        typeId: const EventTypeId('t-meal'),
        start: atUtc(2026, 12, 11, 11, 0, 60),
      ),
    ) as Committed).event;
    final meal = (await store.apply(
      EndEvent(
        operationId: OperationId('op-hit-boundary-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 12, 0),
        eventId: opened.id,
        end: atUtc(2026, 12, 11, 13, 0, 60),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;

    final state = await pumpGraph(tester, store);
    final controller = state.controller;
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    final rects = geometry.rectsByEvent[meal.id]!;
    expect(rects, hasLength(2));
    expect(geometry.hitTest(rects[0].center), meal.id);
    expect(geometry.hitTest(rects[1].center), meal.id);

    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    await tester.tapAt(origin + rects[0].center);
    await tester.pumpAndSettle();
    expect(controller.selectedId, meal.id);
    await tester.tapAt(origin + rects[1].center);
    await tester.pumpAndSettle();
    expect(controller.selectedId, meal.id);
    expect(controller.records, hasLength(1));

    expect(geometry.rects.keys.toSet(), controller.model.eventIds);
    await tester.tap(find.byKey(const Key('graph-list-toggle')));
    await tester.pumpAndSettle();
    final tile = find.byKey(Key('graph-list-${meal.id.value}'));
    expect(tile, findsOneWidget);
    expect(tester.widget<ListTile>(tile).selected, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('Previous, Next, Fit and Zoom change the range and scale', (
    tester,
  ) async {
    final data = await seedNight();
    final state = await pumpGraph(tester, data.store);
    final controller = state.controller;
    final initialStart = controller.window.startDate;
    await controller.previousRange();
    expect(
      controller.window.startDate.isBefore(initialStart),
      isTrue,
    );
    await controller.nextRange();
    expect(controller.window.startDate, initialStart);
    controller.zoomIn();
    expect(controller.zoom, greaterThan(1));
    controller.setPan(0.5);
    expect(controller.pan, greaterThan(0));
    controller.fit();
    expect(controller.zoom, 1);
    expect(controller.pan, 0);
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('multi-step horizontal drag pan accumulates both deltas', (
    tester,
  ) async {
    final data = await seedNight();
    final state = await pumpGraph(tester, data.store);
    final controller = state.controller;
    controller.zoomIn();
    await tester.pumpAndSettle();
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    final span = geometry.plotRect.width * (controller.zoom - 1);
    expect(span, greaterThan(0));
    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    final start = origin + geometry.plotRect.center;

    final gesture = await tester.startGesture(start);
    // First movement crosses the gesture recognizer's touch slop.
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    var afterFirst = controller.pan;
    if (afterFirst == 0) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump();
      afterFirst = controller.pan;
    }
    expect(afterFirst, greaterThan(0));
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    final afterSecond = controller.pan;
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      afterSecond - afterFirst,
      closeTo(20 / span, 0.03),
      reason: 'each drag step must add to the accumulated pan, not replace it',
    );
    expect(afterSecond, greaterThan(afterFirst));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
