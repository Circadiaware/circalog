import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/history/history_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  testWidgets('opens the closed sleep, corrects the start and keeps the end', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    final types = await store.ensureDefaultTypes();
    final opened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-history-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final closed = (await store.apply(
      EndEvent(
        operationId: OperationId('op-history-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: HistoryScreen(
            store: store,
            person: person,
            types: types,
            clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Me · Sleep'), findsOneWidget);
    expect(find.textContaining('23:10'), findsOneWidget);
    expect(find.textContaining('07:10 · 8 h'), findsOneWidget);

    await tester.tap(find.byKey(Key('history-${closed.id.value}')));
    await tester.pumpAndSettle();
    expect(find.text('Edit entry'), findsOneWidget);
    expect(find.byKey(const Key('editor-end')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('editor-start')),
      '2026-12-11 23:00',
    );
    await tester.pump();
    expect(find.textContaining('8 h 10'), findsOneWidget);
    expect(find.textContaining('End unchanged'), findsOneWidget);

    await tester.tap(find.byKey(const Key('editor-save')));
    await tester.pumpAndSettle();

    expect(find.text('Me · Sleep'), findsOneWidget);
    expect(find.textContaining('23:00'), findsOneWidget);
    expect(find.textContaining('8 h 10'), findsOneWidget);
    final stored = await store.eventById(closed.id);
    expect(stored!.start.local.hour, 23);
    expect(stored.start.local.minute, 0);
    expect(stored.end!.local.hour, 7);
    expect(stored.end!.local.minute, 10);

    await tester.tap(find.byKey(Key('history-${closed.id.value}')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('editor-start')),
      '2026-12-12 08:00',
    );
    await tester.pump();
    expect(
      find.text('The start must be before the end.'),
      findsOneWidget,
    );
    final saveButton = tester.widget<FilledButton>(
      find.byKey(const Key('editor-save')),
    );
    expect(saveButton.onPressed, isNull);

    await tester.tap(find.byKey(const Key('editor-cancel')));
    await tester.pumpAndSettle();
    // A changed draft is never discarded silently: Cancel asks first.
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Me · Sleep'), findsOneWidget);
  });
}
