import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';

import 'support.dart';

/// Task 4.3 Windows journey: the wide Log beside recent entries, keyboard
/// activation, Night reveal, wide History selection, a resize that preserves
/// the selection and a changed draft that Back does not discard silently.
///
/// The surface size and the text scale are driven by the test binding. They
/// exercise the same layout and focus code as the operating system, but the
/// record states exactly which settings were simulated.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Test-harness workaround for the Flutter 3.50.3 Windows teardown crash:
  // platform semantics flips true after the tester handle is disposed. The
  // override below and semanticsEnabled:false on each testWidgets call keep the
  // integration binding out of platform accessibility. Widget tests still cover
  // semantics; real Windows Narrator/UIA enablement is not exercised here.
  binding.platformDispatcher.semanticsEnabledTestValue = false;

  // Flutter 3.50.3 Windows teardown flips platform semantics true after the
  // tester-owned handle is disposed, tripping the SemanticsHandle assertion and
  // crashing flutter_windows.dll. Widget tests still cover semantics.
  testWidgets('accessibility, Night and responsive panes work through Windows', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final path = integrationTestDatabasePath(name: 'm4-a11y');
    deleteDatabaseFiles(path);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final offset = now.timeZoneOffset.inMinutes;
    Instant at(DateTime local) {
      return Instant(utc: local.toUtc(), offsetMinutes: offset);
    }

    String stamp(DateTime local) {
      String two(int value) => value.toString().padLeft(2, '0');
      return '${local.year}-${two(local.month)}-${two(local.day)} '
          '${two(local.hour)}:${two(local.minute)}';
    }

    final seed = await SqliteStore.open(path);
    final person = await seed.ensureDefaultPerson();
    await seed.ensureDefaultTypes();
    final opened = (await seed.apply(
      StartEvent(
        operationId: OperationId('op-m4-journey-sleep-start'),
        personId: person.id,
        requestedAt: at(
          DateTime(
            yesterday.year,
            yesterday.month,
            yesterday.day,
            23,
            10,
          ),
        ).utc,
        typeId: const EventTypeId('t-sleep'),
        start: at(
          DateTime(
            yesterday.year,
            yesterday.month,
            yesterday.day,
            23,
            10,
          ),
        ),
      ),
    ) as Committed).event;
    final sleep = (await seed.apply(
      EndEvent(
        operationId: OperationId('op-m4-journey-sleep-end'),
        personId: person.id,
        requestedAt: at(
          DateTime(today.year, today.month, today.day, 7, 10),
        ).utc,
        eventId: opened.id,
        end: at(DateTime(today.year, today.month, today.day, 7, 10)),
        expectedRevision: opened.revisionId,
      ),
    ) as Committed).event;
    await seed.apply(
      StartEvent(
        operationId: OperationId('op-m4-journey-coffee'),
        personId: person.id,
        requestedAt: at(
          DateTime(today.year, today.month, today.day, 16, 5),
        ).utc,
        typeId: const EventTypeId('t-coffee'),
        start: at(DateTime(today.year, today.month, today.day, 16, 5)),
      ),
    );
    await seed.close();

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.text('Recent entries'));
    expect(find.byKey(const Key('log-recent-entries')), findsOneWidget);
    expect(find.text('Me · Coffee'), findsOneWidget);

    // Keyboard only: Tab reaches the tappable person switcher, the Night
    // toggle and the tiles. The loop stops as soon as the first tile holds
    // focus; arrows then stay inside the group and Space activates.
    final sleepTile = find.byKey(const Key('tile-t-sleep'));
    expect(sleepTile, findsOneWidget);
    var tabs = 0;
    while (tabs < 12 &&
        FocusManager.instance.primaryFocus?.debugLabel != 'tiles-0') {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      tabs++;
    }
    expect(tabs, lessThan(12));
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tiles-0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'tiles-1',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await pumpUntilFound(tester, find.textContaining('Coffee saved'));

    // Night hides the clock and elapsed labels; Reveal restores them.
    await tester.tap(find.byKey(const Key('night-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('Night'), findsOneWidget);
    expect(find.textContaining('23:10'), findsNothing);
    expect(find.text('Me'), findsWidgets);
    expect(find.text('Me · Coffee saved'), findsOneWidget);
    await tester.tap(find.byKey(const Key('night-reveal')));
    await tester.pumpAndSettle();
    expect(find.textContaining('23:10'), findsWidgets);

    // Narrow: the recent pane leaves, the person and the tiles stay.
    await tester.binding.setSurfaceSize(const Size(400, 800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('log-recent-entries')), findsNothing);
    expect(find.text('Me'), findsWidgets);
    expect(find.byKey(const Key('tile-t-sleep')), findsOneWidget);

    // Wide History selects into the detail pane; a resize keeps the selection.
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await pumpUntilFound(
      tester,
      find.byKey(Key('history-${sleep.id.value}')),
    );
    await tester.tap(find.byKey(Key('history-${sleep.id.value}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('history-detail')), findsOneWidget);
    expect(find.byKey(const Key('editor-start')), findsNothing);

    await tester.binding.setSurfaceSize(const Size(400, 800));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('history-detail')), findsNothing);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpAndSettle();
    expect(
      find.byKey(Key('history-detail-${sleep.id.value}')),
      findsOneWidget,
    );

    // Narrow, the row opens the full editor; a changed draft survives a
    // resize and Back asks before discarding it.
    await tester.binding.setSurfaceSize(const Size(400, 800));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('history-${sleep.id.value}')));
    await pumpUntilFound(tester, find.byKey(const Key('editor-start')));
    await tester.enterText(
      find.byKey(const Key('editor-start')),
      stamp(DateTime(yesterday.year, yesterday.month, yesterday.day, 23, 0)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('End unchanged'), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('editor-start')))
          .controller!
          .text,
      stamp(DateTime(yesterday.year, yesterday.month, yesterday.day, 23, 0)),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpUntilFound(tester, find.text('Discard changes?'));
    await tester.tap(find.byKey(const Key('discard-keep')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editor-start')), findsOneWidget);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await pumpUntilFound(tester, find.text('Discard changes?'));
    await tester.tap(find.byKey(const Key('discard-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('history-${sleep.id.value}')), findsOneWidget);
    expect(find.byKey(const Key('editor-start')), findsNothing);

    // Enlarged text is simulated through the binding; the Log must reflow.
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }, semanticsEnabled: false);
}
