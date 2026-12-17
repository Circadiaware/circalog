import 'package:circalog/app/format.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/graph/graph_screen.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  final clockAt = fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60));

  Future<LogController> pumpLog(
    WidgetTester tester,
    SqliteStore store, {
    Size size = const Size(400, 800),
    Clock? clock,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = LogController(store: store, clock: clock ?? clockAt);
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('coffee one tap and zero check actions', (tester) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final controller = await pumpLog(tester, store);
    final person = controller.person!;

    expect(await store.countEvents(person.id), 0);
    expect(find.byKey(const Key('log-receipt')), findsNothing);
    var taps = 0;
    await tester.tap(find.byKey(const Key('tile-t-coffee')));
    taps++;
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(controller.receipt, isA<Saved>());
    expect(find.text('Me · Coffee saved 16:05'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(await store.countEvents(person.id), 1);
    // No second control was needed to confirm receipt or commit.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('start sleep one tap and zero check actions', (tester) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final controller = await pumpLog(tester, store);
    final person = controller.person!;

    var taps = 0;
    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    taps++;
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(controller.receipt, isA<Saved>());
    expect(find.text('Me · Sleep saved 16:05'), findsOneWidget);
    expect(find.text('End sleep'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    final events = await store.history(person.id);
    expect(events, hasLength(1));
    expect(events.single.end, isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('end sleep one tap after reopening and zero check actions', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    var store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final person = await store.ensureDefaultPerson();
    await store.apply(
      StartEvent(
        operationId: const OperationId('action-count-open-sleep'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: sleepType().id,
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    );
    await store.close();
    store = await SqliteStore.open(path);
    final controller = await pumpLog(
      tester,
      store,
      clock: fakeClockAt(atUtc(2026, 12, 12, 7, 10, 60)),
    );
    expect(find.text('End sleep'), findsOneWidget);

    var taps = 0;
    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    taps++;
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(controller.receipt, isA<Saved>());
    expect(find.text('Me · Sleep ended 07:10'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    final events = await store.history(controller.person!.id);
    expect(events, hasLength(1));
    expect(events.single.end, isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('change person two actions', (tester) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final controller = await pumpLog(tester, store);
    final inez = await controller.createPerson('Inez');
    await controller.reloadTypes();
    await tester.pumpAndSettle();
    expect(controller.person?.displayName, 'Me');

    var taps = 0;
    await tester.tap(find.byKey(const Key('person-switcher')));
    taps++;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('switch-${inez.id.value}')));
    taps++;
    await tester.pumpAndSettle();
    expect(taps, 2);
    expect(controller.person?.id, inez.id);
    expect(find.text('Inez'), findsOneWidget);
    expect(store.settings.selectedPerson, inez.id);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('missed coffee uses Log + Add, set time and Save in exactly three actions', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final clock = fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60));
    final controller = await pumpLog(
      tester,
      store,
      size: const Size(600, 900),
      clock: clock,
    );
    final person = controller.person!;
    final add = find.byKey(const Key('add-t-coffee'));
    expect(add, findsOneWidget);
    expect(tester.getSize(add).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(add).height, greaterThanOrEqualTo(48));
    final actions = <String>[];

    await tester.tap(add);
    await tester.pumpAndSettle();
    actions.add('add');
    expect(actions, hasLength(1));
    expect(find.byKey(const Key('log-draft-title')), findsOneWidget);
    expect(find.byKey(const Key('draft-fixed-type')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('draft-fixed-type'))).data,
      'Coffee',
    );
    // + Add on the Coffee tile opens the Coffee draft directly: no type menu.
    expect(find.byKey(const Key('draft-type')), findsNothing);
    final dateField = tester.widget<TextField>(
      find.byKey(const Key('draft-date')),
    );
    final timeField = tester.widget<TextField>(
      find.byKey(const Key('draft-time')),
    );
    expect(dateField.controller!.text, dateOnlyLabel(clock.now()));
    expect(timeField.controller!.text, timeOnlyLabel(clock.now()));

    await tester.enterText(find.byKey(const Key('draft-time')), '09:30');
    await tester.pumpAndSettle();
    actions.add('set time');
    expect(actions, hasLength(2));

    await tester.tap(find.byKey(const Key('draft-save')));
    await tester.pumpAndSettle();
    actions.add('save');
    expect(actions, <String>['add', 'set time', 'save']);
    expect(actions, hasLength(3));
    expect(find.byKey(const Key('draft-editor')), findsNothing);
    expect(find.byKey(const Key('tile-t-coffee')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    final events = await store.history(person.id);
    expect(events, hasLength(1));
    final EventRecord coffee = events.single;
    expect(coffee.typeId, coffeeType().id);
    expect(coffee.start.local.hour, 9);
    expect(coffee.start.local.minute, 30);
    expect(coffee.end, isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('tile + Add targets its own type and Entries opens that type history', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.ensureDefaultTypes();
    final person = await store.ensureDefaultPerson();
    final coffee = (await store.apply(
      StartEvent(
        operationId: const OperationId('action-count-entries-coffee'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: coffeeType().id,
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;
    final sleep = (await store.apply(
      CreateEvent(
        operationId: const OperationId('action-count-entries-sleep'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 7, 10),
        typeId: sleepType().id,
        start: atUtc(2026, 12, 11, 23, 10, 60),
        end: atUtc(2026, 12, 12, 7, 10, 60),
      ),
    ) as Committed).event;
    await pumpLog(
      tester,
      store,
      size: const Size(600, 900),
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    for (final key in <Key>[
      const Key('add-t-sleep'),
      const Key('entries-t-sleep'),
      const Key('add-t-coffee'),
      const Key('entries-t-coffee'),
    ]) {
      final finder = find.byKey(key);
      expect(finder, findsOneWidget, reason: '$key');
      final size = tester.getSize(finder);
      expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
      expect(size.height, greaterThanOrEqualTo(48), reason: '$key height');
    }

    await tester.tap(find.byKey(const Key('add-t-sleep')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('draft-fixed-type'))).data,
      'Sleep',
    );
    expect(find.byKey(const Key('draft-end-time')), findsOneWidget);
    expect(find.byKey(const Key('draft-type')), findsNothing);
    await tester.tap(find.byKey(const Key('draft-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tile-t-sleep')), findsOneWidget);

    await tester.tap(find.byKey(const Key('entries-t-coffee')));
    await tester.pumpAndSettle();
    expect(find.text('Coffee · History'), findsOneWidget);
    expect(find.byKey(Key('history-${coffee.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${sleep.id.value}')), findsNothing);
    final chip = tester.widget<FilterChip>(
      find.byKey(const Key('history-filter-type-t-coffee')),
    );
    expect(chip.selected, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tile-t-coffee')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('graph correction: select, two nudges and Save in four actions', (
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
    final opened = (await store.apply(
      StartEvent(
        operationId: const OperationId('action-count-graph-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: sleepType().id,
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final sleep = (await store.apply(
      EndEvent(
        operationId: const OperationId('action-count-graph-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: await store.types(),
            clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<GraphScreenState>(find.byType(GraphScreen));
    final controller = state.controller;
    final geometry = controller.geometryFor(
      tester.getSize(find.byKey(const Key('graph-paint'))),
    );
    final rect = geometry.rects[sleep.id]!;
    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    final actions = <String>[];
    Future<void> tapAction(String label, Offset position) async {
      await tester.tapAt(position);
      await tester.pumpAndSettle();
      actions.add(label);
    }

    await tapAction('select', origin + rect.center);
    await tapAction(
      'nudge -5',
      tester.getCenter(find.byKey(const Key('graph-nudge-minus'))),
    );
    await tapAction(
      'nudge -5',
      tester.getCenter(find.byKey(const Key('graph-nudge-minus'))),
    );
    await tapAction(
      'save',
      tester.getCenter(find.byKey(const Key('editor-save'))),
    );
    expect(actions, <String>['select', 'nudge -5', 'nudge -5', 'save']);
    expect(
      controller.actionLog,
      <String>['select', 'nudge -5', 'nudge -5', 'save'],
    );
    expect(find.byType(AlertDialog), findsNothing);
    final stored = (await store.eventById(sleep.id))!;
    expect(stored.start.local.hour, 23);
    expect(stored.start.local.minute, 0);
    expect(stored.end!.utc, sleep.end!.utc);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
