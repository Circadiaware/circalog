import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/analysis/wake_chart.dart';
import 'package:circalog/features/graph/graph_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';
import '../../support/phone_analysis.dart';
import '../../support/temp_database.dart';
import '../../support/wake_fixtures.dart';

void main() {
  testWidgets(
    'phone entry and correction survive a diary reopen',
    checkPhoneAnalysis,
  );
  late SqliteStore store;
  Instant at(int day, int hour) =>
      atUtc(2026, 12, day, hour, 0, 60, 'Europe/Paris');
  Future<EventRecord> save(
    int day,
    int hour,
    int? until, {
    bool other = false,
  }) async {
    final start = at(day, hour);
    final result = await store.apply(
      CreateEvent(
        operationId: OperationId('add-$day-$hour-$other'),
        personId: other ? leoPerson().id : inezPerson().id,
        requestedAt: start.utc,
        typeId: until == null ? coffeeType().id : sleepType().id,
        start: start,
        end: until == null ? null : at(day, until),
      ),
    );
    return (result as Committed).event;
  }

  Future<void> graph(WidgetTester tester, Size size, double scale) async {
    final path = await tempDatabasePath();
    store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.createPerson(inezPerson());
    await store.createPerson(leoPerson());
    final types = await store.ensureDefaultTypes();
    await save(1, 21, 28);
    await save(8, 17, null);
    await save(9, 8, 12);
    await save(9, 11, 13);
    await save(9, 12, null);
    await save(10, 23, 31);
    await save(10, 23, 32, other: true);
    await save(16, 11, 14);
    await save(16, 12, null);
    await save(16, 13, 14);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: types,
            clock: fakeClockAt(at(15, 9)),
            zone: wakeZone(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(Key(name));
  Future<void> tap(WidgetTester tester, String name) async {
    expect(key(name).hitTestable(), findsOneWidget);
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  for (final (size, scale) in [
    (const Size(400, 800), 2.0),
    (const Size(1200, 800), 1.0),
  ]) {
    testWidgets(
      'Graphs opens Analysis directly at $size and includes full crossing intervals only once',
      (tester) async {
        await graph(tester, size, scale);
        final graphState = tester.state<GraphScreenState>(
          find.byType(GraphScreen),
        );
        final visible = graphState.controller.model.eventIds;
        expect(visible, hasLength(4));
        await tap(tester, 'graph-analysis');
        final controller = tester
            .state<AnalysisScreenState>(find.byType(AnalysisScreen))
            .controller;
        expect(
          controller.filteredEvents.map((e) => e.id),
          unorderedEquals(visible),
        );
        expect(controller.stats.countsByType, {
          sleepType().id: 3,
          coffeeType().id: 1,
        });
        expect(
          controller.stats.durationByType[sleepType().id]!.contributions.map(
            (c) => c.hours,
          ),
          [2, 8, 3],
        );
        expect(find.text(inezPerson().displayName), findsOneWidget);
        expect(find.textContaining('9 Dec 2026 12:00'), findsOneWidget);
        expect(find.textContaining('16 Dec 2026 12:00'), findsOneWidget);
        expect(find.textContaining('full'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'previous range and type filter follow the graph, then the saved start refreshes both views',
    (tester) async {
      await graph(tester, const Size(1200, 900), 1);
      await tap(tester, 'graph-previous');
      await tap(tester, 'graph-filter');
      await tap(tester, 'graph-filter-type-t-sleep');
      await tap(tester, 'graph-filter-close');
      final graphState = tester.state<GraphScreenState>(
        find.byType(GraphScreen),
      );
      final visible = graphState.controller.model.eventIds;
      expect(visible, hasLength(2));
      await tap(tester, 'graph-analysis');
      final controller = tester
          .state<AnalysisScreenState>(find.byType(AnalysisScreen))
          .controller;
      expect(
        controller.filteredEvents.map((e) => e.id),
        unorderedEquals(visible),
      );
      expect(find.textContaining('2 Dec 2026 12:00'), findsOneWidget);
      expect(find.textContaining('Filters: Sleep'), findsOneWidget);
      final original = controller.filteredEvents.first;
      expect(original.start, at(9, 8));
      await tap(tester, 'sleep-report-${original.id.value}');
      await tester.enterText(key('editor-start-time'), '07:45');
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('editor-save'));
      await tester.pumpAndSettle();
      await tap(tester, 'editor-save');
      final saved = (await store.eventById(original.id))!;
      expect(saved.start.utc, DateTime.utc(2026, 12, 9, 6, 45));
      expect(saved.end, original.end);
      expect(
        controller
            .stats
            .durationByType[sleepType().id]!
            .contributions
            .first
            .hours,
        4.25,
      );
      expect(
        tester
            .widget<SleepClockChart>(find.byType(SleepClockChart))
            .spans
            .first
            .startMinutes,
        465,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(graphState.controller.model.records.first.start, saved.start);
      expect(graphState.controller.model.eventIds, unorderedEquals(visible));
    },
  );
}
