import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/analysis_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/analysis_seed.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';
import '../../support/wake_fixtures.dart';

void main() {
  test(
    'a disputed part of a linked night blocks a settled wake on either side',
    () async {
      final seed = await seedAnalysisFixtures();
      addTearDown(seed.dispose);
      final after = atUtc(2026, 12, 14, 8, 0, 60, 'Europe/Paris');
      final tail = (await seed.store.apply(
        CreateEvent(
          operationId: const OperationId('after-dispute'),
          personId: seed.person.id,
          requestedAt: after.utc,
          typeId: sleepType().id,
          start: after,
          end: atUtc(2026, 12, 14, 10, 0, 60, 'Europe/Paris'),
        ),
      ) as Committed).event;
      for (final (earlier, later) in [
        (seed.sleep11h, seed.disputed),
        (seed.disputed, tail),
      ]) {
        expect(
          await seed.store.apply(
            LinkSessions(
              operationId: OperationId('join-${earlier.id.value}'),
              personId: seed.person.id,
              requestedAt: after.utc,
              earlierId: earlier.id,
              laterId: later.id,
              expectedEarlierRevision: earlier.revisionId,
              expectedLaterRevision: later.revisionId,
            ),
          ),
          isA<Committed>(),
        );
      }
      final controller = AnalysisController(
        store: seed.store,
        person: seed.person,
        types: await seed.store.types(),
        clock: fakeClockAt(after),
        zone: wakeZone(),
      );
      addTearDown(controller.dispose);
      await controller.load();
      for (final mode in WakeSeriesMode.values) {
        controller.setWakeMode(mode);
        expect(
          controller.wakeSeries.clearSamples.map((s) => s.eventId),
          seed.sleeps.take(4).map((e) => e.id),
        );
        expect(controller.stats.excludedDisputedIds, [seed.disputed.id]);
        expect(controller.stats.excludedOpenIds, [seed.open.id]);
        expect(
          controller
              .stats
              .durationByType[sleepType().id]!
              .contributions
              .last
              .hours,
          2,
        );
      }
    },
  );

  test(
    'an open continuation withholds the final wake until saved, in both modes',
    () async {
      final path = await tempDatabasePath();
      final store = await SqliteStore.open(path);
      addTearDown(() async {
        await store.close();
        await removeDatabaseFiles(path);
      });
      final person = await store.ensureDefaultPerson();
      final types = await store.ensureDefaultTypes();
      Instant at(int day, int hour, [int minute = 0]) =>
          atUtc(2026, 12, day, hour, minute, 60, 'Europe/Paris');
      Future<EventRecord> sleep(Instant start, Instant? end) async =>
          (await store.apply(
            CreateEvent(
              operationId: OperationId('add-${start.utc}'),
              personId: person.id,
              requestedAt: start.utc,
              typeId: sleepType().id,
              start: start,
              end: end,
            ),
          ) as Committed).event;
      final prior = await sleep(at(7, 23), at(8, 7));
      final first = await sleep(at(8, 23), at(9, 5));
      final next = await sleep(at(9, 5, 30), null);
      expect(
        await store.apply(
          LinkSessions(
            operationId: const OperationId('link'),
            personId: person.id,
            requestedAt: next.start.utc,
            earlierId: first.id,
            laterId: next.id,
            expectedEarlierRevision: first.revisionId,
            expectedLaterRevision: next.revisionId,
          ),
        ),
        isA<Committed>(),
      );
      final controller = AnalysisController(
        store: store,
        person: person,
        types: types,
        clock: fakeClockAt(at(9, 9)),
        zone: wakeZone(),
      );
      addTearDown(controller.dispose);
      await controller.load();
      for (final mode in WakeSeriesMode.values) {
        controller.setWakeMode(mode);
        expect(controller.wakeSeries.clearSamples.map((s) => s.eventId), [
          prior.id,
        ]);
        expect(controller.wakeSeries.excludedOpenIds, [next.id]);
        expect(
          controller.wakeSeries.excludedOpenSamples.single.linkedEventIds,
          [first.id, next.id],
        );
        expect(controller.stats.clockChange, isNull);
        expect(controller.stats.excludedOpenIds, [next.id]);
        expect(controller.stats.durationByType[sleepType().id]!.meanHours, 7);
      }
      expect((await store.eventById(first.id))!.toJson(), first.toJson());
      expect((await store.eventById(next.id))!.toJson(), next.toJson());
      expect(
        await store.apply(
          EndEvent(
            operationId: const OperationId('end'),
            personId: person.id,
            requestedAt: at(9, 9).utc,
            eventId: next.id,
            end: at(9, 9),
            expectedRevision: next.revisionId,
          ),
        ),
        isA<Committed>(),
      );
      await controller.load();
      for (final mode in WakeSeriesMode.values) {
        controller.setWakeMode(mode);
        expect(controller.wakeSeries.clearSamples.last.wake, at(9, 9));
        expect(controller.stats.clockChange!.meanMinutes, 120);
        expect(
          controller.stats.durationByType[sleepType().id]!.contributions.map(
            (c) => c.hours,
          ),
          [8, 6, 3.5],
        );
      }
    },
  );

  test('a hidden final session never promotes the earlier wake into a Daily comparison', () {
    final events = [wakeTuesday(), wakeWednesdayEarly(), wakeFriday()];
    final series = dailySeries(
      person: mePerson().id,
      events: events,
      links: [wednesdayLink()],
      zone: wakeZone(),
    );
    expect(series.clearSamples.map((s) => s.eventId), [
      events.first.id,
      events.last.id,
    ]);
    expect(series.gaps.map((gap) => gap.diaryDay.day), [9, 10]);
    expect(series.clearSamples.last.elapsedDelta, isNull);
    expect(
      episodesSeries(
        person: mePerson().id,
        events: events,
        links: [wednesdayLink()],
        zone: wakeZone(),
      ).samples.last.previousEventId,
      events.first.id,
    );
  });
}
