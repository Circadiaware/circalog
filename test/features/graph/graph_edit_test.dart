import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';
import 'package:circalog/features/graph/graph_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 5.3: select the 23:10 bar, nudge the start twice, preview the fixed
/// end, save with four recorded actions, and keep person, draft, range,
/// selection and focus across the 840 logical-pixel breakpoint.
void main() {
  final clock = fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60));

  Future<({SqliteStore store, EventRecord sleep, Person person})> seed({
    bool inez = false,
  }) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final defaultPerson = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final person = inez
        ? await store.createPerson(
            const Person(id: PersonId('p-inez'), displayName: 'Inez'),
          )
        : defaultPerson;
    final opened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-graph-edit-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final sleep = (await store.apply(
      EndEvent(
        operationId: OperationId('op-graph-edit-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    return (store: store, sleep: sleep, person: person);
  }

  Future<GraphScreenState> pumpGraph(
    WidgetTester tester,
    SqliteStore store,
    Person person, {
    Size size = const Size(1200, 800),
    VoidCallback? onChanged,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
            onChanged: onChanged,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<GraphScreenState>(find.byType(GraphScreen));
  }

  testWidgets('select, nudge twice and save records four actions with a fixed end', (
    tester,
  ) async {
    final data = await seed();
    var changedCount = 0;
    final state = await pumpGraph(
      tester,
      data.store,
      data.person,
      onChanged: () => changedCount++,
    );
    final controller = state.controller;
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    final rect = geometry.rects[data.sleep.id]!;
    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));

    await tester.tapAt(origin + rect.center);
    await tester.pumpAndSettle();
    expect(controller.selectedId, data.sleep.id);
    expect(controller.actionLog, <String>['select']);
    expect(find.byKey(const Key('graph-editor-pane')), findsOneWidget);
    expect(find.byKey(const Key('editor-start')), findsOneWidget);

    await tester.tap(find.byKey(const Key('graph-nudge-minus')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('graph-nudge-minus')));
    await tester.pumpAndSettle();

    expect(controller.actionLog, <String>['select', 'nudge -5', 'nudge -5']);
    expect(controller.editor!.start.local.hour, 23);
    expect(controller.editor!.start.local.minute, 0);
    expect(controller.editor!.end!.local.hour, 7);
    expect(controller.editor!.end!.local.minute, 10);
    expect(find.textContaining('11 Dec 23:00'), findsWidgets);
    expect(find.textContaining('12 Dec 07:10'), findsWidgets);
    expect(find.textContaining('End unchanged'), findsWidgets);

    // Scale and selection must survive the save.
    controller.zoomIn();
    controller.setPan(0.4);
    final zoom = controller.zoom;
    final pan = controller.pan;
    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pumpAndSettle();

    expect(controller.actionLog, <String>['select', 'nudge -5', 'nudge -5', 'save']);
    expect(changedCount, 1);
    final stored = await data.store.eventById(data.sleep.id);
    expect(stored!.start.local.hour, 23);
    expect(stored.start.local.minute, 0);
    expect(stored.start.offsetMinutes, 60);
    expect(stored.start.zoneName, 'Europe/Paris');
    expect(stored.end!.utc, data.sleep.end!.utc);
    expect(stored.end!.local.hour, 7);
    expect(stored.end!.local.minute, 10);
    expect(controller.selectedId, data.sleep.id);
    expect(controller.zoom, zoom);
    expect(controller.pan, pan);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('a narrow window opens the full editor with neighbouring days and preserves state on resize', (
    tester,
  ) async {
    final data = await seed(inez: true);
    final state = await pumpGraph(
      tester,
      data.store,
      data.person,
      size: const Size(1200, 800),
    );
    final controller = state.controller;
    await controller.setRangeStart(DateTime.utc(2026, 12, 5));
    await tester.pumpAndSettle();
    final rangeLabel = controller.rangeLabel;
    final rangeStart = controller.window.startDate;
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    final rect = geometry.rects[data.sleep.id]!;
    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    await tester.tapAt(origin + rect.center);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('graph-nudge-minus')));
    await tester.pumpAndSettle();
    state.nudgeMinusFocus.requestFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'graph-nudge-minus');
    expect(controller.editor!.start.local.minute, 5);

    // Wide: plot beside editor.
    expect(find.byKey(const Key('graph-paint')), findsOneWidget);
    expect(find.byKey(const Key('graph-editor-pane')), findsOneWidget);
    expect(find.byKey(const Key('graph-neighbour-preview')), findsNothing);

    await tester.binding.setSurfaceSize(const Size(400, 800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('graph-paint')), findsNothing);
    expect(find.byKey(const Key('graph-editor-pane')), findsOneWidget);
    expect(find.byKey(const Key('graph-neighbour-preview')), findsOneWidget);
    expect(find.text('Inez'), findsWidgets);
    expect(find.textContaining('Inez · Sleep'), findsWidgets);
    expect(find.textContaining(rangeLabel), findsWidgets);
    expect(find.byKey(const Key('editor-start')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-start')))
          .controller!
          .text,
      '2026-12-11 23:05',
    );
    expect(controller.selectedId, data.sleep.id);
    expect(controller.window.startDate, rangeStart);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'graph-nudge-minus');

    // Back to wide: same draft, selection, range, person and focus survive.
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('graph-paint')), findsOneWidget);
    expect(find.byKey(const Key('graph-editor-pane')), findsOneWidget);
    expect(find.byKey(const Key('graph-neighbour-preview')), findsNothing);
    expect(find.text('Inez'), findsWidgets);
    expect(find.textContaining(rangeLabel), findsWidgets);
    expect(controller.selectedId, data.sleep.id);
    expect(controller.window.startDate, rangeStart);
    expect(controller.editor!.start.local.minute, 5);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-start')))
          .controller!
          .text,
      '2026-12-11 23:05',
    );
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'graph-nudge-minus');

    // Cancel discards only the draft after the shared guard.
    await tester.tap(find.byKey(const Key('editor-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await tester.pumpAndSettle();
    expect(controller.selectedId, isNull);
    expect(find.byKey(const Key('graph-editor-pane')), findsNothing);
    expect((await data.store.eventById(data.sleep.id))!.start.local.minute, 10);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
