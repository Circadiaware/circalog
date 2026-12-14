import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/features/history/history_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 5.4 History: search, date grouping, filters by type, tag and answer,
/// and Show all reset, while keeping the row/detail editor routes unchanged.
void main() {
  final clock = fakeClockAt(atUtc(2026, 12, 12, 12, 0, 60));

  testWidgets('History searches, groups by date and filters by type, tag and answer with Show all', (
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
    await store.ensureDefaultTypes();
    final question = Question(
      id: const QuestionId('q-who'),
      prompt: 'Who joined?',
      kind: QuestionKind.text,
      askTiming: AskTiming.onEdit,
    );
    await store.saveQuestion(question);

    final opened = (await store.apply(
      StartEvent(
        operationId: OperationId('op-filter-sleep-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 23, 10, 60),
      ),
    ) as Committed).event;
    var sleep = (await store.apply(
      EndEvent(
        operationId: OperationId('op-filter-sleep-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
        eventId: opened.id,
        end: atUtc(2026, 12, 12, 7, 10, 60),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    sleep = (await store.apply(
      SetEventTags(
        operationId: OperationId('op-filter-sleep-tags'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: sleep.id,
        tagNames: const <String>['Overnight'],
        expectedRevision: sleep.revisionId,
      ),
    ) as Committed).event;
    await store.apply(
      AnswerQuestion(
        operationId: OperationId('op-filter-sleep-answer'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 1),
        eventId: sleep.id,
        questionId: question.id,
        value: 'Inez',
      ),
    );

    final coffee = (await store.apply(
      StartEvent(
        operationId: OperationId('op-filter-coffee-1'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;
    await store.apply(
      SetEventTags(
        operationId: OperationId('op-filter-coffee-tags'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 16, 10),
        eventId: coffee.id,
        tagNames: const <String>['Caffeine'],
        expectedRevision: coffee.revisionId,
      ),
    );
    final laterCoffee = (await store.apply(
      StartEvent(
        operationId: OperationId('op-filter-coffee-2'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 12, 9, 0, 60),
      ),
    ) as Committed).event;

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: HistoryScreen(
            store: store,
            person: person,
            types: await store.types(),
            clock: clock,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('history-date-2026-12-11')), findsOneWidget);
    expect(find.byKey(const Key('history-date-2026-12-12')), findsOneWidget);
    expect(find.byKey(Key('history-${sleep.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${coffee.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${laterCoffee.id.value}')), findsOneWidget);

    // Search matches tags, note and visible text.
    await tester.enterText(find.byKey(const Key('history-search')), 'Caffeine');
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${coffee.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${sleep.id.value}')), findsNothing);
    expect(find.byKey(Key('history-${laterCoffee.id.value}')), findsNothing);

    await tester.tap(find.byKey(const Key('history-show-all')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(const Key('history-search'))).controller!.text,
      isEmpty,
    );
    expect(find.byKey(Key('history-${sleep.id.value}')), findsOneWidget);

    // Type filter.
    await tester.tap(find.byKey(const Key('history-filter-type-t-coffee')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${coffee.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${laterCoffee.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${sleep.id.value}')), findsNothing);

    await tester.tap(find.byKey(const Key('history-show-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${sleep.id.value}')), findsOneWidget);

    // Tag filter.
    await tester.tap(find.byKey(const Key('history-filter-tag-Caffeine')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${coffee.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${sleep.id.value}')), findsNothing);
    expect(find.byKey(Key('history-${laterCoffee.id.value}')), findsNothing);

    await tester.tap(find.byKey(const Key('history-show-all')));
    await tester.pumpAndSettle();

    // Answer filter: choose the question and value.
    await tester.tap(find.byKey(const Key('history-filter-question')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Who joined?').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('history-filter-answer')),
      'Inez',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${sleep.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${coffee.id.value}')), findsNothing);
    expect(find.byKey(Key('history-${laterCoffee.id.value}')), findsNothing);

    await tester.tap(find.byKey(const Key('history-show-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${sleep.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${coffee.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${laterCoffee.id.value}')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
