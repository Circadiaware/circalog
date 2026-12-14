import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/app/strings.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/editor/editor_controller.dart';
import 'package:circalog/features/editor/event_editor.dart';
import 'package:circalog/features/graph/graph_controller.dart';
import 'package:circalog/features/graph/graph_screen.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Review finding: production zone rules expose real transitions; repeated
/// local times require an explicit first/second occurrence choice in both the
/// draft and shared editor paths; nonexistent local times are blocked instead
/// of silently shifting.
void main() {
  GraphZone autumnZone() => GraphZone(
    offsetMinutes: 120,
    zoneName: 'Europe/Paris',
    transitions: <ZoneTransition>[
      ZoneTransition(
        utc: DateTime.utc(2026, 10, 25, 1, 0),
        offsetMinutesAfter: 60,
      ),
    ],
  );

  GraphZone springZone() => GraphZone(
    offsetMinutes: 60,
    zoneName: 'Europe/Paris',
    transitions: <ZoneTransition>[
      ZoneTransition(
        utc: DateTime.utc(2026, 3, 29, 1, 0),
        offsetMinutesAfter: 120,
      ),
    ],
  );

  Future<({SqliteStore raw, GraphController controller, PersonId personId})>
  draftController(GraphZone zone, {Instant? now}) async {
    final path = await tempDatabasePath();
    final raw = await SqliteStore.open(path);
    addTearDown(() async {
      await raw.close();
      await removeDatabaseFiles(path);
    });
    final person = await raw.ensureDefaultPerson();
    await raw.ensureDefaultTypes();
    final controller = GraphController(
      store: raw,
      person: person,
      types: await raw.types(),
      clock: fakeClockAt(
        now ?? atUtc(2026, 10, 25, 10, 0, 60, 'Europe/Paris'),
      ),
      zone: zone,
    );
    addTearDown(controller.dispose);
    await controller.load();
    return (raw: raw, controller: controller, personId: person.id);
  }

  test('both repeated endpoints require explicit choices and both occurrence pairs save distinctly', () async {
    final data = await draftController(autumnZone());
    final controller = data.controller;
    final firstDraft = controller.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(controller.draftEndNeedsOccurrence, isTrue);
    expect(controller.draftStartOccurrence!.occurrences, hasLength(2));
    expect(controller.draftEndOccurrence!.occurrences, hasLength(2));
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(data.personId), 0);

    controller.chooseDraftStartOccurrence(0);
    expect(controller.draftStartNeedsOccurrence, isFalse);
    expect(controller.draftEndNeedsOccurrence, isTrue);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(data.personId), 0);
    expect(firstDraft.operationId, controller.draft!.operationId);
    expect(controller.draft!.start.utc, DateTime.utc(2026, 10, 25, 0, 30));
    expect(controller.draft!.start.offsetMinutes, 120);
    expect(controller.draft!.start.zoneName, 'Europe/Paris');

    controller.chooseDraftEndOccurrence(1);
    expect(controller.draftEndNeedsOccurrence, isFalse);
    expect(controller.draftIssue, isNull);
    expect(controller.draft!.end!.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(controller.draft!.end!.offsetMinutes, 60);
    expect(controller.draft!.end!.local.hour, 2);
    expect(controller.draft!.end!.local.minute, 30);
    expect(await controller.saveDraft(), isTrue);

    controller.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(controller.draftEndNeedsOccurrence, isTrue);
    controller.chooseDraftStartOccurrence(1);
    expect(controller.draftStartNeedsOccurrence, isFalse);
    expect(controller.draftEndNeedsOccurrence, isFalse);
    expect(controller.draftEndOccurrence, isNull);
    expect(controller.draftIssue, isNull);
    expect(controller.draft!.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(controller.draft!.start.offsetMinutes, 60);
    expect(controller.draft!.end!.utc, DateTime.utc(2026, 10, 25, 2, 30));
    expect(controller.draft!.end!.offsetMinutes, 60);
    expect(controller.draft!.end!.local.hour, 3);
    expect(controller.draft!.end!.local.minute, 30);
    expect(await controller.saveDraft(), isTrue);

    final events = await data.raw.history(data.personId);
    expect(events, hasLength(2));
    final starts = events.map((event) => event.start.utc).toSet();
    expect(starts, <DateTime>{
      DateTime.utc(2026, 10, 25, 0, 30),
      DateTime.utc(2026, 10, 25, 1, 30),
    });
    expect(events.every((event) => event.end != null), isTrue);
  });

  test('editing the other endpoint or Now while start is ambiguous preserves the start guard and blocks Save', () async {
    final data = await draftController(autumnZone());
    final controller = data.controller;
    controller.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    controller.chooseDraftEndOccurrence(1);
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);

    controller.applyDraftWall(
      isEnd: true,
      wall: DateTime.utc(2026, 10, 25, 4, 0),
    );
    expect(controller.draftEndNeedsOccurrence, isFalse);
    expect(controller.draftEndOccurrence, isNull);
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(data.personId), 0);

    // "Now" on the end time field resolves its wall value similarly.
    controller.applyDraftWall(
      isEnd: true,
      wall: DateTime.utc(2026, 10, 25, 10, 0),
    );
    expect(controller.draft!.end!.utc, DateTime.utc(2026, 10, 25, 9, 0));
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(data.personId), 0);

    expect(controller.chooseDraftStartOccurrence(1), isTrue);
    expect(controller.draftStartNeedsOccurrence, isFalse);
    expect(controller.draft!.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(controller.draft!.start.offsetMinutes, 60);
    expect(controller.draftIssue, isNull);
    expect(await controller.saveDraft(), isTrue);
    final stored = await data.raw.history(data.personId);
    expect(stored, hasLength(1));
    expect(stored.single.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(stored.single.start.offsetMinutes, 60);
  });

  test('changing draft type preserves ambiguous guards and ambiguous-to-ambiguous edits require fresh choices', () async {
    final data = await draftController(autumnZone());
    final controller = data.controller;
    controller.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    controller.chooseDraftEndOccurrence(1);
    expect(controller.draftStartNeedsOccurrence, isTrue);

    controller.setDraftType(const EventTypeId('t-coffee'));
    expect(controller.draft!.typeId, const EventTypeId('t-coffee'));
    expect(controller.draft!.end, isNull);
    expect(controller.draftEndNeedsOccurrence, isFalse);
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(data.personId), 0);

    controller.setDraftType(const EventTypeId('t-sleep'));
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(controller.draftEndNeedsOccurrence, isTrue);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(await controller.saveDraft(), isFalse);

    controller.chooseDraftStartOccurrence(1);
    expect(controller.draftStartNeedsOccurrence, isFalse);
    expect(controller.draftEndNeedsOccurrence, isFalse);
    expect(controller.draftEndOccurrence, isNull);
    expect(controller.draftIssue, isNull);
    expect(await controller.saveDraft(), isTrue);
    final stored = (await data.raw.history(data.personId)).single;
    expect(stored.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(stored.start.offsetMinutes, 60);
    expect(stored.end!.utc, DateTime.utc(2026, 10, 25, 2, 30));

    // A fresh draft resolves both endpoints, then changing start to another
    // ambiguous wall value must require fresh choices.
    controller.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    controller.chooseDraftStartOccurrence(0);
    controller.chooseDraftEndOccurrence(1);
    expect(controller.draftIssue, isNull);
    expect(
      controller.applyDraftWall(
        isEnd: false,
        wall: DateTime.utc(2026, 10, 25, 2, 45),
      ),
      isFalse,
    );
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(controller.draftStartOccurrence!.wallClock, DateTime.utc(2026, 10, 25, 2, 45));
    expect(controller.draftStartOccurrence!.chosenIndex, isNull);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(await controller.saveDraft(), isFalse);

    // Editing an ambiguous endpoint to a non-ambiguous value clears only its
    // own guard and leaves the resolved choice valid.
    controller.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    controller.chooseDraftStartOccurrence(0);
    controller.chooseDraftEndOccurrence(1);
    expect(controller.draftIssue, isNull);
    expect(
      controller.applyDraftWall(
        isEnd: true,
        wall: DateTime.utc(2026, 10, 25, 4, 0),
      ),
      isTrue,
    );
    expect(controller.draftEndNeedsOccurrence, isFalse);
    expect(controller.draftEndOccurrence, isNull);
    expect(controller.draftStartNeedsOccurrence, isFalse);
    expect(controller.draftStartOccurrence!.chosenIndex, 0);
    expect(
      controller.applyDraftWall(
        isEnd: false,
        wall: DateTime.utc(2026, 10, 25, 3, 30),
      ),
      isTrue,
    );
    expect(controller.draftStartOccurrence, isNull);
    expect(controller.draftStartNeedsOccurrence, isFalse);
    expect(controller.draftIssue, isNull);
    expect(await controller.saveDraft(), isTrue);
  });

  test('nonexistent spring-forward local time stays blocked while editing the other endpoint', () async {
    final data = await draftController(springZone());
    final controller = data.controller;
    controller.openDraft(
      date: DateTime.utc(2026, 3, 29),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    expect(controller.draftIssue, CircalogStrings.missingLocalTime);
    expect(controller.draftStartMissing, isTrue);
    expect(controller.draftStartOccurrence, isNull);
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(data.personId), 0);

    // Editing end must not clear the start's nonexistent-time block.
    controller.setDraftType(const EventTypeId('t-sleep'));
    expect(controller.draftStartMissing, isTrue);
    expect(controller.draftIssue, CircalogStrings.missingLocalTime);
    expect(await controller.saveDraft(), isFalse);

    controller.applyDraftWall(
      isEnd: true,
      wall: DateTime.utc(2026, 3, 29, 5, 0),
    );
    expect(controller.draftStartMissing, isTrue);
    expect(controller.draftIssue, CircalogStrings.missingLocalTime);
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(data.personId), 0);

    // Editing the start to a valid post-transition local time clears the block.
    expect(
      controller.applyDraftWall(
        isEnd: false,
        wall: DateTime.utc(2026, 3, 29, 3, 30),
      ),
      isTrue,
    );
    expect(controller.draftStartMissing, isFalse);
    expect(controller.draftIssue, isNull);
    expect(controller.draft!.start.utc, DateTime.utc(2026, 3, 29, 1, 30));
    expect(controller.draft!.start.offsetMinutes, 120);
    expect(await controller.saveDraft(), isTrue);
    expect(await data.raw.countEvents(data.personId), 1);
  });

  testWidgets('draft UI identifies each ambiguous endpoint and blocks Save until each choice is made', (
    tester,
  ) async {
    final data = await draftController(autumnZone());
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final person = await data.raw.ensureDefaultPerson();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: data.raw,
            person: person,
            types: await data.raw.types(),
            clock: fakeClockAt(atUtc(2026, 10, 25, 10, 0, 60, 'Europe/Paris')),
            zone: autumnZone(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<GraphScreenState>(find.byType(GraphScreen));
    final controller = state.controller;
    controller.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-start-occurrence-section')), findsOneWidget);
    expect(find.byKey(const Key('draft-end-occurrence-section')), findsOneWidget);
    expect(find.byKey(const Key('draft-start-occurrence-first')), findsOneWidget);
    expect(find.byKey(const Key('draft-start-occurrence-second')), findsOneWidget);
    expect(find.byKey(const Key('draft-end-occurrence-first')), findsOneWidget);
    expect(find.byKey(const Key('draft-end-occurrence-second')), findsOneWidget);
    expect(find.text(CircalogStrings.chooseOccurrence), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNull,
    );
    await tester.ensureVisible(
      find.byKey(const Key('draft-end-occurrence-second')),
    );
    await tester.tap(find.byKey(const Key('draft-end-occurrence-second')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-end-occurrence-section')), findsNothing);
    expect(find.byKey(const Key('draft-start-occurrence-section')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNull,
    );
    await tester.ensureVisible(
      find.byKey(const Key('draft-start-occurrence-second')),
    );
    await tester.tap(find.byKey(const Key('draft-start-occurrence-second')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-start-occurrence-section')), findsNothing);
    expect(controller.draftIssue, isNull);
    expect(controller.draft!.start.offsetMinutes, 60);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const Key('draft-save')));
    await tester.pumpAndSettle();
    final events = await data.raw.history(person.id);
    expect(events, hasLength(1));
    expect(events.single.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(events.single.start.offsetMinutes, 60);
    expect(events.single.end!.utc, DateTime.utc(2026, 10, 25, 2, 30));
    expect(events.single.end!.offsetMinutes, 60);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('ambiguous start stays guarded through end Now edits and draft type changes in UI', (
    tester,
  ) async {
    final data = await draftController(autumnZone());
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final person = await data.raw.ensureDefaultPerson();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: data.raw,
            person: person,
            types: await data.raw.types(),
            clock: fakeClockAt(atUtc(2026, 10, 25, 10, 0, 60, 'Europe/Paris')),
            zone: autumnZone(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<GraphScreenState>(find.byType(GraphScreen));
    final controller = state.controller;
    controller.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('draft-end-occurrence-second')),
    );
    await tester.tap(find.byKey(const Key('draft-end-occurrence-second')));
    await tester.pumpAndSettle();
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNull,
    );

    await tester.ensureVisible(find.byKey(const Key('draft-end-time-now')));
    await tester.tap(find.byKey(const Key('draft-end-time-now')));
    await tester.pumpAndSettle();
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(find.byKey(const Key('draft-start-occurrence-section')), findsOneWidget);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(person.id), 0);

    await tester.ensureVisible(find.byKey(const Key('draft-type')));
    await tester.tap(find.byKey(const Key('draft-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coffee').last);
    await tester.pumpAndSettle();
    expect(controller.draft!.typeId, const EventTypeId('t-coffee'));
    expect(controller.draftStartNeedsOccurrence, isTrue);
    expect(find.byKey(const Key('draft-start-occurrence-section')), findsOneWidget);
    expect(find.byKey(const Key('draft-end-occurrence-section')), findsNothing);
    expect(controller.draftIssue, CircalogStrings.chooseOccurrence);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNull,
    );
    expect(await controller.saveDraft(), isFalse);
    expect(await data.raw.countEvents(person.id), 0);

    await tester.ensureVisible(
      find.byKey(const Key('draft-start-occurrence-second')),
    );
    await tester.tap(find.byKey(const Key('draft-start-occurrence-second')));
    await tester.pumpAndSettle();
    expect(controller.draftStartNeedsOccurrence, isFalse);
    expect(controller.draftIssue, isNull);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const Key('draft-save')));
    await tester.pumpAndSettle();
    final events = await data.raw.history(person.id);
    expect(events, hasLength(1));
    expect(events.single.typeId, const EventTypeId('t-coffee'));
    expect(events.single.end, isNull);
    expect(events.single.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(events.single.start.offsetMinutes, 60);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  test('editor requires an occurrence choice for repeated local time and blocks nonexistent time', () async {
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
        operationId: const OperationId('op-dst-editor-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 10, 24, 23, 0),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 10, 25, 1, 0, 120, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final closed = (await store.apply(
      EndEvent(
        operationId: const OperationId('op-dst-editor-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 10, 25, 6, 30),
        eventId: opened.id,
        end: atUtc(2026, 10, 25, 7, 30, 60, 'Europe/Paris'),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;

    final editor = EditorController(
      store: store,
      event: closed,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 10, 25, 10, 0, 60, 'Europe/Paris')),
      zone: autumnZone(),
    );
    addTearDown(editor.dispose);
    await editor.loadDetails();
    final originalStart = editor.start.utc;
    editor.setStartWallTime(2, 30);
    expect(editor.pendingStartOccurrences, hasLength(2));
    expect(editor.issue?.message, CircalogStrings.chooseOccurrence);
    expect(editor.canSave, isFalse);
    expect(editor.start.utc, originalStart);
    expect(await editor.save(), isFalse);

    editor.chooseStartOccurrence(0);
    expect(editor.pendingStartOccurrences, isEmpty);
    expect(editor.issue, isNull);
    expect(editor.canSave, isTrue);
    expect(editor.start.utc, DateTime.utc(2026, 10, 25, 0, 30));
    expect(editor.start.offsetMinutes, 120);
    expect(editor.end!.utc, closed.end!.utc);

    // Choosing the second occurrence is distinct and keeps the fixed end.
    editor.setStartWallDate(DateTime.utc(2026, 10, 25));
    editor.setStartWallTime(2, 30);
    expect(editor.pendingStartOccurrences, hasLength(2));
    editor.chooseStartOccurrence(1);
    expect(editor.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(editor.start.offsetMinutes, 60);
    expect(editor.issue, isNull);
    expect(editor.end!.utc, closed.end!.utc);
    expect(await editor.save(), isTrue);
    final stored = await store.eventById(closed.id);
    expect(stored!.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(stored.start.offsetMinutes, 60);
    expect(stored.end!.utc, closed.end!.utc);

    // Nonexistent spring time is blocked without changing or writing start.
    final springEditor = EditorController(
      store: store,
      event: stored,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 3, 29, 10, 0, 120, 'Europe/Paris')),
      zone: springZone(),
    );
    addTearDown(springEditor.dispose);
    await springEditor.loadDetails();
    springEditor.setStartWallClock(DateTime.utc(2026, 3, 29, 2, 30));
    expect(springEditor.issue?.message, CircalogStrings.missingLocalTime);
    expect(springEditor.start.utc, stored.start.utc);
    expect(springEditor.canSave, isFalse);
    expect(await springEditor.save(), isFalse);
    expect((await store.eventById(closed.id))!.start.utc, stored.start.utc);
  });

  testWidgets('shared editor shows occurrence buttons and clears the issue after choosing', (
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
    final closed = (await store.apply(
      CreateEvent(
        operationId: const OperationId('op-dst-ui'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 10, 24, 23, 0),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 10, 25, 1, 0, 120, 'Europe/Paris'),
        end: atUtc(2026, 10, 25, 7, 30, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    final editor = EditorController(
      store: store,
      event: closed,
      type: sleepType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 10, 25, 10, 0, 60, 'Europe/Paris')),
      zone: autumnZone(),
    );
    addTearDown(editor.dispose);
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: EventEditor(controller: editor),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('editor-start-time')),
      '02:30',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-occurrence-first')), findsOneWidget);
    expect(find.byKey(const Key('editor-occurrence-second')), findsOneWidget);
    expect(find.text(CircalogStrings.chooseOccurrence), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('editor-save'))).onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('editor-occurrence-second')));
    await tester.pumpAndSettle();
    expect(editor.issue, isNull);
    expect(editor.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(editor.start.offsetMinutes, 60);
    expect(editor.end!.utc, closed.end!.utc);
    expect(find.byKey(const Key('editor-occurrence-second')), findsNothing);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('editor-save'))).onPressed,
      isNotNull,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
