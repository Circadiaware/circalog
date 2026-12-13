import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';
import 'package:circalog/features/editor/editor_controller.dart';
import 'package:circalog/features/editor/event_editor.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Task 3.3 editor journeys: moving the start earlier keeps the end and the
/// dated gap; moving it past the gap flags the gap instead of moving it; the
/// person still decides to save.
void main() {
  test('an earlier start keeps the fixed end and the dated gap', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _nightWithGap(store);
    final editor = EditorController(
      store: store,
      event: fixture.event,
      type: sleepType(),
      person: fixture.person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(editor.dispose);
    await editor.loadDetails();

    editor.setStartWallClock(DateTime.utc(2026, 12, 11, 23, 0));
    expect(editor.issue, isNull);
    expect(editor.correctionFlags, isEmpty);
    expect(editor.canSave, isTrue);
    expect(await editor.save(), isTrue);

    final stored = await store.eventById(fixture.event.id);
    expect(stored!.start.local.hour, 23);
    expect(stored.start.local.minute, 0);
    expect(stored.end!.utc, fixture.event.end!.utc);
    final gaps = await store.interruptionsFor(fixture.event.id);
    expect(gaps.single.start!.local.hour, 2);
    expect(gaps.single.start!.local.minute, 0);
    expect(gaps.single.end!.local.minute, 20);
  });

  test('a start after the gap flags it and still saves without moving it', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _nightWithGap(store);
    final editor = EditorController(
      store: store,
      event: fixture.event,
      type: sleepType(),
      person: fixture.person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(editor.dispose);
    await editor.loadDetails();

    editor.setStartWallClock(DateTime.utc(2026, 12, 12, 2, 30));
    expect(editor.issue, isNull);
    expect(editor.correctionFlags, hasLength(1));
    expect(editor.correctionFlags.single.field, 'gap');
    expect(editor.canSave, isTrue);
    expect(await editor.save(), isTrue);
    expect(editor.lastCorrectionIssues, hasLength(1));
    expect(editor.lastCorrectionIssues.single.field, 'gap');

    final gaps = await store.interruptionsFor(fixture.event.id);
    expect(gaps.single.start!.local.hour, 2);
    expect(gaps.single.end!.local.minute, 20);
    final stored = await store.eventById(fixture.event.id);
    expect(stored!.start.local.hour, 2);
    expect(stored.start.local.minute, 30);
    expect(stored.end!.utc, fixture.event.end!.utc);
  });

  testWidgets('the editor shows a gap flag after an out-of-range start', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _nightWithGap(store);
    final controller = EditorController(
      store: store,
      event: fixture.event,
      type: sleepType(),
      person: fixture.person,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('open-editor'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (context) =>
                        EventEditor(controller: controller),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-editor')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('editor-start')),
      '2026-12-12 02:30',
    );
    await tester.pump();
    expect(find.byKey(const Key('editor-correction-flags')), findsOneWidget);
    expect(find.textContaining('outside'), findsOneWidget);
    expect(find.byKey(const Key('editor-issue')), findsNothing);
    expect(controller.canSave, isTrue);

    await tester.tap(find.byKey(const Key('editor-cancel')));
    await tester.pumpAndSettle();
  });
}

Future<({Person person, EventRecord event})> _nightWithGap(
  SqliteStore store,
) async {
  final person = await store.ensureDefaultPerson();
  await store.ensureDefaultTypes();
  final opened = (await store.apply(
    StartEvent(
      operationId: OperationId('op-gap-editor-night-start'),
      personId: person.id,
      requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
      typeId: const EventTypeId('t-sleep'),
      start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
    ),
  ) as Committed).event;
  final closed = (await store.apply(
    EndEvent(
      operationId: OperationId('op-gap-editor-night-end'),
      personId: person.id,
      requestedAt: DateTime.utc(2026, 12, 12, 6, 10),
      eventId: opened.id,
      end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
      expectedRevision: opened.revisionId,
    ),
  ) as Committed).event;
  final added = await store.apply(
    AddInterruption.known(
      operationId: OperationId('op-gap-editor-gap'),
      personId: person.id,
      requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
      eventId: closed.id,
      start: atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 12, 2, 20, 60, 'Europe/Paris'),
      expectedRevision: closed.revisionId,
    ),
  );
  return (person: person, event: (added as Committed).event);
}
