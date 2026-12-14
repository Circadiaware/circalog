import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/editor/editor_controller.dart';
import 'package:circalog/features/editor/event_editor.dart';
import 'package:circalog/features/graph/graph_controller.dart';
import 'package:circalog/features/graph/graph_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 5.4: dated drafts with one-hour interval suggestions, dense chooser,
/// List equivalence with filters and Show all, personal views saved per person,
/// long-press legend settings, and the shared editor's Undo/Redo, independent
/// date and time fields, Now per field and invalid-order flag.
void main() {
  final clock = fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60));

  Future<({SqliteStore store, String path, EventRecord sleep})> seed({
    bool withCoffee = true,
  }) async {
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
        operationId: OperationId('op-draft-sleep-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    ) as Committed).event;
    final sleep = (await store.apply(
      EndEvent(
        operationId: OperationId('op-draft-sleep-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    if (withCoffee) {
      await store.apply(
        StartEvent(
          operationId: OperationId('op-draft-coffee'),
          personId: person.id,
          requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
          typeId: const EventTypeId('t-coffee'),
          start: atUtc(2026, 12, 11, 16, 5, 60),
        ),
      );
    }
    return (store: store, path: path, sleep: sleep);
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

  testWidgets('tap on empty space opens a dated draft at the selected hour with a one-hour suggestion', (
    tester,
  ) async {
    final data = await seed();
    final state = await pumpGraph(tester, data.store);
    final controller = state.controller;
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    // 11 December is row 5 in the default 6-12 December range; 14:00 local
    // is two elapsed hours after the noon boundary.
    final row = controller.model.rows.singleWhere((r) => r.label == '11 Dec');
    final rect = geometry.columnRects[row.index];
    final localTarget = DateTime.utc(2026, 12, 11, 14, 0);
    final offset = controller.zone.offsetAt(localTarget);
    final utcTarget = localTarget.subtract(Duration(minutes: offset));
    final fraction =
        utcTarget.difference(row.startUtc).inMilliseconds /
        row.endUtc.difference(row.startUtc).inMilliseconds;
    final emptyPoint = Offset(
      rect.center.dx,
      geometry.plotRect.top + fraction * geometry.plotRect.height,
    );
    expect(geometry.hitTest(emptyPoint), isNull);
    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    await tester.tapAt(origin + emptyPoint);
    await tester.pumpAndSettle();

    expect(controller.draft, isNotNull);
    expect(controller.draft!.typeId, const EventTypeId('t-sleep'));
    expect(controller.draft!.start.local.hour, 14);
    expect(controller.draft!.start.local.minute, 0);
    expect(controller.draft!.end, isNotNull);
    expect(controller.draft!.end!.utc.difference(controller.draft!.start.utc),
        const Duration(hours: 1));
    expect(find.byKey(const Key('draft-editor')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('draft-date')))
          .controller!
          .text,
      '2026-12-11',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('draft-time')))
          .controller!
          .text,
      '14:00',
    );
    expect(
      find.text(CircalogStringsProxy.suggestionOneHour),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('draft-save')));
    await tester.pumpAndSettle();
    expect(controller.draft, isNull);
    final events = await data.store.history((await data.store.ensureDefaultPerson()).id);
    final created = events.where((event) => event.id != data.sleep.id).toList();
    expect(created, hasLength(2)); // sleep night + new closed one-hour interval
    final drafted = created.singleWhere(
      (event) => event.typeId == const EventTypeId('t-sleep'),
    );
    expect(drafted.start.local.hour, 14);
    expect(drafted.end!.local.hour, 15);
    expect(drafted.end!.utc.difference(drafted.start.utc), const Duration(hours: 1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('+ Add without a selected date starts from today and List matches filtered plots', (
    tester,
  ) async {
    final data = await seed();
    final state = await pumpGraph(tester, data.store);
    final controller = state.controller;
    await tester.tap(find.byKey(const Key('graph-add')));
    await tester.pumpAndSettle();
    expect(controller.draft, isNotNull);
    final start = controller.draft!.start;
    final today = clock.now().local;
    expect(start.local.year, today.year);
    expect(start.local.month, today.month);
    expect(start.local.day, today.day);
    expect(controller.draft!.end!.utc.difference(start.utc), const Duration(hours: 1));
    await tester.tap(find.byKey(const Key('draft-cancel')));
    await tester.pumpAndSettle();
    expect(controller.draft, isNull);

    final allIds = controller.model.eventIds;
    expect(allIds, hasLength(2));
    final geometryAll = controller.geometryFor(
      tester.getSize(find.byKey(const Key('graph-paint'))),
    );
    expect(geometryAll.rects.keys.toSet(), allIds);
    controller.setFilters(
      const GraphFilters(typeIds: <EventTypeId>{EventTypeId('t-sleep')}),
    );
    await tester.pumpAndSettle();
    expect(controller.model.eventIds, hasLength(1));
    final geometry = controller.geometryFor(
      tester.getSize(find.byKey(const Key('graph-paint'))),
    );
    expect(geometry.rects.keys.toSet(), controller.model.eventIds);
    expect(
      controller.model.records.single.typeId,
      const EventTypeId('t-sleep'),
    );

    await tester.tap(find.byKey(const Key('graph-list-toggle')));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsOneWidget);
    expect(
      find.byKey(Key('graph-list-${controller.model.records.single.id.value}')),
      findsOneWidget,
    );
    controller.showAll();
    await tester.pumpAndSettle();
    expect(controller.filters.isActive, isFalse);
    expect(controller.model.eventIds, hasLength(2));
    expect(find.byType(ListTile), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('dense marks open a chooser and both choices select their own record', (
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
        operationId: OperationId('op-dense-coffee-1'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;
    final second = (await store.apply(
      StartEvent(
        operationId: OperationId('op-dense-coffee-2'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;
    final state = await pumpGraph(tester, store);
    final controller = state.controller;
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    final rect = geometry.rects[first.id]!;
    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    await tester.tapAt(origin + rect.center);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('graph-chooser')), findsOneWidget);
    expect(find.byKey(Key('graph-chooser-${first.id.value}')), findsOneWidget);
    expect(find.byKey(Key('graph-chooser-${second.id.value}')), findsOneWidget);
    expect(controller.selectedId, isNull);
    await tester.tap(find.byKey(Key('graph-chooser-${second.id.value}')));
    await tester.pumpAndSettle();
    expect(controller.selectedId, second.id);
    expect(find.byKey(const Key('editor-start')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('personal view persists per person and long-press legend opens its settings', (
    tester,
  ) async {
    final data = await seed();
    final state = await pumpGraph(tester, data.store);
    final controller = state.controller;
    final person = await data.store.ensureDefaultPerson();

    await tester.tap(find.byKey(const Key('graph-view-settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('graph-view-dialog')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('graph-view-name')),
      'Wake time + light',
    );
    await tester.tap(find.byKey(const Key('graph-view-markers')));
    await tester.tap(find.byKey(const Key('graph-view-durations')));
    await tester.tap(find.byKey(const Key('graph-view-colour')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('amber').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('graph-view-save')));
    await tester.pumpAndSettle();
    expect(controller.view.name, 'Wake time + light');
    expect(controller.view.endpointMarkers, isTrue);
    expect(controller.view.durations, isTrue);
    expect(controller.view.colour, 'amber');
    expect(data.store.settings.read(controller.viewSettingKey), isNotNull);

    // Reopening the controller reads the saved personal view.
    final reopened = GraphController(
      store: data.store,
      person: person,
      types: await data.store.types(),
      clock: clock,
    );
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.view.name, 'Wake time + light');
    expect(reopened.view.endpointMarkers, isTrue);
    expect(reopened.view.durations, isTrue);
    expect(reopened.view.colour, 'amber');

    // Another person has their own view setting.
    final inez = await data.store.createPerson(inezPerson());
    final inezController = GraphController(
      store: data.store,
      person: inez,
      types: await data.store.types(),
      clock: clock,
    );
    addTearDown(inezController.dispose);
    await inezController.load();
    expect(inezController.view.name, 'Standard');

    // Long-pressing a legend item opens the same settings for this person.
    await tester.longPress(
      find.byKey(const Key('graph-legend-t-coffee')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('graph-legend-settings')), findsOneWidget);
    await tester.tap(find.byKey(const Key('graph-view-labels')));
    await tester.tap(find.byKey(const Key('graph-view-save')));
    await tester.pumpAndSettle();
    expect(controller.view.labels, isFalse);
    expect(data.store.settings.read(controller.viewSettingKey), contains('"labels":false'));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('shared editor has Undo/Redo, independent date and time fields, Now per field and invalid-order flag', (
    tester,
  ) async {
    final data = await seed(withCoffee: false);
    final person = await data.store.ensureDefaultPerson();
    final editor = EditorController(
      store: data.store,
      event: data.sleep,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 6, 0, 60)),
    );
    addTearDown(editor.dispose);

    editor.nudgeStart(-5);
    editor.nudgeStart(-5);
    expect(editor.start.local.minute, 0);
    expect(editor.canUndo, isTrue);
    editor.undo();
    expect(editor.start.local.minute, 5);
    editor.undo();
    expect(editor.start.local.minute, 10);
    expect(editor.canUndo, isFalse);
    editor.redo();
    expect(editor.start.local.minute, 5);
    expect(editor.canRedo, isTrue);

    // Independent date and time changes never move the other field or end.
    editor.setStartWallDate(DateTime.utc(2026, 12, 11));
    expect(editor.start.local.day, 11);
    expect(editor.start.local.minute, 5);
    editor.setStartWallTime(23, 0);
    expect(editor.start.local.hour, 23);
    expect(editor.start.local.day, 11);
    expect(editor.end!.local.hour, 7);
    expect(editor.end!.local.minute, 10);
    expect(editor.previewText, contains('11 Dec 23:00'));
    expect(editor.previewText, contains('12 Dec 07:10'));

    // An invalid order is flagged and Save is disabled; nothing shifts.
    editor.setStartWallDate(DateTime.utc(2026, 12, 12));
    expect(editor.issue, isNotNull);
    expect(editor.issue!.message, contains('before the end'));
    expect(editor.canSave, isFalse);
    expect(editor.end!.local.day, 12);

    // Now per field uses the clock for only that field.
    editor.setStartWallDate(DateTime.utc(2026, 12, 11));
    editor.setStartWallTime(23, 0);
    editor.nowDateField();
    expect(editor.start.local.day, 12);
    expect(editor.start.local.hour, 23);
    expect(editor.issue, isNotNull);
    editor.nowTimeField();
    expect(editor.start.local.hour, 6);
    expect(editor.start.local.minute, 0);
    expect(editor.start.local.day, 12);
    expect(editor.issue, isNull);
    expect(editor.end!.local.hour, 7);
    expect(editor.end!.local.minute, 10);

    // The visible shared editor exposes the independent fields and Undo/Redo.
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: EventEditor(controller: editor),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-start-date')), findsOneWidget);
    expect(find.byKey(const Key('editor-start-time')), findsOneWidget);
    expect(find.byKey(const Key('editor-start-date-now')), findsOneWidget);
    expect(find.byKey(const Key('editor-start-time-now')), findsOneWidget);
    expect(find.byKey(const Key('editor-undo')), findsOneWidget);
    expect(find.byKey(const Key('editor-redo')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('editor-start-date')),
      '2026-12-13',
    );
    await tester.pump();
    expect(find.byKey(const Key('editor-issue')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('editor-save'))).onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-start-time')))
          .controller!
          .text,
      '06:00',
    );
    await tester.enterText(
      find.byKey(const Key('editor-start-date')),
      '2026-12-11',
    );
    await tester.enterText(
      find.byKey(const Key('editor-start-time')),
      '23:00',
    );
    await tester.pump();
    expect(find.textContaining('End unchanged'), findsOneWidget);
    expect(tester
        .widget<FilledButton>(find.byKey(const Key('editor-save')))
        .onPressed, isNotNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  test('saved highlight view applies on reopen and Show all persists the reset', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final coffee = (await store.apply(
      StartEvent(
        operationId: const OperationId('op-highlight-coffee'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;
    await store.apply(
      SetEventTags(
        operationId: const OperationId('op-highlight-tag'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 16, 10),
        eventId: coffee.id,
        tagNames: const <String>['Study'],
        expectedRevision: coffee.revisionId,
      ),
    );
    final types = await store.types();
    final controller = GraphController(
      store: store,
      person: person,
      types: types,
      clock: clock,
    );
    addTearDown(controller.dispose);
    await controller.load();
    await controller.savePersonalView(
      const GraphView(name: 'Wake time + light', highlightTag: 'Study'),
    );
    expect(
      controller.model.marksFor(coffee.id).single.highlighted,
      isTrue,
    );

    final reopened = GraphController(
      store: store,
      person: person,
      types: types,
      clock: clock,
    );
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.view.highlightTag, 'Study');
    expect(reopened.model.marksFor(coffee.id).single.highlighted, isTrue);

    reopened.showAll();
    expect(reopened.view.highlightTag, isEmpty);
    expect(reopened.filters.isActive, isFalse);
    expect(reopened.model.marksFor(coffee.id).single.highlighted, isFalse);
    final rawSetting = store.settings.read(reopened.viewSettingKey);
    expect(rawSetting, isNotNull);
    final decoded = jsonDecode(rawSetting!) as Map<String, dynamic>;
    expect(decoded['highlightTag'], '');

    final afterReset = GraphController(
      store: store,
      person: person,
      types: types,
      clock: clock,
    );
    addTearDown(afterReset.dispose);
    await afterReset.load();
    expect(afterReset.view.highlightTag, isEmpty);
    expect(afterReset.model.marksFor(coffee.id).single.highlighted, isFalse);
  });
}

/// Test-only indirection so this file does not rely on private string fields.
abstract final class CircalogStringsProxy {
  static const String suggestionOneHour = 'One-hour suggestion';
}
