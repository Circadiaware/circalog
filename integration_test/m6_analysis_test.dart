import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/analysis_controller.dart';
import 'package:circalog/features/analysis/analysis_screen.dart';
import 'package:circalog/features/editor/event_editor.dart';

import '../test/support/fixtures.dart';
import '../test/support/phone_analysis.dart';
import '../test/support/wake_fixtures.dart';
import 'support.dart';

Future<void> _pumpUntilCondition(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 30),
  String Function()? describe,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (condition()) {
      return;
    }
  }
  fail(
    'Timed out waiting for condition${describe == null ? '' : ': ${describe()}'}',
  );
}

Future<String> _eventSnapshot(SqliteStore store) async {
  final events = await store.history(mePerson().id, includeDeleted: true);
  return jsonEncode(<Object?>[
    for (final event in events) event.toJson(),
  ]);
}

/// Task 6.3/6.4 journey: named fixture wake week, open and disputed
/// exclusions, unit labels, contribution route, one-action Daily/Episodes
/// switch, light sessions and portrait scale 2.0 checks on Windows and
/// Android. All data uses a dedicated temporary database.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Test-harness workaround for the Flutter 3.50.3 Windows teardown crash:
  // platform semantics flips true after the tester handle is disposed. The
  // override below and semanticsEnabled:false on each testWidgets call keep the
  // integration binding out of platform accessibility. Widget tests still cover
  // semantics; real Windows Narrator/UIA enablement is not exercised here.
  binding.platformDispatcher.semanticsEnabledTestValue = false;

  testWidgets(
    'populated phone Graphs at 2x: filter, inspect wakes, correct start and reopen',
    checkPhoneAnalysis,
    semanticsEnabled: false,
  );

  testWidgets('named wake views, units, exclusions and switch work through the Analysis screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final path = integrationTestDatabasePath(name: 'm6-analysis');
    deleteDatabaseFiles(path);
    final store = await SqliteStore.open(path);
    await store.createPerson(mePerson());
    await store.ensureDefaultTypes();
    await store.createEventType(lightTherapyType());

    final fixtures = wakeWeekEvents();
    final committed = <EventRecord>[];
    for (final fixture in fixtures) {
      final event = (await store.apply(
        CreateEvent(
          operationId: OperationId('op-m6-${fixture.id.value}'),
          personId: mePerson().id,
          requestedAt: fixture.start.utc,
          typeId: fixture.typeId,
          start: fixture.start,
          end: fixture.end,
        ),
      ) as Committed).event;
      committed.add(event);
    }
    final wedLate = committed[3];
    final openFixture = openSleep(
      atUtc(2026, 12, 12, 23, 0, 60, 'Europe/Paris'),
    );
    final open = (await store.apply(
      StartEvent(
        operationId: const OperationId('op-m6-open-sleep'),
        personId: mePerson().id,
        requestedAt: openFixture.start.utc,
        typeId: sleepType().id,
        start: openFixture.start,
      ),
    ) as Committed).event;
    final disputed = (await store.apply(
      CreateEvent(
        operationId: const OperationId('op-m6-disputed-night'),
        personId: mePerson().id,
        requestedAt: atUtc(2026, 12, 13, 23, 0, 60, 'Europe/Paris').utc,
        typeId: sleepType().id,
        start: atUtc(2026, 12, 13, 23, 0, 60, 'Europe/Paris'),
        end: atUtc(2026, 12, 14, 7, 0, 60, 'Europe/Paris'),
      ),
    ) as Committed).event;
    // Divergent sibling revision for the disputed night, stored in the existing
    // revisions table; no schema change.
    final rawSeed = sqlite3.open(path);
    rawSeed.execute(
      'INSERT INTO event_revisions '
      '(revision_id, event_id, parent_revision_id, snapshot_json, '
      'created_at_utc) VALUES (?, ?, ?, ?, ?)',
      <Object?>[
        'r-m6-rival-${disputed.id.value}',
        disputed.id.value,
        disputed.parentRevisionId?.value,
        jsonEncode(disputed.toJson()),
        disputed.modifiedAtUtc.toIso8601String(),
      ],
    );
    rawSeed.close();
    final light = <EventRecord>[];
    for (final entry in <({String id, int startHour, int startMinute, int endHour, int endMinute})>[
      (
        id: 'morning',
        startHour: 7,
        startMinute: 0,
        endHour: 7,
        endMinute: 45,
      ),
      (
        id: 'evening',
        startHour: 17,
        startMinute: 30,
        endHour: 18,
        endMinute: 0,
      ),
    ]) {
      final start = atUtc(
        2026,
        12,
        14,
        entry.startHour,
        entry.startMinute,
        60,
        'Europe/Paris',
      );
      final end = atUtc(
        2026,
        12,
        14,
        entry.endHour,
        entry.endMinute,
        60,
        'Europe/Paris',
      );
      final event = (await store.apply(
        CreateEvent(
          operationId: OperationId('op-m6-light-${entry.id}'),
          personId: mePerson().id,
          requestedAt: start.utc,
          typeId: lightTherapyType().id,
          start: start,
          end: end,
        ),
      ) as Committed).event;
      light.add(event);
    }

    final storedBefore = await _eventSnapshot(store);
    final types = await store.types();
    final clock = fakeClockAt(atUtc(2026, 12, 15, 9, 0, 60, 'Europe/Paris'));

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
    await pumpUntilFound(tester, find.byType(AnalysisScreen));
    await _pumpUntilCondition(
      tester,
      () => tester
          .state<AnalysisScreenState>(find.byType(AnalysisScreen))
          .controller
          .filteredEvents
          .isNotEmpty,
      describe: () => 'analysis load',
    );
    await tester.pumpAndSettle();
    final state = tester.state<AnalysisScreenState>(find.byType(AnalysisScreen));
    final controller = state.controller;
    expect(controller.wakeMode, WakeSeriesMode.daily);
    expect(find.textContaining('Europe/Paris'), findsWidgets);
    expect(find.byKey(const Key('sleep-clock-paint')), findsOneWidget);
    expect(find.byKey(Key('sleep-clock-open-${open.id.value}')), findsOneWidget);

    await tester.tap(find.byKey(const Key('analysis-view-wake-change')));
    await tester.pumpAndSettle();
    expect(controller.view, AnalysisView.wakeChange);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('wake-mode-daily'))).selected,
      isTrue,
    );
    expect(
      find.byKey(const Key('wake-gap-ambiguous-2026-12-09')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('wake-gap-missing-2026-12-10')),
      findsOneWidget,
    );
    expect(find.textContaining('05:00'), findsWidgets);
    expect(find.textContaining('09:00'), findsWidgets);
    expect(find.textContaining('+20 min local'), findsOneWidget);

    final lateChoice = find.byKey(Key('wake-choice-${wedLate.id.value}'));
    await tester.ensureVisible(lateChoice);
    await tester.pumpAndSettle();
    await tester.tap(lateChoice);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('wake-gap-ambiguous-2026-12-09')),
      findsNothing,
    );
    expect(find.textContaining('+90 min local'), findsOneWidget);
    expect(await _eventSnapshot(store), storedBefore);

    await tester.ensureVisible(find.byKey(const Key('wake-mode-episodes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wake-mode-episodes')));
    await tester.pumpAndSettle();
    expect(controller.wakeMode, WakeSeriesMode.episodes);
    expect(controller.view, AnalysisView.wakeChange);
    expect(find.textContaining('05:00'), findsWidgets);
    expect(find.textContaining('09:00'), findsWidgets);
    expect(find.textContaining(RegExp(r'\b[Nn]ap')), findsNothing);
    await tester.tap(find.byKey(const Key('wake-mode-daily')));
    await tester.pumpAndSettle();
    expect(controller.wakeMode, WakeSeriesMode.daily);
    expect(await _eventSnapshot(store), storedBefore);

    expect(find.text('Hours'), findsWidgets);
    expect(find.text('Clock change'), findsWidgets);
    final excludedOpen = find.byKey(Key('stats-excluded-${open.id.value}'));
    await tester.ensureVisible(excludedOpen);
    await tester.pumpAndSettle();
    expect(excludedOpen, findsOneWidget);
    expect(
      find.text('Open interval — not counted as complete'),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('stats-excluded-${disputed.id.value}')),
      findsOneWidget,
    );
    expect(
      find.text('Disputed night — excluded from settled totals'),
      findsOneWidget,
    );

    final contribution = find.byKey(
      Key('stats-type-t-sleep-entry-${committed[1].id.value}'),
    );
    await tester.ensureVisible(contribution);
    await tester.pumpAndSettle();
    await tester.tap(contribution);
    await tester.pumpAndSettle();
    expect(find.byType(EventEditor), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    // Return to the top of the scrollable screen so the view selector is built
    // again after visiting the stats contributions.
    await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
    await tester.pumpAndSettle();

    final lightChip = find.byKey(const Key('analysis-view-light-sessions'));
    await tester.ensureVisible(lightChip);
    await tester.pumpAndSettle();
    await tester.tap(lightChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('light-chart-paint')), findsOneWidget);
    expect(find.text('Start time'), findsOneWidget);
    expect(find.byKey(const Key('light-reading-empty')), findsOneWidget);
    expect(find.textContaining('lx'), findsNothing);
    expect(
      find.byKey(Key('light-session-${light.first.id.value}')),
      findsOneWidget,
    );
    expect(await _eventSnapshot(store), storedBefore);

    await tester.binding.setSurfaceSize(const Size(400, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final key in <String>[
      'analysis-view-sleep-clock',
      'analysis-view-wake-change',
      'analysis-view-duration-trend',
      'analysis-view-light-sessions',
    ]) {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
    await store.close();
    final raw = sqlite3.open(path);
    expect(raw.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
    raw.close();
    deleteDatabaseFiles(path);
  }, semanticsEnabled: false);

  testWidgets('real app opens Analysis from Graphs and shows empty states and unit labels on device', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final path = integrationTestDatabasePath(name: 'm6-analysis-app');
    deleteDatabaseFiles(path);
    final seed = await SqliteStore.open(path);
    await seed.ensureDefaultPerson();
    await seed.ensureDefaultTypes();
    await seed.close();

    await tester.pumpWidget(
      CircalogApp(key: const ValueKey('m6-app'), databasePath: path),
    );
    await pumpUntilFound(tester, find.byKey(const Key('tile-t-sleep')));
    await tester.tap(find.text('Graphs').first);
    await pumpUntilFound(tester, find.byKey(const Key('graph-paint')));
    final analysisButton = find.byKey(const Key('graph-analysis'));
    await tester.pumpAndSettle();
    expect(analysisButton.hitTestable(), findsOneWidget);
    await tester.tap(analysisButton);
    await pumpUntilFound(tester, find.byType(AnalysisScreen));
    await _pumpUntilCondition(
      tester,
      () =>
          find.byType(AnalysisScreen).evaluate().isNotEmpty &&
          tester
                  .state<AnalysisScreenState>(find.byType(AnalysisScreen))
                  .controller
                  .loading ==
              false,
      describe: () => 'analysis load in app',
    );
    await tester.pumpAndSettle();

    expect(find.text('Hours'), findsWidgets);
    expect(find.text('Clock change'), findsWidgets);
    expect(find.byKey(const Key('sleep-clock-empty')), findsOneWidget);
    expect(find.byKey(const Key('stats-no-exclusions')), findsOneWidget);

    await tester.tap(find.byKey(const Key('analysis-view-wake-change')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wake-empty')), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('wake-mode-daily'))).selected,
      isTrue,
    );
    await tester.tap(find.byKey(const Key('analysis-view-duration-trend')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('duration-empty')), findsOneWidget);
    await tester.tap(find.byKey(const Key('analysis-view-light-sessions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('light-empty')), findsOneWidget);
    expect(find.byKey(const Key('light-reading-empty')), findsOneWidget);
    expect(find.textContaining('lx'), findsNothing);

    await tester.binding.setSurfaceSize(const Size(400, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('analysis-view-wake-change')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
    final raw = sqlite3.open(path);
    expect(raw.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
    raw.close();
    deleteDatabaseFiles(path);
  }, semanticsEnabled: false);
}
