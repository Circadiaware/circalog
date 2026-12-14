import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';

import 'support.dart';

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
  testWidgets('second process ends the open sleep and corrects its start', (
    tester,
  ) async {
    final path = integrationTestDatabasePath();

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.byKey(const Key('tile-t-sleep')));

    final endSleep = find.text('End sleep');
    final endedNow = endSleep.evaluate().isNotEmpty;
    DateTime? endBeforeCorrection;

    if (endedNow) {
      expect(find.textContaining('since '), findsOneWidget);
      await tester.tap(find.byKey(const Key('tile-t-sleep')));
      await pumpUntilFound(tester, find.textContaining('Sleep ended'));
      expect(find.text('Start sleep'), findsOneWidget);
      expect(find.textContaining('Closed '), findsOneWidget);
      expect(find.text('Me'), findsWidgets);
      endBeforeCorrection = await _sleepEnd(path);

      // Correct only the start through History; the end must stay fixed.
      await tester.tap(find.text('History').first);
      await pumpUntilFound(tester, find.text('Me · Sleep'));
      await tester.tap(find.text('Me · Sleep').first);
      await tester.pumpAndSettle();
      // Wide History selects the row and shows its detail pane; narrow History
      // opens the full editor directly. Both routes end in the shared editor.
      if (find.byKey(const Key('editor-start')).evaluate().isEmpty) {
        await tester.tap(find.byKey(const Key('history-detail-edit')));
      }
      await pumpUntilFound(tester, find.text('Edit entry'));

      final now = DateTime.now();
      final yesterday = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(const Duration(days: 1));
      final draft =
          '${_four(yesterday.year)}-${_two(yesterday.month)}-'
          '${_two(yesterday.day)} 23:00';
      await tester.enterText(find.byKey(const Key('editor-start')), draft);
      await tester.pump();
      expect(find.textContaining('End unchanged'), findsOneWidget);
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntilGone(tester, find.byKey(const Key('editor-start')));
      await pumpUntilFound(tester, find.textContaining('23:00'));
    } else {
      // A second run of this process finds no open sleep and must not invent
      // one; the closed entry remains visible as Closed.
      expect(find.text('Start sleep'), findsOneWidget);
      expect(find.text('End sleep'), findsNothing);
      expect(find.textContaining('Closed '), findsOneWidget);
    }

    final verification = await SqliteStore.open(path);
    final person = await verification.ensureDefaultPerson();
    final events = await verification.history(person.id);
    final sleeps = events
        .where((event) => event.typeId.value == 't-sleep')
        .toList();
    final openSleeps = sleeps.where((event) => event.end == null);
    final closedSleeps = sleeps.where((event) => event.end != null).toList();
    expect(openSleeps, isEmpty);
    expect(closedSleeps, hasLength(1));
    if (endBeforeCorrection != null) {
      expect(closedSleeps.single.end!.utc, endBeforeCorrection);
      expect(closedSleeps.single.start.local.hour, 23);
      expect(closedSleeps.single.start.local.minute, 0);
    }
    await verification.close();

    final raw = sqlite3.open(path);
    final integrity = raw.select('PRAGMA integrity_check');
    expect(integrity.first.values.first, 'ok');
    final foreignKeys = raw.select('PRAGMA foreign_key_check');
    expect(foreignKeys, isEmpty);
    raw.close();
  }, semanticsEnabled: false);
}

Future<DateTime> _sleepEnd(String path) async {
  final store = await SqliteStore.open(path);
  final person = await store.ensureDefaultPerson();
  final events = await store.history(person.id);
  final sleep = events.singleWhere(
    (event) => event.typeId.value == 't-sleep' && event.end != null,
  );
  final end = sleep.end!.utc;
  await store.close();
  return end;
}

String _two(int value) => value.toString().padLeft(2, '0');

String _four(int value) => value.toString().padLeft(4, '0');
