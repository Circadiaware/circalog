import 'dart:convert';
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
import 'package:sqlite3/sqlite3.dart';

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

  Future<EventRecord> sleep(Instant start, Instant? end, {PersonId? owner}) =>
      save(
        CreateEvent(
          operationId: OperationId('sleep-${start.utc}'),
          personId: owner ?? person.id,
          requestedAt: now.utc,
          typeId: sleepType().id,
          start: start,
          end: end,
        ),
      );

  Future<void> link(EventRecord first, EventRecord second) async {
    await save(
      LinkSessions(
        operationId: OperationId('link-${first.id.value}-${second.id.value}'),
        personId: person.id,
        requestedAt: now.utc,
        earlierId: first.id,
        laterId: second.id,
        expectedEarlierRevision: first.revisionId,
        expectedLaterRevision: second.revisionId,
      ),
    );
  }

  const study = GraphFilters(tagNames: {'Study'});

  Future<EventRecord> tag(EventRecord event) => save(
    SetEventTags(
      operationId: OperationId('study-${event.id.value}'),
      personId: event.personId,
      requestedAt: now.utc,
      eventId: event.id,
      tagNames: const ['Study'],
      expectedRevision: event.revisionId,
    ),
  );

  Future<AnalysisController> load({
    GraphFilters filters = const GraphFilters(),
    GraphWindow? window,
  }) async {
    final controller = AnalysisController(
      store: store,
      person: person,
      types: await store.types(),
      clock: fakeClockAt(now),
      zone: const GraphZone(offsetMinutes: 0),
      filters: filters,
      window: window,
    );
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.error, isNull);
    return controller;
  }

  test(
    'a hidden middle cannot isolate a visible wake from a disputed link',
    () async {
      final first = await sleep(at(7, 23), at(8, 2));
      final middle = await sleep(at(8, 3), at(8, 4));
      final tail = await tag(await sleep(at(8, 5), at(8, 7)));
      await link(first, middle);
      await link(middle, tail);
      final other = await store.createPerson(leoPerson());
      await tag(await sleep(at(8, 6), at(8, 9), owner: other.id));
      final byTag = await load(filters: study);
      final byWindow = await load(
        window: GraphWindow.custom(
          startDate: at(8, 0).utc,
          boundaryHour: 5,
          dayCount: 1,
        ),
      );
      for (final controller in [byTag, byWindow]) {
        for (final mode in WakeSeriesMode.values) {
          controller.setWakeMode(mode);
          final wake = controller.wakeSeries.clearSamples.single;
          expect(wake.eventId, tail.id);
          expect(wake.wake, at(8, 7));
          expect(wake.linkedEventIds, [tail.id]);
        }
      }

      // Local writes are linear. Model an imported competing root revision, leaving the displayed version and the two links intact.
      final raw = sqlite3.open(path);
      try {
        final rival = first.toJson()
          ..['revisionId'] = 'alternative'
          ..['start'] = at(7, 22).toJson();
        raw.execute(
          'INSERT INTO event_revisions (revision_id, event_id, parent_revision_id, snapshot_json, created_at_utc) VALUES (?, ?, NULL, ?, ?)',
          [
            'alternative',
            first.id.value,
            jsonEncode(rival),
            now.utc.toIso8601String(),
          ],
        );
      } finally {
        raw.close();
      }
      expect(await store.disputedEventIds(person.id), {first.id});
      final full = await load();
      final wakes = <List<DateTime>>[];
      for (final controller in [full, byTag, byWindow]) {
        await controller.load();
        expect(controller.error, isNull);
        if (controller != full) {
          expect(controller.filteredEvents.map((e) => e.id), [tail.id]);
          expect(controller.sleepReports.keys, [tail.id]);
          expect(controller.stats.countsByType, {sleepType().id: 1});
          expect(controller.stats.excludedCount, 0);
          expect(controller.stats.durationByType[sleepType().id]!.meanHours, 2);
        }
        for (final mode in WakeSeriesMode.values) {
          controller.setWakeMode(mode);
          wakes.add(
            controller.wakeSeries.samples.map((s) => s.wake!.utc).toList(),
          );
        }
      }
      expect(wakes, everyElement(isEmpty));
    },
  );

  test(
    'a hidden open branch cannot turn the tagged branch into a comparison',
    () async {
      final prior = await tag(await sleep(at(6, 23), at(7, 6)));
      final first = await sleep(at(7, 23), at(8, 2));
      final visible = await tag(await sleep(at(8, 3), at(8, 4)));
      final open = await sleep(at(8, 5), null);
      await link(first, visible);
      await link(first, open);
      final controller = await load(filters: study);
      for (final mode in WakeSeriesMode.values) {
        controller.setWakeMode(mode);
        expect(controller.stats.countsByType, {sleepType().id: 2});
        expect(controller.wakeSeries.excludedOpenIds, isEmpty);
        expect(controller.stats.clockChange, isNull);
        expect(controller.wakeSeries.clearSamples.single.eventId, prior.id);
      }
    },
  );

  test(
    'a hidden earlier wake stage does not hide a legitimate final wake',
    () async {
      final first = await tag(await sleep(at(7, 23), at(8, 4)));
      final last = await sleep(at(8, 5), at(8, 7));
      await link(first, last);
      final moved = await save(
        CorrectStart(
          operationId: const OperationId('overlap'),
          personId: person.id,
          requestedAt: now.utc,
          eventId: last.id,
          start: at(8, 0),
          expectedRevision: last.revisionId,
        ),
      );
      final controller = await load(filters: study);
      expect(controller.wakeSeries.samples, isEmpty);
      await save(
        SetStage(
          operationId: const OperationId('stage'),
          personId: person.id,
          requestedAt: now.utc,
          eventId: last.id,
          kind: StageKind.wake,
          at: at(8, 3),
          expectedRevision: moved.revisionId,
        ),
      );
      await controller.load();
      for (final mode in WakeSeriesMode.values) {
        controller.setWakeMode(mode);
        final wake = controller.wakeSeries.samples.single;
        expect(wake.eventId, first.id);
        expect(wake.wake, at(8, 4));
        expect(wake.linkedEventIds, [first.id]);
      }
    },
  );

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
