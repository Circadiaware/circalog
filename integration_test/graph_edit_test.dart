import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/graph/graph_screen.dart';

import 'support.dart';

/// Task 5.3/5.5 journey: edit the plotted 23:10 sleep to 23:00 by selecting
/// the bar, pressing Start minus 5 minutes twice and Save, then verify the
/// fixed end, History and the durable store. It uses a dedicated test
/// database and never opens the real diary.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Test-harness workaround for the Flutter 3.50.3 Windows teardown crash:
  // platform semantics flips true after the tester handle is disposed. The
  // override below and semanticsEnabled:false on each testWidgets call keep the
  // integration binding out of platform accessibility. Widget tests still cover
  // semantics; real Windows Narrator/UIA enablement is not exercised here.
  binding.platformDispatcher.semanticsEnabledTestValue = false;

  testWidgets('select, nudge twice and save the plotted sleep with its end fixed', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final path = integrationTestDatabasePath(name: 'm5-graph');
    deleteDatabaseFiles(path);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final offset = now.timeZoneOffset.inMinutes;
    Instant at(DateTime local) {
      return Instant(utc: local.toUtc(), offsetMinutes: offset);
    }

    final seed = await SqliteStore.open(path);
    final person = await seed.ensureDefaultPerson();
    await seed.ensureDefaultTypes();
    final opened = (await seed.apply(
      StartEvent(
        operationId: OperationId('op-m5-graph-edit-start'),
        personId: person.id,
        requestedAt: at(
          DateTime(yesterday.year, yesterday.month, yesterday.day, 23, 10),
        ).utc,
        typeId: const EventTypeId('t-sleep'),
        start: at(
          DateTime(yesterday.year, yesterday.month, yesterday.day, 23, 10),
        ),
      ),
    ) as Committed).event;
    final sleep = (await seed.apply(
      EndEvent(
        operationId: OperationId('op-m5-graph-edit-end'),
        personId: person.id,
        requestedAt: at(
          DateTime(today.year, today.month, today.day, 7, 10),
        ).utc,
        eventId: opened.id,
        end: at(DateTime(today.year, today.month, today.day, 7, 10)),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    final endBefore = sleep.end!.utc;
    await seed.close();

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.byKey(const Key('tile-t-sleep')));

    await tester.tap(find.text('Graphs').first);
    await pumpUntilFound(tester, find.byKey(const Key('graph-paint')));
    final state = tester.state<GraphScreenState>(find.byType(GraphScreen));
    final controller = state.controller;
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = controller.geometryFor(paintSize);
    final rect = geometry.rects[sleep.id];
    expect(rect, isNotNull);
    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));

    // Action 1: select the visible bar.
    await tester.tapAt(origin + rect!.center);
    await pumpUntilFound(tester, find.byKey(const Key('graph-nudge-minus')));
    expect(find.byKey(const Key('editor-start')), findsOneWidget);
    expect(controller.actionLog, <String>['select']);

    // Narrow layout opens the full editor with a neighbouring-days preview and
    // keeps the draft; crossing back restores the plot/editor pairing.
    await tester.binding.setSurfaceSize(const Size(400, 800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('graph-neighbour-preview')), findsOneWidget);
    expect(find.byKey(const Key('editor-start')), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('graph-paint')), findsOneWidget);
    expect(find.byKey(const Key('graph-editor-pane')), findsOneWidget);

    // Actions 2 and 3: Start minus 5 minutes twice.
    await tester.tap(find.byKey(const Key('graph-nudge-minus')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('graph-nudge-minus')));
    await pumpUntilFound(tester, find.textContaining('23:00'));
    expect(find.textContaining('End unchanged'), findsWidgets);
    expect(controller.editor!.end!.utc, endBefore);

    // Action 4: Save.
    await tester.tap(find.byKey(const Key('editor-save')));
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
      final editor = controller.editor;
      if (controller.actionLog.length == 4 &&
          editor != null &&
          !editor.saving &&
          controller.selectedRecord?.start.local.hour == 23 &&
          controller.selectedRecord?.start.local.minute == 0) {
        break;
      }
    }
    expect(controller.actionLog, <String>[
      'select',
      'nudge -5',
      'nudge -5',
      'save',
    ]);
    expect(controller.editor!.start.local.hour, 23);
    expect(controller.editor!.start.local.minute, 0);
    expect(controller.editor!.end!.utc, endBefore);

    // Durable verification through the same store the app used.
    final verified = await SqliteStore.open(path);
    final events = await verified.history(person.id);
    final corrected = events.singleWhere((event) => event.id == sleep.id);
    expect(corrected.start.local.hour, 23);
    expect(corrected.start.local.minute, 0);
    expect(corrected.end!.utc, endBefore);
    expect(corrected.end!.local.hour, 7);
    expect(corrected.end!.local.minute, 10);
    await verified.close();

    // History refreshes from the committed correction.
    await tester.tap(find.text('History').first);
    await pumpUntilFound(tester, find.textContaining('23:00'));
    expect(find.textContaining('07:10'), findsWidgets);
    expect(find.textContaining('8 h 10'), findsWidgets);

    // Graphs boundary checks: noon by default, midnight, custom 21:30 and back.
    await tester.tap(find.text('Graphs').first);
    await pumpUntilFound(tester, find.byKey(const Key('graph-paint')));
    final boundaryState = tester.state<GraphScreenState>(
      find.byType(GraphScreen),
    );
    final boundaryController = boundaryState.controller;
    expect(boundaryController.boundaryMode, GraphWindowMode.noon);
    expect(
      boundaryController.zone.localAt(boundaryController.window.rowStartUtc(0)).hour,
      12,
    );
    await tester.tap(find.byKey(const Key('graph-boundary-midnight')));
    await tester.pumpAndSettle();
    expect(boundaryController.boundaryMode, GraphWindowMode.midnight);
    expect(
      boundaryController.zone.localAt(boundaryController.window.rowStartUtc(0)).hour,
      0,
    );
    await tester.tap(find.byKey(const Key('graph-boundary-custom')));
    await pumpUntilFound(tester, find.byKey(const Key('graph-custom-hour')));
    await tester.enterText(find.byKey(const Key('graph-custom-hour')), '21');
    await tester.enterText(find.byKey(const Key('graph-custom-minute')), '30');
    await tester.tap(find.byKey(const Key('graph-custom-apply')));
    await tester.pumpAndSettle();
    expect(boundaryController.boundaryMode, GraphWindowMode.custom);
    expect(boundaryController.boundaryHour, 21);
    expect(boundaryController.boundaryMinute, 30);
    final customStart = boundaryController.zone.localAt(
      boundaryController.window.rowStartUtc(0),
    );
    expect(customStart.hour, 21);
    expect(customStart.minute, 30);
    await tester.tap(find.byKey(const Key('graph-boundary-noon')));
    await tester.pumpAndSettle();
    expect(boundaryController.boundaryMode, GraphWindowMode.noon);
    expect(
      boundaryController.zone.localAt(boundaryController.window.rowStartUtc(0)).hour,
      12,
    );

    // Select the corrected bar, then verify enlarged text simulation at the
    // narrow full editor and wide plot/editor pair without overflow.
    final correctedGeometry = boundaryController.geometryFor(
      tester.getSize(find.byKey(const Key('graph-paint'))),
    );
    final correctedRect = correctedGeometry.rects[sleep.id];
    expect(correctedRect, isNotNull);
    final correctedOrigin = tester.getTopLeft(
      find.byKey(const Key('graph-paint')),
    );
    await tester.tapAt(correctedOrigin + correctedRect!.center);
    await pumpUntilFound(tester, find.byKey(const Key('graph-nudge-minus')));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    await tester.binding.setSurfaceSize(const Size(400, 800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('graph-neighbour-preview')), findsOneWidget);
    expect(find.byKey(const Key('editor-start')), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('graph-paint')), findsOneWidget);
    expect(find.byKey(const Key('graph-editor-pane')), findsOneWidget);
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();

    final raw = sqlite3.open(path);
    expect(raw.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
    raw.close();

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    deleteDatabaseFiles(path);
  }, semanticsEnabled: false);
}
