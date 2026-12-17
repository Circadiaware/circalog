import 'package:circalog/app/strings.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/analysis_controller.dart';
import 'package:circalog/features/more/session_links_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  Instant at(int day, int hour, [int minute = 0]) =>
      atUtc(2026, 12, day, hour, minute, 60, 'Europe/Paris');
  final now = at(11, 12);

  Future<EventRecord> createSleep(
    SqliteStore store,
    String op,
    Instant start,
    Instant? end,
  ) async {
    final person = await store.ensureDefaultPerson();
    final result = await store.apply(
      end == null
          ? StartEvent(
              operationId: OperationId(op),
              personId: person.id,
              requestedAt: now.utc,
              typeId: sleepType().id,
              start: start,
            )
          : CreateEvent(
              operationId: OperationId(op),
              personId: person.id,
              requestedAt: now.utc,
              typeId: sleepType().id,
              start: start,
              end: end,
            ),
    );
    return (result as Committed).event;
  }

  testWidgets('a user can link sessions into a chain, inspect it, refuse overlaps and unlink one link', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(600, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.ensureDefaultTypes();
    final first = await createSleep(store, 'session-first', at(8, 23), at(9, 5));
    final second = await createSleep(store, 'session-second', at(9, 5, 30), at(9, 9));
    final third = await createSleep(store, 'session-third', at(9, 23), at(10, 7));
    final overlap = await createSleep(store, 'session-overlap', at(9, 4), at(9, 6));
    final open = await createSleep(store, 'session-open', at(10, 23), null);
    final person = await store.ensureDefaultPerson();
    final controller = AnalysisController(
      store: store,
      person: person,
      types: await store.types(),
      clock: fakeClockAt(now),
      zone: const GraphZone(offsetMinutes: 60, zoneName: 'Europe/Paris'),
    );
    addTearDown(controller.dispose);
    await controller.load();
    expect(
      controller.wakeSeries.clearSamples.where((s) => s.kind == WakeKind.linked),
      isEmpty,
    );

    var changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: SessionLinksScreen(
          store: store,
          person: person,
          types: await store.types(),
          clock: fakeClockAt(now),
          onChanged: () => changes++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final openTile = tester.widget<CheckboxListTile>(
      find.byKey(Key('session-link-select-${open.id.value}')),
    );
    expect(openTile.onChanged, isNull);
    expect(find.textContaining(CircalogStrings.sleepLinksOpen), findsWidgets);

    // Select an overlapping pair: the UI refuses cleanly without writing.
    await tester.tap(find.byKey(Key('session-link-select-${first.id.value}')));
    await tester.tap(find.byKey(Key('session-link-select-${overlap.id.value}')));
    await tester.pumpAndSettle();
    expect(find.text(CircalogStrings.sleepLinksInvalid), findsOneWidget);
    await tester.tap(find.byKey(const Key('session-link-apply')));
    await tester.pumpAndSettle();
    expect(await store.sessionLinksFor(first.id), isEmpty);
    expect(await store.sessionLinksFor(overlap.id), isEmpty);

    // Deselect the overlap, then link a three-session chain in time order.
    await tester.tap(find.byKey(Key('session-link-select-${overlap.id.value}')));
    await tester.tap(find.byKey(Key('session-link-select-${second.id.value}')));
    await tester.tap(find.byKey(Key('session-link-select-${third.id.value}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('session-link-apply')));
    await tester.pumpAndSettle();

    expect(find.text(CircalogStrings.sleepLinksLinked), findsOneWidget);
    expect(
      (await store.sessionLinksFor(first.id)).single.laterId,
      second.id,
    );
    expect(await store.sessionLinksFor(second.id), hasLength(2));
    expect(find.byKey(const Key('session-links-chain-0')), findsOneWidget);
    expect(find.text('Sleep chain · 3 sessions'), findsOneWidget);
    expect(
      find.byKey(Key('session-link-${first.id.value}-${second.id.value}')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('session-link-${second.id.value}-${third.id.value}')),
      findsOneWidget,
    );
    expect(changes, 1);
    final linked = AnalysisController(
      store: store,
      person: person,
      types: await store.types(),
      clock: fakeClockAt(now),
      zone: const GraphZone(offsetMinutes: 60, zoneName: 'Europe/Paris'),
    );
    addTearDown(linked.dispose);
    await linked.load();
    final sample = linked.wakeSeries.clearSamples
        .singleWhere((item) => item.wake == third.end);
    expect(sample.kind, WakeKind.linked);
    expect(sample.linkedEventIds, unorderedEquals([first.id, second.id, third.id]));

    // Inspect and remove one link; the remaining chain still joins second and third.
    await tester.tap(
      find.byKey(Key('session-link-unlink-${first.id.value}-${second.id.value}')),
    );
    await tester.pumpAndSettle();
    expect(find.text(CircalogStrings.sleepLinksUnlinked), findsOneWidget);
    expect(await store.sessionLinksFor(first.id), isEmpty);
    expect((await store.sessionLinksFor(second.id)).single.laterId, third.id);
    expect(find.text('Sleep chain · 2 sessions'), findsOneWidget);
    expect(changes, 2);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  test('links survive restart and export/import, and wake views use the linked final wake', () async {
    final path = await tempDatabasePath();
    var store = await SqliteStore.open(path);
    addTearDown(() => removeDatabaseFiles(path));
    await store.ensureDefaultTypes();
    final firstPerson = await store.ensureDefaultPerson();
    final first = await createSleep(store, 'persist-first', at(8, 23), at(9, 5));
    final second = await createSleep(store, 'persist-second', at(9, 5, 30), at(9, 9));
    expect(
      await store.apply(
        LinkSessions(
          operationId: const OperationId('persist-link'),
          personId: firstPerson.id,
          requestedAt: now.utc,
          earlierId: first.id,
          laterId: second.id,
          expectedEarlierRevision: first.revisionId,
          expectedLaterRevision: second.revisionId,
        ),
      ),
      isA<Committed>(),
    );

    await store.close();
    store = await SqliteStore.open(path);
    final person = await store.ensureDefaultPerson();
    expect((await store.sessionLinksFor(first.id)).single.laterId, second.id);
    final analysis = AnalysisController(
      store: store,
      person: person,
      types: await store.types(),
      clock: fakeClockAt(now),
      zone: const GraphZone(offsetMinutes: 60, zoneName: 'Europe/Paris'),
    );
    addTearDown(analysis.dispose);
    await analysis.load();
    final sample = analysis.wakeSeries.clearSamples.single;
    expect(sample.kind, WakeKind.linked);
    expect(sample.wake, second.end);
    expect(sample.linkedEventIds, unorderedEquals([first.id, second.id]));

    final exported = store.exports.exportSnapshot(
      ExportScope.person,
      personId: person.id,
    );
    final targetPath = await tempDatabasePath();
    final target = await SqliteStore.open(targetPath);
    addTearDown(() async {
      await target.close();
      await removeDatabaseFiles(targetPath);
    });
    final preview = target.imports
        .stage(exported.bytes)
        .importPreview({person.id: null});
    preview.importApply();
    final importedOwner = (await target.people()).single;
    final links = await target.sessionLinksFor(first.id);
    expect(links.single.laterId, second.id);
    final importedAnalysis = AnalysisController(
      store: target,
      person: importedOwner,
      types: await target.types(),
      clock: fakeClockAt(now),
      zone: const GraphZone(offsetMinutes: 60, zoneName: 'Europe/Paris'),
    );
    addTearDown(importedAnalysis.dispose);
    await importedAnalysis.load();
    expect(importedAnalysis.wakeSeries.clearSamples.single.wake, second.end);
    expect(importedAnalysis.wakeSeries.clearSamples.single.kind, WakeKind.linked);

    // Replaying the imported snapshot adds no duplicate link.
    final replay = target.imports
        .stage(exported.bytes)
        .importPreview({person.id: importedOwner.id});
    expect(replay.counts.hasChanges, isFalse);
    replay.importApply();

    final unlink = UnlinkSessions(
      operationId: const OperationId('persist-unlink'),
      personId: person.id,
      requestedAt: now.utc,
      earlierId: first.id,
      laterId: second.id,
    );
    expect(await store.apply(unlink), isA<Committed>());
    expect(await store.sessionLinksFor(first.id), isEmpty);
    expect(await store.apply(unlink), isA<AlreadyApplied>());
    final missing = UnlinkSessions(
      operationId: const OperationId('persist-unlink-missing'),
      personId: person.id,
      requestedAt: now.utc,
      earlierId: first.id,
      laterId: second.id,
    );
    expect(await store.apply(missing), isA<Rejected>());
    await store.close();
    store = await SqliteStore.open(path);
    addTearDown(store.close);
    expect(await store.sessionLinksFor(first.id), isEmpty);
  });
}
