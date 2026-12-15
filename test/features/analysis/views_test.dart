import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/analysis_controller.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/analysis/wake_chart.dart';
import 'package:circalog/features/editor/event_editor.dart';

import '../../support/analysis_seed.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';
import '../../support/wake_fixtures.dart';

/// Task 6.3: sleep clock, wake-time change, duration trend and light-session
/// views all read the same filtered series; Hours and Clock change stay
/// distinct; Daily is the default and the switch changes only the view; empty
/// states explain missing data, days and readings without inventing readings.
void main() {
  final clock = fakeClockAt(atUtc(2026, 12, 15, 9, 0, 60, 'Europe/Paris'));

  Future<void> pumpScreen(
    WidgetTester tester,
    SqliteStore store, {
    Size size = const Size(700, 2600),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final types = await store.types();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: AnalysisScreen(
          store: store,
          person: mePerson(),
          types: types,
          clock: clock,
          zone: wakeZone(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  }

  Future<List<String>> eventSnapshot(SqliteStore store) async {
    final events = await store.history(mePerson().id, includeDeleted: true);
    return <String>[for (final event in events) jsonEncode(event.toJson())];
  }

  Future<({SqliteStore store, List<EventRecord> events, EventRecord wedEarly, EventRecord wedLate, EventRecord friday})>
  seedWakeWeek() async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.createPerson(mePerson());
    await store.ensureDefaultTypes();
    final fixtures = <EventRecord>[
      wakeMonday(),
      wakeTuesday(),
      wakeWednesdayEarly(),
      wakeWednesdayLate(),
      wakeFriday(),
    ];
    final committed = <EventRecord>[];
    for (final fixture in fixtures) {
      final event = (await store.apply(
        CreateEvent(
          operationId: OperationId('op-views-${fixture.id.value}'),
          personId: mePerson().id,
          requestedAt: fixture.start.utc,
          typeId: fixture.typeId,
          start: fixture.start,
          end: fixture.end,
        ),
      ) as Committed).event;
      committed.add(event);
    }
    return (
      store: store,
      events: committed,
      wedEarly: committed[2],
      wedLate: committed[3],
      friday: committed[4],
    );
  }

  Future<({SqliteStore store, List<EventRecord> lightEvents, EventRecord openLight})>
  seedLightSessions() async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.createPerson(mePerson());
    await store.ensureDefaultTypes();
    await store.createEventType(lightTherapyType());
    final sessions = <EventRecord>[
      EventRecord(
        id: const EventId('e-light-morning'),
        personId: mePerson().id,
        typeId: lightTherapyType().id,
        start: atUtc(2026, 12, 14, 8, 0, 60, 'Europe/Paris'),
        end: atUtc(2026, 12, 14, 8, 45, 60, 'Europe/Paris'),
        createdAtUtc: DateTime.utc(2026, 12, 14, 7, 45),
        modifiedAtUtc: DateTime.utc(2026, 12, 14, 7, 45),
        revisionId: const RevisionId('r-light-morning'),
      ),
      EventRecord(
        id: const EventId('e-light-evening'),
        personId: mePerson().id,
        typeId: lightTherapyType().id,
        start: atUtc(2026, 12, 14, 18, 30, 60, 'Europe/Paris'),
        end: atUtc(2026, 12, 14, 19, 0, 60, 'Europe/Paris'),
        createdAtUtc: DateTime.utc(2026, 12, 14, 18, 0),
        modifiedAtUtc: DateTime.utc(2026, 12, 14, 18, 0),
        revisionId: const RevisionId('r-light-evening'),
      ),
    ];
    final committed = <EventRecord>[];
    for (final fixture in sessions) {
      final event = (await store.apply(
        CreateEvent(
          operationId: OperationId('op-light-${fixture.id.value}'),
          personId: mePerson().id,
          requestedAt: fixture.start.utc,
          typeId: fixture.typeId,
          start: fixture.start,
          end: fixture.end,
        ),
      ) as Committed).event;
      committed.add(event);
    }
    final openFixture = EventRecord(
      id: const EventId('e-light-open'),
      personId: mePerson().id,
      typeId: lightTherapyType().id,
      start: atUtc(2026, 12, 15, 8, 0, 60, 'Europe/Paris'),
      createdAtUtc: DateTime.utc(2026, 12, 15, 7, 0),
      modifiedAtUtc: DateTime.utc(2026, 12, 15, 7, 0),
      revisionId: const RevisionId('r-light-open'),
    );
    final open = (await store.apply(
      StartEvent(
        operationId: const OperationId('op-light-open'),
        personId: mePerson().id,
        requestedAt: openFixture.start.utc,
        typeId: lightTherapyType().id,
        start: openFixture.start,
      ),
    ) as Committed).event;
    return (store: store, lightEvents: committed, openLight: open);
  }

  testWidgets('each view reads the same filtered series and one-tap switch changes only the view', (
    tester,
  ) async {
    final seeded = await seedAnalysisFixtures();
    addTearDown(seeded.dispose);
    await pumpScreen(tester, seeded.store);
    final state = tester.state<AnalysisScreenState>(
      find.byType(AnalysisScreen),
    );
    final controller = state.controller;
    final eventsBefore = controller.filteredEvents;
    final wakeBefore = controller.wakeSeries;
    final statsBefore = controller.stats;
    final storedBefore = await eventSnapshot(seeded.store);

    expect(controller.view, AnalysisView.sleepClock);
    expect(controller.wakeMode, WakeSeriesMode.daily);
    final sleepChart = tester.widget<SleepClockChart>(
      find.byType(SleepClockChart),
    );
    expect(identical(sleepChart.events, eventsBefore), isTrue);
    expect(sleepChart.spans, hasLength(5));
    expect(sleepChart.openSleeps, hasLength(1));
    expect(find.text('Local time'), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('06:00'), findsOneWidget);
    expect(find.text('12:00'), findsOneWidget);
    expect(find.text('18:00'), findsOneWidget);
    expect(
      find.byKey(Key('sleep-clock-open-${seeded.open.id.value}')),
      findsOneWidget,
    );

    // One tap switches to the wake-time change view.
    await tester.tap(find.byKey(const Key('analysis-view-wake-change')));
    await tester.pumpAndSettle();
    expect(controller.view, AnalysisView.wakeChange);
    expect(controller.wakeMode, WakeSeriesMode.daily);
    expect(identical(controller.wakeSeries, wakeBefore), isTrue);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('wake-mode-daily'))).selected,
      isTrue,
    );
    final wakeChart = tester.widget<WakeChangeChart>(
      find.byType(WakeChangeChart),
    );
    expect(identical(wakeChart.series, controller.wakeSeries), isTrue);
    expect(wakeChart.series.mode, WakeSeriesMode.daily);
    expect(find.text('Clock change'), findsWidgets);
    expect(find.text('Diary day'), findsOneWidget);
    expect(find.textContaining('elapsed 24 h 20'), findsOneWidget);
    expect(find.byKey(const Key('wake-open-excluded')), findsOneWidget);

    // One tap switches Daily to Episodes; records and shared series stay put.
    await tester.tap(find.byKey(const Key('wake-mode-episodes')));
    await tester.pumpAndSettle();
    expect(controller.wakeMode, WakeSeriesMode.episodes);
    expect(controller.view, AnalysisView.wakeChange);
    expect(identical(controller.filteredEvents, eventsBefore), isTrue);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('wake-mode-episodes'))).selected,
      isTrue,
    );
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('wake-mode-daily'))).selected,
      isFalse,
    );
    expect(
      tester.widget<WakeChangeChart>(find.byType(WakeChangeChart)).series.mode,
      WakeSeriesMode.episodes,
    );
    expect(await eventSnapshot(seeded.store), storedBefore);

    await tester.tap(find.byKey(const Key('wake-mode-daily')));
    await tester.pumpAndSettle();
    expect(controller.wakeMode, WakeSeriesMode.daily);
    expect(await eventSnapshot(seeded.store), storedBefore);

    // Duration trend consumes the same filtered events and labels hours.
    await tester.tap(find.byKey(const Key('analysis-view-duration-trend')));
    await tester.pumpAndSettle();
    expect(controller.view, AnalysisView.durationTrend);
    final durationChart = tester.widget<DurationTrendChart>(
      find.byType(DurationTrendChart),
    );
    expect(identical(durationChart.events, eventsBefore), isTrue);
    expect(
      durationChart.points.map((point) => point.hours).toList(),
      <double>[3, 5, 7, 9, 11],
    );
    expect(find.text('Hours'), findsWidgets);
    expect(find.text('Date'), findsOneWidget);
    expect(
      find.byKey(const Key('duration-chart-axis-y')),
      findsOneWidget,
    );

    // Light view has an explicit empty state and never invents a reading.
    await tester.tap(find.byKey(const Key('analysis-view-light-sessions')));
    await tester.pumpAndSettle();
    expect(controller.view, AnalysisView.lightSessions);
    final lightChart = tester.widget<LightSessionsChart>(
      find.byType(LightSessionsChart),
    );
    expect(identical(lightChart.events, eventsBefore), isTrue);
    expect(find.byKey(const Key('light-empty')), findsOneWidget);
    expect(find.byKey(const Key('light-reading-empty')), findsOneWidget);
    expect(find.textContaining('lx'), findsNothing);

    // No view switch modified the store or the shared event list.
    expect(await eventSnapshot(seeded.store), storedBefore);
    expect(identical(controller.filteredEvents, eventsBefore), isTrue);
    expect(controller.stats.excludedCount, statsBefore.excludedCount);
  });

  testWidgets('Daily shows ambiguous Wednesday with a gap until chosen and missing Thursday breaks the line; Episodes keeps both times without nap labels', (
    tester,
  ) async {
    final seeded = await seedWakeWeek();
    await pumpScreen(tester, seeded.store);
    final state = tester.state<AnalysisScreenState>(
      find.byType(AnalysisScreen),
    );
    final controller = state.controller;
    final storedBefore = await eventSnapshot(seeded.store);

    await tester.tap(find.byKey(const Key('analysis-view-wake-change')));
    await tester.pumpAndSettle();
    expect(controller.wakeSeries.mode, WakeSeriesMode.daily);
    expect(controller.wakeSeries.gaps, hasLength(2));
    expect(
      find.byKey(const Key('wake-gap-ambiguous-2026-12-09')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('wake-gap-missing-2026-12-10')),
      findsOneWidget,
    );
    expect(find.textContaining('no wake recorded — line broken'), findsOneWidget);
    expect(find.textContaining('05:00'), findsWidgets);
    expect(find.textContaining('09:00'), findsWidgets);
    expect(
      find.byKey(Key('wake-delta-${seeded.friday.id.value}')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(find.byKey(Key('wake-delta-${seeded.friday.id.value}')))
          .data,
      'No comparison',
    );
    expect(find.textContaining('+20 min local'), findsOneWidget);
    expect(find.textContaining('elapsed 24 h 20'), findsOneWidget);
    expect(find.textContaining('Europe/Paris'), findsWidgets);

    // Choosing one Wednesday wake connects the line without writing records.
    await tester.ensureVisible(
      find.byKey(Key('wake-choice-${seeded.wedLate.id.value}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('wake-choice-${seeded.wedLate.id.value}')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('wake-gap-ambiguous-2026-12-09')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('wake-gap-missing-2026-12-10')),
      findsOneWidget,
    );
    expect(find.textContaining('+90 min local'), findsOneWidget);
    expect(find.textContaining('elapsed 25 h 30'), findsOneWidget);
    expect(await eventSnapshot(seeded.store), storedBefore);

    // Episodes includes both Wednesday independent wakes and no nap label.
    await tester.tap(find.byKey(const Key('wake-mode-episodes')));
    await tester.pumpAndSettle();
    expect(controller.wakeSeries.mode, WakeSeriesMode.episodes);
    expect(controller.wakeSeries.samples, hasLength(5));
    expect(
      controller.wakeSeries.samples
          .where((sample) => sample.eventId == seeded.wedEarly.id)
          .length,
      1,
    );
    expect(
      controller.wakeSeries.samples
          .where((sample) => sample.eventId == seeded.wedLate.id)
          .length,
      1,
    );
    expect(find.textContaining('05:00'), findsWidgets);
    expect(find.textContaining('09:00'), findsWidgets);
    expect(find.textContaining(RegExp(r'\b[Nn]ap')), findsNothing);
    expect(
      find.byKey(const Key('wake-gap-ambiguous-2026-12-09')),
      findsNothing,
    );
    expect(find.textContaining('+240 min local'), findsOneWidget);
    expect(await eventSnapshot(seeded.store), storedBefore);
  });

  testWidgets('a measured zero belongs to the entry, not an empty reading state or the duration axis', (tester) async {
    final seeded = await seedLightSessions();
    final event = seeded.lightEvents.first;
    await seeded.store.saveObservation(
      Observation(
        id: const ObservationId('morning-light'),
        eventId: event.id,
        personId: event.personId,
        operationId: const OperationId('op-light-e-light-morning'),
        reading: LightReading.measured(
          source: 'phone sensor',
          lux: 0,
          sampled: event.start,
          received: event.start,
        ),
      ),
    );
    await pumpScreen(tester, seeded.store);
    await tester.tap(find.byKey(const Key('analysis-view-light-sessions')));
    await tester.pumpAndSettle();
    expect(find.textContaining('No light readings recorded'), findsNothing);
    expect(find.text('Hours'), findsWidgets);
    expect(find.textContaining('lx'), findsNothing);
    final entry = find.byKey(Key('light-session-${event.id.value}'));
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.textContaining('0 lx · phone sensor'), findsOneWidget);
  });

  testWidgets('light sessions plot duration against start time and keep the reading state empty', (
    tester,
  ) async {
    final seeded = await seedLightSessions();
    await pumpScreen(tester, seeded.store);
    final state = tester.state<AnalysisScreenState>(
      find.byType(AnalysisScreen),
    );
    final controller = state.controller;
    await tester.tap(find.byKey(const Key('analysis-view-light-sessions')));
    await tester.pumpAndSettle();
    final chart = tester.widget<LightSessionsChart>(
      find.byType(LightSessionsChart),
    );
    expect(identical(chart.events, controller.filteredEvents), isTrue);
    expect(chart.points, hasLength(2));
    expect(
      chart.points.map((point) => point.hours).toList(),
      <double>[0.75, 0.5],
    );
    expect(
      chart.points.map((point) => point.startMinutes).toList(),
      <double>[8 * 60, 18 * 60 + 30],
    );
    expect(find.text('Hours'), findsWidgets);
    expect(find.text('Start time'), findsOneWidget);
    expect(find.textContaining('No light readings recorded'), findsOneWidget);
    expect(find.textContaining('lx'), findsNothing);
    expect(find.byKey(const Key('light-open-excluded')), findsOneWidget);
    expect(find.byKey(const Key('light-empty')), findsNothing);

    await tester.ensureVisible(
      find.byKey(Key('light-session-${seeded.lightEvents.first.id.value}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(Key('light-session-${seeded.lightEvents.first.id.value}')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(EventEditor), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
  });

  testWidgets('views show empty states for missing data, day and reading', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.createPerson(mePerson());
    await store.ensureDefaultTypes();
    await pumpScreen(tester, store);

    expect(find.byKey(const Key('sleep-clock-empty')), findsOneWidget);
    await tester.tap(find.byKey(const Key('analysis-view-wake-change')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wake-empty')), findsOneWidget);
    await tester.tap(find.byKey(const Key('analysis-view-duration-trend')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('duration-empty')), findsOneWidget);
    await tester.tap(find.byKey(const Key('analysis-view-light-sessions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('light-empty')), findsOneWidget);
    expect(find.byKey(const Key('light-reading-empty')), findsOneWidget);
    expect(find.textContaining('lx'), findsNothing);
  });

  testWidgets('views do not overflow at portrait width and 2.0 text scale', (
    tester,
  ) async {
    final seeded = await seedAnalysisFixtures();
    addTearDown(seeded.dispose);
    await pumpScreen(tester, seeded.store, size: const Size(400, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final key in <String>[
      'analysis-view-wake-change',
      'analysis-view-duration-trend',
      'analysis-view-light-sessions',
      'analysis-view-sleep-clock',
    ]) {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
