import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/features/graph/graph_painter.dart';
import 'package:circalog/features/graph/graph_screen.dart';

import 'support.dart';

final class _FixedClock implements Clock {
  _FixedClock(this.instant);

  final Instant instant;

  @override
  Instant now() => instant;
}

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

  testWidgets('DST occurrence choice, boundary labels, Night palette and pan work on device', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = integrationTestDatabasePath(name: 'm5-graph-dst');
    deleteDatabaseFiles(path);
    final store = await SqliteStore.open(path);
    final person = await store.ensureDefaultPerson();
    final types = await store.ensureDefaultTypes();
    final autumn = GraphZone(
      offsetMinutes: 120,
      zoneName: 'Europe/Paris',
      transitions: <ZoneTransition>[
        ZoneTransition(
          utc: DateTime.utc(2026, 10, 25, 1, 0),
          offsetMinutesAfter: 60,
        ),
      ],
    );
    final clock = _FixedClock(
      Instant(
        utc: DateTime.utc(2026, 10, 25, 9, 0),
        offsetMinutes: 60,
        zoneName: 'Europe/Paris',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: types,
            clock: clock,
            zone: autumn,
          ),
        ),
      ),
    );
    await pumpUntilFound(tester, find.byKey(const Key('graph-paint')));
    final lightState = tester.state<GraphScreenState>(
      find.byType(GraphScreen),
    );
    final lightController = lightState.controller;
    lightController.openDraft(
      date: DateTime.utc(2026, 10, 25),
      hour: 2,
      minute: 30,
      typeId: const EventTypeId('t-sleep'),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('draft-start-occurrence-section')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('draft-end-occurrence-section')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('draft-start-occurrence-first')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('draft-start-occurrence-second')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('draft-end-occurrence-first')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('draft-end-occurrence-second')),
      findsOneWidget,
    );
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNull,
    );
    // Editing the other endpoint with Now must not clear the start guard.
    await tester.ensureVisible(find.byKey(const Key('draft-end-time-now')));
    await tester.tap(find.byKey(const Key('draft-end-time-now')));
    await tester.pumpAndSettle();
    expect(lightController.draftStartNeedsOccurrence, isTrue);
    expect(
      find.byKey(const Key('draft-start-occurrence-section')),
      findsOneWidget,
    );
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNull,
    );
    await tester.ensureVisible(
      find.byKey(const Key('draft-start-occurrence-second')),
    );
    await tester.tap(find.byKey(const Key('draft-start-occurrence-second')));
    await tester.pumpAndSettle();
    expect(lightController.draftStartNeedsOccurrence, isFalse);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('draft-save'))).onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const Key('draft-save')));
    await _pumpUntilCondition(
      tester,
      () => lightController.draft == null && lightController.records.length == 1,
    );
    final seeded = await store.history(person.id);
    expect(seeded, hasLength(1));
    expect(seeded.single.start.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(seeded.single.start.offsetMinutes, 60);
    expect(seeded.single.end, isNotNull);
    final savedEnd = seeded.single.end!.utc;

    // Shared editor requires the same explicit occurrence choice.
    lightController.selectEvent(seeded.single.id);
    await tester.pumpAndSettle();
    await _pumpUntilCondition(
      tester,
      () =>
          lightController.editor != null &&
          !lightController.editor!.detailsLoading,
    );
    await tester.enterText(
      find.byKey(const Key('editor-start-time')),
      '02:45',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-occurrence-first')), findsOneWidget);
    expect(find.byKey(const Key('editor-occurrence-second')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('editor-save'))).onPressed,
      isNull,
    );
    await tester.ensureVisible(
      find.byKey(const Key('editor-occurrence-first')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editor-occurrence-first')));
    await tester.pumpAndSettle();
    expect(lightController.editor!.issue, isNull);
    expect(lightController.editor!.start.utc, DateTime.utc(2026, 10, 25, 0, 45));
    expect(lightController.editor!.start.offsetMinutes, 120);
    await tester.tap(find.byKey(const Key('editor-save')));
    await _pumpUntilCondition(
      tester,
      () =>
          lightController.editor != null &&
          !lightController.editor!.saving &&
          lightController.editor!.current.start.utc ==
              DateTime.utc(2026, 10, 25, 0, 45),
    );
    final edited = await store.eventById(seeded.single.id);
    expect(edited!.start.utc, DateTime.utc(2026, 10, 25, 0, 45));
    expect(edited.start.offsetMinutes, 120);
    expect(edited.end!.utc, savedEnd);

    // Boundary labels come from the active window row, not a fixed 24:00.
    GraphPainter currentPainter() {
      final paint = tester.widget<CustomPaint>(
        find.byKey(const Key('graph-paint')),
      );
      return paint.painter! as GraphPainter;
    }

    expect(
      graphAxisTicks(currentPainter().geometry.model.rows.first).last.label,
      '12:00',
    );
    await tester.tap(find.byKey(const Key('graph-boundary-midnight')));
    await tester.pumpAndSettle();
    expect(
      graphAxisTicks(currentPainter().geometry.model.rows.first).last.label,
      '00:00',
    );
    await tester.tap(find.byKey(const Key('graph-boundary-custom')));
    await pumpUntilFound(tester, find.byKey(const Key('graph-custom-hour')));
    await tester.enterText(find.byKey(const Key('graph-custom-hour')), '21');
    await tester.enterText(find.byKey(const Key('graph-custom-minute')), '30');
    await tester.tap(find.byKey(const Key('graph-custom-apply')));
    await tester.pumpAndSettle();
    final customAxis = graphAxisTicks(
      currentPainter().geometry.model.rows.first,
    );
    expect(customAxis.first.label, '21:30');
    expect(customAxis.last.label, '21:30');
    await tester.tap(find.byKey(const Key('graph-boundary-noon')));
    await tester.pumpAndSettle();

    // Night palette is readable against the ink surface.
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(night: true),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: types,
            clock: clock,
            zone: autumn,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final nightState = tester.state<GraphScreenState>(
      find.byType(GraphScreen),
    );
    final nightController = nightState.controller;
    final nightPainter = currentPainter();
    expect(nightPainter.palette.night, isTrue);
    expect(nightPainter.palette.cutFill, nightPainter.palette.background);
    final contrast =
        (nightPainter.palette.text.computeLuminance() + 0.05) /
        (nightPainter.palette.background.computeLuminance() + 0.05);
    expect(contrast, greaterThanOrEqualTo(4.5));

    // Multi-step drag pan accumulates on the device binding.
    nightController.zoomIn();
    await tester.pumpAndSettle();
    final paintSize = tester.getSize(find.byKey(const Key('graph-paint')));
    final geometry = nightController.geometryFor(paintSize);
    final span = geometry.plotRect.width * (nightController.zoom - 1);
    expect(span, greaterThan(0));
    final origin = tester.getTopLeft(find.byKey(const Key('graph-paint')));
    final gesture = await tester.startGesture(
      origin + geometry.plotRect.center,
    );
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    var afterFirst = nightController.pan;
    if (afterFirst == 0) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump();
      afterFirst = nightController.pan;
    }
    expect(afterFirst, greaterThan(0));
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    final afterSecond = nightController.pan;
    await gesture.up();
    await tester.pumpAndSettle();
    expect(afterSecond - afterFirst, closeTo(20 / span, 0.03));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await store.close();
    deleteDatabaseFiles(path);
  }, semanticsEnabled: false);

  testWidgets('wide editor switching events preserves gaps, tags, links and answers on device', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = integrationTestDatabasePath(name: 'm5-graph-switch');
    deleteDatabaseFiles(path);
    final store = await SqliteStore.open(path);
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final question = Question(
      id: const QuestionId('q-device-switch'),
      prompt: 'How was it?',
      kind: QuestionKind.text,
      askTiming: AskTiming.onEdit,
    );
    await store.saveQuestion(question);
    Instant atLocal(int y, int m, int d, int h, int min) => Instant(
      utc: DateTime.utc(y, m, d, h, min).subtract(const Duration(minutes: 60)),
      offsetMinutes: 60,
    );
    Future<EventRecord> seedEvent({
      required String prefix,
      required Instant start,
      required Instant end,
      required String tag,
      required String linkLabel,
      required String linkUrl,
      required String answer,
      required bool withGap,
    }) async {
      var event = (await store.apply(
        CreateEvent(
          operationId: OperationId('op-device-$prefix-create'),
          personId: person.id,
          requestedAt: end.utc,
          typeId: const EventTypeId('t-sleep'),
          start: start,
          end: end,
        ),
      ) as Committed).event;
      event = (await store.apply(
        SetEventTags(
          operationId: OperationId('op-device-$prefix-tags'),
          personId: person.id,
          requestedAt: end.utc,
          eventId: event.id,
          tagNames: <String>[tag],
          expectedRevision: event.revisionId,
        ),
      ) as Committed).event;
      event = (await store.apply(
        SetEventLinks(
          operationId: OperationId('op-device-$prefix-links'),
          personId: person.id,
          requestedAt: end.utc,
          eventId: event.id,
          links: <EventLinkDraft>[
            EventLinkDraft(label: linkLabel, url: linkUrl),
          ],
          expectedRevision: event.revisionId,
        ),
      ) as Committed).event;
      // Answering advances the event revision like any child-detail change, so
      // the following dated-gap seed must use the returned head.
      event = (await store.apply(
        AnswerQuestion(
          operationId: OperationId('op-device-$prefix-answer'),
          personId: person.id,
          requestedAt: end.utc,
          eventId: event.id,
          questionId: question.id,
          value: answer,
        ),
      ) as Committed).event;
      if (withGap) {
        event = (await store.apply(
          AddInterruption.known(
            operationId: OperationId('op-device-$prefix-gap'),
            personId: person.id,
            requestedAt: end.utc,
            eventId: event.id,
            start: atLocal(2026, 12, 11, 1, 0),
            end: atLocal(2026, 12, 11, 1, 20),
            expectedRevision: event.revisionId,
          ),
        ) as Committed).event;
      }
      return event;
    }

    final eventA = await seedEvent(
      prefix: 'a',
      start: atLocal(2026, 12, 11, 23, 10),
      end: atLocal(2026, 12, 12, 7, 10),
      tag: 'Alpha',
      linkLabel: 'Alpha link',
      linkUrl: 'https://example.test/alpha',
      answer: 'first',
      withGap: false,
    );
    final eventB = await seedEvent(
      prefix: 'b',
      start: atLocal(2026, 12, 10, 22, 30),
      end: atLocal(2026, 12, 11, 6, 30),
      tag: 'Beta',
      linkLabel: 'Beta link',
      linkUrl: 'https://example.test/beta',
      answer: 'second',
      withGap: true,
    );
    final clock = _FixedClock(atLocal(2026, 12, 12, 8, 0));
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: await store.types(),
            clock: clock,
          ),
        ),
      ),
    );
    await pumpUntilFound(tester, find.byKey(const Key('graph-paint')));
    final state = tester.state<GraphScreenState>(find.byType(GraphScreen));
    final controller = state.controller;

    controller.selectEvent(eventA.id);
    await tester.pumpAndSettle();
    await _pumpUntilCondition(
      tester,
      () => controller.editor != null && !controller.editor!.detailsLoading,
    );
    expect(
      controller.editor!.selectedTags.map((tag) => tag.name),
      <String>['Alpha'],
    );

    controller.selectEvent(eventB.id);
    await tester.pumpAndSettle();
    await _pumpUntilCondition(
      tester,
      () => controller.editor != null && !controller.editor!.detailsLoading,
    );
    expect(controller.editor!.interruptions, hasLength(1));
    expect(
      controller.editor!.selectedTags.map((tag) => tag.name),
      <String>['Beta'],
    );
    expect(
      controller.editor!.links.map((link) => link.label),
      <String>['Beta link'],
    );
    expect(controller.editor!.answers[question.id], 'second');
    await tester.tap(find.byKey(const Key('graph-nudge-minus')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editor-save')));
    await _pumpUntilCondition(
      tester,
      () =>
          controller.editor != null &&
          !controller.editor!.saving &&
          controller.editor!.current.start.local.minute == 25 &&
          controller.model.recordFor(eventB.id)?.start.local.minute == 25,
    );
    final storedB = await store.eventById(eventB.id);
    expect(storedB!.start.local.hour, 22);
    expect(storedB.start.local.minute, 25);
    expect(storedB.end!.utc, eventB.end!.utc);
    final detailsB = await store.detailsFor(storedB);
    expect(detailsB.tags.map((tag) => tag.name), <String>['Beta']);
    expect(detailsB.links.map((link) => link.label), <String>['Beta link']);
    expect(detailsB.answers[question.id], 'second');
    final gaps = await store.interruptionsFor(eventB.id);
    expect(gaps, hasLength(1));
    expect(gaps.single.start!.utc, atLocal(2026, 12, 11, 1, 0).utc);

    controller.selectEvent(eventA.id);
    await tester.pumpAndSettle();
    await _pumpUntilCondition(
      tester,
      () => controller.editor != null && !controller.editor!.detailsLoading,
    );
    expect(
      controller.editor!.selectedTags.map((tag) => tag.name),
      <String>['Alpha'],
    );
    expect(
      controller.editor!.links.map((link) => link.label),
      <String>['Alpha link'],
    );
    expect(controller.editor!.answers[question.id], 'first');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await store.close();
    deleteDatabaseFiles(path);
  }, semanticsEnabled: false);
}
