import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/navigation_shell.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/history/history_screen.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 4.3 responsive proof. The breakpoint is 840 logical pixels. Wide Log
/// shows recent entries beside the tiles, wide History shows a detail pane
/// beside the list, and a resize never loses the person, the draft, the
/// selection or the focus.
void main() {
  const wide = Size(1200, 800);
  const narrow = Size(400, 800);

  Future<void> resize(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(size);
    await tester.pumpAndSettle();
  }

  String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<({SqliteStore store, EventRecord sleep, EventRecord coffee})> seed()
  async {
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
        operationId: OperationId('op-resize-sleep-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    ) as Committed).event;
    final sleep = (await store.apply(
      EndEvent(
        operationId: OperationId('op-resize-sleep-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    final coffee = (await store.apply(
      StartEvent(
        operationId: OperationId('op-resize-coffee'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;
    return (store: store, sleep: sleep, coffee: coffee);
  }

  testWidgets('wide Log pairs recent entries with the tiles and keeps focus', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(wide);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = await seed();
    final controller = LogController(
      store: data.store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 17, 0, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    final inez = await controller.createPerson('Inez');
    await controller.switchPerson(inez.id);
    await data.store.apply(
      StartEvent(
        operationId: OperationId('op-resize-inez-coffee'),
        personId: inez.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 15),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 15, 60),
      ),
    );
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: LogScreen(controller: controller, onEditEvent: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('log-recent-entries')), findsOneWidget);
    expect(find.text('Recent entries'), findsOneWidget);
    expect(find.text('Inez · Coffee'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(focusedLabel(), 'tiles-1');

    await resize(tester, narrow);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('log-recent-entries')), findsNothing);
    expect(find.text('Inez'), findsOneWidget);
    expect(focusedLabel(), 'tiles-1');
    expect(find.byKey(const Key('focus-ring-tiles-1')), findsOneWidget);

    await resize(tester, wide);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('log-recent-entries')), findsOneWidget);
    expect(find.text('Inez'), findsOneWidget);
    expect(focusedLabel(), 'tiles-1');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('wide History selects into a detail pane and keeps the selection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(wide);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = await seed();
    final person = await data.store.ensureDefaultPerson();

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: HistoryScreen(
            store: data.store,
            person: person,
            types: <EventType>[sleepType(), coffeeType()],
            clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.byKey(Key('history-${data.sleep.id.value}'));
    expect(row, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('history-detail')), findsOneWidget);
    expect(find.textContaining('8 h'), findsWidgets);
    expect(find.byKey(const Key('editor-start')), findsNothing);

    await resize(tester, narrow);
    expect(find.byKey(const Key('history-detail')), findsNothing);
    await resize(tester, wide);
    expect(find.byKey(const Key('history-detail')), findsOneWidget);
    expect(
      find.byKey(Key('history-detail-${data.sleep.id.value}')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('a changed editor draft survives narrow and wide resizes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(narrow);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = await seed();
    final person = await data.store.ensureDefaultPerson();

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: HistoryScreen(
            store: data.store,
            person: person,
            types: <EventType>[sleepType(), coffeeType()],
            clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('history-${data.sleep.id.value}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-start')), findsOneWidget);

    // The narrow editor fills the window; Save and Cancel stay visible.
    final fieldWidth = tester
        .getSize(find.byKey(const Key('editor-start')))
        .width;
    expect(fieldWidth, greaterThan(300));
    expect(find.byKey(const Key('editor-save')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('editor-start')),
      '2026-12-11 23:00',
    );
    await tester.pumpAndSettle();
    final save = tester.widget<FilledButton>(
      find.byKey(const Key('editor-save')),
    );
    expect(save.onPressed, isNotNull);

    await resize(tester, wide);
    expect(find.byKey(const Key('editor-start')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-start')))
          .controller!
          .text,
      '2026-12-11 23:00',
    );
    expect(find.textContaining('End unchanged'), findsOneWidget);

    await resize(tester, narrow);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-start')))
          .controller!
          .text,
      '2026-12-11 23:00',
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('the shell keeps a selected History entry across its breakpoint', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(wide);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final data = await seed();
    final person = await data.store.ensureDefaultPerson();

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: NavigationShell(
          pages: <Widget?>[
            null,
            HistoryScreen(
              store: data.store,
              person: person,
              types: <EventType>[sleepType(), coffeeType()],
              clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
            ),
            null,
            null,
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('history-${data.sleep.id.value}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('history-detail')), findsOneWidget);

    await resize(tester, narrow);
    await resize(tester, wide);
    expect(
      find.byKey(Key('history-detail-${data.sleep.id.value}')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('the shell switches rail and bar exactly at 840', (tester) async {
    await tester.binding.setSurfaceSize(const Size(839, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(theme: circalogTheme(), home: const NavigationShell()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);

    await resize(tester, const Size(840, 800));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
