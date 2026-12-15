import 'dart:io';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/stage.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/analysis_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  late String path;
  late SqliteStore store;
  final person = mePerson();
  Instant at(int day, int hour) => atUtc(2026, 12, day, hour, 0, 0);
  final now = at(8, 10);
  setUp(() async {
    path = await tempDatabasePath();
    addTearDown(() async {
      await removeDatabaseFiles(path);
      expect(File(path).parent.existsSync(), isFalse);
    });
    store = await SqliteStore.open(path);
    addTearDown(() => store.close());
    await store.createPerson(person);
    await store.ensureDefaultTypes();
  });

  Future<EventRecord> save(DiaryOperation operation) async =>
      (await store.apply(operation) as Committed).event;

  Future<EventRecord> sleep(Instant start, Instant end) => save(
    CreateEvent(
      operationId: OperationId('sleep-${start.utc}'),
      personId: person.id,
      requestedAt: now.utc,
      typeId: sleepType().id,
      start: start,
      end: end,
    ),
  );

  Future<void> link(EventRecord first, EventRecord second) async {
    await save(
      LinkSessions(
        operationId: OperationId('link-${first.id.value}'),
        personId: person.id,
        requestedAt: now.utc,
        earlierId: first.id,
        laterId: second.id,
        expectedEarlierRevision: first.revisionId,
        expectedLaterRevision: second.revisionId,
      ),
    );
  }

  Future<AnalysisController> load() async {
    final controller = AnalysisController(
      store: store,
      person: person,
      types: await store.types(),
      clock: fakeClockAt(now),
      zone: const GraphZone(offsetMinutes: 0),
    );
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.error, isNull);
    return controller;
  }

  for (final staged in [false, true]) {
    test(
      staged
          ? 'an earlier explicit wake stops a later bed end winning the link'
          : 'reordering linked starts preserves the final wake after reopening',
      () async {
        final prior = await sleep(at(6, 23), at(7, 6));
        final first = await sleep(at(7, 23), at(8, 4));
        final last = await sleep(at(8, 5), at(8, 7));
        await link(first, last);
        final start = staged ? at(8, 0) : at(7, 22);
        final edited = await save(
          CorrectStart(
            operationId: const OperationId('move-start'),
            personId: person.id,
            requestedAt: now.utc,
            eventId: last.id,
            start: start,
            expectedRevision: last.revisionId,
          ),
        );
        if (staged) {
          await save(
            SetStage(
              operationId: const OperationId('woke-before-getting-up'),
              personId: person.id,
              requestedAt: now.utc,
              eventId: last.id,
              kind: StageKind.wake,
              at: at(8, 3),
              expectedRevision: edited.revisionId,
            ),
          );
        }
        await store.close();
        store = await SqliteStore.open(path);
        final saved = (await store.eventById(last.id))!;
        expect(saved.start, start);
        expect(saved.end, at(8, 7));
        expect((await store.sessionLinksFor(first.id)).single.laterId, last.id);
        final controller = await load();
        final observed = <(DateTime, EventId, int)>[];
        for (final mode in WakeSeriesMode.values) {
          controller.setWakeMode(mode);
          final samples = controller.wakeSeries.clearSamples;
          expect(samples, hasLength(2));
          expect(samples.last.previousEventId, prior.id);
          expect(
            samples.last.linkedEventIds,
            unorderedEquals([first.id, last.id]),
          );
          observed.add((
            samples.last.wake!.utc,
            samples.last.eventId,
            samples.last.localClockDelta!.inMinutes,
          ));
        }
        final expected = staged
            ? (at(8, 4).utc, first.id, -120)
            : (at(8, 7).utc, last.id, 60);
        expect(observed, [expected, expected]);
      },
    );
  }
}
