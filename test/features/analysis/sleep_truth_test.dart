import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/analysis/analysis_controller.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/analysis/wake_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';
import '../../support/recorded_night.dart';
import '../../support/temp_database.dart';
import '../../support/wake_fixtures.dart';

void main() {
  Future<AnalysisController> pumpNight(
    WidgetTester tester, {
    bool uncertain = false,
    bool bedOnly = false,
  }) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await tester.binding.setSurfaceSize(const Size(700, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final person = await store.ensureDefaultPerson();
    final types = await store.ensureDefaultTypes();
    final night = await recordedNight(
      store,
      person.id,
      uncertain: uncertain,
      bedOnly: bedOnly,
    );
    expect(
      await store.apply(
        SetEventTags(
          operationId: const OperationId('tag'),
          personId: person.id,
          requestedAt: night.end!.utc,
          eventId: night.id,
          tagNames: const ['Home'],
          expectedRevision: night.revisionId,
        ),
      ),
      isA<Committed>(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AnalysisScreen(
          store: store,
          person: person,
          types: types,
          clock: fakeClockAt(night.end!),
          zone: wakeZone(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester
        .state<AnalysisScreenState>(find.byType(AnalysisScreen))
        .controller;
  }

  testWidgets('a staged wake, not getting up, feeds Daily and Episodes', (
    tester,
  ) async {
    final controller = await pumpNight(tester);
    expect(controller.wakeSeries.clearSamples.single.wake!.local.hour, 7);
    await tester.tap(find.byKey(const Key('analysis-view-wake-change')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wake-mode-episodes')));
    await tester.pumpAndSettle();
    expect(find.textContaining('11 Dec 07:00'), findsOneWidget);
  });

  testWidgets(
    'dial shows the actual awake gap, statistics and trend report asleep separately from bed',
    (tester) async {
      final controller = await pumpNight(tester);
      final spans = tester
          .widget<SleepClockChart>(find.byType(SleepClockChart))
          .spans;
      expect(spans.map((s) => (s.startMinutes, s.durationMinutes)), [
        (1410.0, 150.0),
        (140.0, 280.0),
      ]);
      expect(find.textContaining('Asleep 7 h 10'), findsWidgets);
      expect(find.textContaining('In bed 9 h'), findsWidgets);
      expect(find.textContaining('02:00'), findsWidgets);
      expect(find.textContaining('02:20'), findsWidgets);
      expect(
        controller.stats.durationByType[sleepType().id]!.meanHours,
        closeTo(430 / 60, 1e-10),
      );
      expect(
        controller.stats.durationByTag['Home']!.medianHours,
        closeTo(430 / 60, 1e-10),
      );
      await tester.tap(find.byKey(const Key('analysis-view-duration-trend')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DurationTrendChart>(find.byType(DurationTrendChart))
            .points
            .single
            .hours,
        closeTo(430 / 60, 1e-10),
      );
    },
  );

  testWidgets(
    'uncertain time stays labelled without a fabricated cut or settled sleep total',
    (tester) async {
      final controller = await pumpNight(tester, uncertain: true);
      expect(controller.stats.durationByType, isEmpty);
      expect(controller.stats.countsByType[sleepType().id], 1);
      expect(controller.wakeSeries.clearSamples.single.wake!.local.hour, 7);
      expect(find.textContaining('About 15 min'), findsWidgets);
      expect(find.textContaining('placement unknown'), findsWidgets);
      expect(
        tester.widget<SleepClockChart>(find.byType(SleepClockChart)).spans,
        hasLength(2),
      );
      await tester.tap(find.byKey(const Key('analysis-view-duration-trend')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DurationTrendChart>(find.byType(DurationTrendChart))
            .points,
        isEmpty,
      );
    },
  );

  testWidgets(
    'bed boundaries alone do not imply onset, a wake or completed sleep',
    (tester) async {
      final controller = await pumpNight(tester, bedOnly: true);
      expect(controller.wakeSeries.samples, isEmpty);
      expect(controller.stats.durationByType, isEmpty);
      expect(
        tester.widget<SleepClockChart>(find.byType(SleepClockChart)).spans,
        isEmpty,
      );
      expect(find.textContaining('In bed 9 h'), findsWidgets);
    },
  );

  for (final repeated in [true, false]) {
    test(
      'dial splits a ${repeated ? "repeated" : "skipped"} hour at the real transition',
      () {
        final zone = repeated
            ? dstZone()
            : GraphZone(
                offsetMinutes: 60,
                transitions: [
                  ZoneTransition(
                    utc: DateTime.utc(2026, 12, 11, 1),
                    offsetMinutesAfter: 120,
                  ),
                ],
              );
        final start = atUtc(
          2026,
          12,
          11,
          1,
          30,
          repeated ? 120 : 60,
          'Europe/Paris',
        );
        final end = atUtc(
          2026,
          12,
          11,
          repeated ? 2 : 3,
          30,
          repeated ? 60 : 120,
          'Europe/Paris',
        );
        final night = EventRecord(
          id: const EventId('dst'),
          personId: mePerson().id,
          typeId: sleepType().id,
          start: start,
          end: end,
          createdAtUtc: start.utc,
          modifiedAtUtc: end.utc,
          revisionId: const RevisionId('r'),
        );
        final spans = buildSleepClockSpans(
          events: [night],
          types: [sleepType()],
          disputedIds: {},
          zone: zone,
        );
        expect(
          spans.map((s) => (s.startMinutes, s.durationMinutes)),
          repeated
              ? [(90.0, 90.0), (120.0, 30.0)]
              : [(90.0, 30.0), (180.0, 30.0)],
        );
        expect(
          spans.fold<double>(0, (total, s) => total + s.durationMinutes),
          repeated ? 120 : 60,
        );
      },
    );
  }
}
