import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/analysis/wake_chart.dart';
import 'package:circalog/features/graph/graph_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures.dart';
import 'temp_database.dart';

/// Exercise the production app, including its system clock, with a unique synthetic diary and the same expectations on widget and device bindings.
Future<void> checkPhoneAnalysis(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final path = await tempDatabasePath();
  addTearDown(() => removeDatabaseFiles(path));
  final seed = await SqliteStore.open(path);
  final today = DateTime.now();
  Instant at(int daysAgo, int hour, [int minute = 0]) {
    final wall = DateTime(
      today.year,
      today.month,
      today.day - daysAgo,
      hour,
      minute,
    );
    return Instant(
      utc: wall.toUtc(),
      offsetMinutes: wall.timeZoneOffset.inMinutes,
    );
  }

  final EventRecord first;
  final EventRecord second;
  try {
    final person = await seed.ensureDefaultPerson();
    await seed.ensureDefaultTypes();
    Future<EventRecord> save(int daysAgo, {int? wakeMinute}) async {
      final start = at(daysAgo, wakeMinute == null ? 16 : 23);
      return (await seed.apply(
        CreateEvent(
          operationId: OperationId('phone-$daysAgo-$wakeMinute'),
          personId: person.id,
          requestedAt: start.utc,
          typeId: wakeMinute == null ? coffeeType().id : sleepType().id,
          start: start,
          end: wakeMinute == null ? null : at(daysAgo - 1, 7, wakeMinute),
        ),
      ) as Committed).event;
    }

    await save(12, wakeMinute: 45);
    first = await save(4, wakeMinute: 0);
    second = await save(3, wakeMinute: 20);
    await save(2);
  } finally {
    await seed.close();
  }

  Finder key(String name) => find.byKey(Key(name));
  Future<void> tap(Finder target, {bool scroll = false}) async {
    if (scroll) {
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
      await tester.pumpAndSettle();
    }
    expect(target.hitTestable(), findsOneWidget);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  try {
    await tester.pumpWidget(CircalogApp(databasePath: path));
    await tester.pumpAndSettle();
    expect(key('tile-t-sleep'), findsOneWidget);
    await tap(find.text('Graphs').first);
    final graph = tester
        .state<GraphScreenState>(find.byType(GraphScreen))
        .controller;
    expect(tester.getSize(find.byType(GraphScreen)).width, 400);
    expect(
      MediaQuery.textScalerOf(tester.element(key('graph-analysis'))).scale(14),
      28,
    );
    expect(graph.model.eventIds, hasLength(3));
    expect(key('graph-analysis').hitTestable(), findsOneWidget);
    await tap(key('graph-filter'), scroll: true);
    await tap(key('graph-filter-type-t-sleep'), scroll: true);
    await tap(key('graph-filter-close'));
    expect(graph.model.eventIds, unorderedEquals([first.id, second.id]));
    await tap(key('graph-analysis'));
    final analysis = tester
        .state<AnalysisScreenState>(find.byType(AnalysisScreen))
        .controller;
    expect(analysis.filteredEvents.map((e) => e.id), [first.id, second.id]);
    expect(find.textContaining('Filters: Sleep'), findsOneWidget);
    expect(analysis.wakeMode, WakeSeriesMode.daily);
    await tap(key('analysis-view-wake-change'), scroll: true);
    expect(find.textContaining('+20 min local'), findsOneWidget);
    await tap(key('wake-mode-episodes'), scroll: true);
    expect(analysis.wakeMode, WakeSeriesMode.episodes);
    expect(
      analysis.wakeSeries.clearSamples.last.elapsedDelta,
      second.end!.utc.difference(first.end!.utc),
    );
    await tap(key('wake-mode-daily'));
    expect(analysis.wakeMode, WakeSeriesMode.daily);
    final contribution = key('stats-type-t-sleep-entry-${first.id.value}');
    await tester.scrollUntilVisible(
      contribution,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(contribution, scroll: true);
    await tester.ensureVisible(key('editor-start-time'));
    await tester.pumpAndSettle();
    await tester.enterText(key('editor-start-time'), '22:45');
    await tester.pumpAndSettle();
    await tap(key('editor-save'));
    expect(analysis.filteredEvents.first.start.utc, at(4, 22, 45).utc);
    expect(analysis.filteredEvents.first.end, first.end);
    expect(
      analysis
          .stats
          .durationByType[sleepType().id]!
          .contributions
          .first
          .duration,
      first.duration! + const Duration(minutes: 15),
    );
    expect(analysis.stats.clockChange!.meanMinutes, 20);
    await tester.drag(find.byType(ListView).first, const Offset(0, 4000));
    await tester.pumpAndSettle();
    await tap(key('analysis-view-sleep-clock'), scroll: true);
    expect(
      tester
          .widget<SleepClockChart>(find.byType(SleepClockChart))
          .spans
          .first
          .startMinutes,
      1365,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(graph.model.records.first.start.utc, at(4, 22, 45).utc);
    expect(graph.model.records.first.end, first.end);
    expect(graph.model.eventIds, unorderedEquals([first.id, second.id]));
  } finally {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }
  final reopened = await SqliteStore.open(path);
  try {
    final saved = (await reopened.eventById(first.id))!;
    expect(saved.start.utc, at(4, 22, 45).utc);
    expect(saved.end, first.end);
    expect((await reopened.eventById(second.id))!.toJson(), second.toJson());
    expect(await reopened.history(first.personId), hasLength(4));
  } finally {
    await reopened.close();
  }
  final raw = sqlite3.open(path);
  try {
    expect(raw.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
  } finally {
    raw.close();
  }
}
