import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';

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
  testWidgets('profiles stay isolated and the selection survives reopen', (
    tester,
  ) async {
    final path = integrationTestDatabasePath(name: 'm2-profiles');
    deleteDatabaseFiles(path);

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.text('Start sleep'));

    await _openPeople(tester);
    await _addPerson(tester, 'Inez');
    await _addPerson(tester, 'Leo');
    await tester.tap(find.text('Leo'));
    await pumpUntilGone(tester, find.text('People'));
    await pumpUntilFound(tester, find.text('Leo'));

    final peopleStore = await SqliteStore.open(path);
    final people = await peopleStore.people();
    final inez = people.firstWhere((person) => person.displayName == 'Inez');
    final leo = people.firstWhere((person) => person.displayName == 'Leo');
    await peopleStore.close();

    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep saved'));
    expect(find.text('End sleep'), findsOneWidget);

    await tester.tap(find.text('History').first);
    await pumpUntilFound(tester, find.text('Leo · Sleep'));
    expect(find.text('Inez · Sleep'), findsNothing);
    await tester.tap(find.text('Log').first);
    await pumpUntilFound(tester, find.text('End sleep'));

    await _switchPerson(tester, inez.id);
    await pumpUntilFound(tester, find.text('Start sleep'));
    expect(find.text('End sleep'), findsNothing);
    await tester.tap(find.text('History').first);
    await pumpUntilFound(tester, find.text('No entries yet.'));
    expect(find.text('Leo · Sleep'), findsNothing);
    await tester.tap(find.text('Log').first);
    await pumpUntilFound(tester, find.text('Start sleep'));

    await _switchPerson(tester, leo.id);
    await pumpUntilFound(tester, find.text('End sleep'));
    await tester.tap(find.text('History').first);
    await pumpUntilFound(tester, find.text('Leo · Sleep'));
    expect(find.text('Inez · Sleep'), findsNothing);
    await tester.tap(find.text('Log').first);
    await pumpUntilFound(tester, find.text('End sleep'));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.text('End sleep'));
    expect(find.text('Leo'), findsWidgets);
    await _switchPerson(tester, inez.id);
    await pumpUntilFound(tester, find.text('Start sleep'));
    expect(find.text('End sleep'), findsNothing);
    await _switchPerson(tester, leo.id);
    await pumpUntilFound(tester, find.text('End sleep'));

    final check = await SqliteStore.open(path);
    expect(await check.history(inez.id), isEmpty);
    final leoEvents = await check.history(leo.id);
    expect(leoEvents, hasLength(1));
    expect(leoEvents.single.end, isNull);
    expect(check.settings.selectedPerson, leo.id);
    await check.close();

    final raw = sqlite3.open(path);
    expect(raw.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
    raw.close();

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    deleteDatabaseFiles(path);
  }, semanticsEnabled: false);

  // Same Flutter 3.50.3 Windows teardown workaround as above.
  testWidgets('questions, Undo and Delete work through the Windows UI', (
    tester,
  ) async {
    final path = integrationTestDatabasePath(name: 'm2-entries');
    deleteDatabaseFiles(path);

    final setup = await SqliteStore.open(path);
    await setup.ensureDefaultPerson();
    await setup.ensureDefaultTypes();
    await setup.saveQuestion(
      Question(
        id: const QuestionId('q-m2-text'),
        prompt: 'Who joined?',
        kind: QuestionKind.text,
        askTiming: AskTiming.afterStart,
        required: true,
      ),
    );
    await setup.close();

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.text('Start sleep'));

    await tester.tap(find.byKey(const Key('tile-t-coffee')));
    await pumpUntilFound(tester, find.textContaining('Coffee saved'));
    await pumpUntilFound(tester, find.byKey(const Key('question-prompt')));

    final savedDuringPrompt = await SqliteStore.open(path);
    final person = await savedDuringPrompt.ensureDefaultPerson();
    final events = await savedDuringPrompt.history(person.id);
    final coffee = events.singleWhere(
      (event) => event.typeId.value == 't-coffee',
    );
    expect(events, hasLength(1));
    await savedDuringPrompt.close();

    await tester.tap(find.byKey(const Key('prompt-skip')));
    await pumpUntilGone(tester, find.byKey(const Key('question-prompt')));

    await tester.tap(find.text('History').first);
    await pumpUntilFound(tester, find.text('Me · Coffee'));
    await pumpUntilFound(tester, find.text('Incomplete'));
    await tester.tap(find.byKey(Key('history-${coffee.id.value}')));
    await tester.pumpAndSettle();
    if (find.byKey(const Key('editor-start')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('history-detail-edit')));
    }
    await pumpUntilFound(tester, find.text('Edit entry'));
    await tester.pump(const Duration(milliseconds: 500));
    for (
      var attempt = 0;
      attempt < 8 &&
          find.byKey(const Key('answer-q-m2-text')).evaluate().isEmpty;
      attempt++
    ) {
      await tester.drag(
        find.byType(ListView).last,
        const Offset(0, -300),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await pumpUntilFound(
      tester,
      find.byKey(const Key('answer-q-m2-text')),
    );
    await tester.enterText(
      find.byKey(const Key('answer-q-m2-text')),
      'Inez',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('editor-save')));
    await pumpUntilGone(tester, find.byKey(const Key('editor-start')));
    await pumpUntilFound(tester, find.text('Me · Coffee'));
    expect(find.text('Incomplete'), findsNothing);

    await tester.tap(find.text('Log').first);
    await pumpUntilFound(tester, find.text('Log coffee'));

    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep saved'));
    await _skipPrompt(tester);
    await tester.tap(find.text('Undo'));
    await pumpUntilFound(tester, find.textContaining('start retracted'));
    expect(find.text('Start sleep'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep saved'));
    await _skipPrompt(tester);
    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep ended'));
    await _skipPrompt(tester);
    await tester.tap(find.text('Undo'));
    await pumpUntilFound(tester, find.textContaining('end removed'));
    expect(find.text('End sleep'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep ended'));
    await _skipPrompt(tester);
    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep saved'));
    await _skipPrompt(tester);
    final changed = await SqliteStore.open(path);
    final openEvents = (await changed.history(person.id))
        .where((event) => event.end == null)
        .toList();
    final openSleep = openEvents.singleWhere(
      (event) => event.typeId.value == 't-sleep',
    );
    await changed.apply(
      EndEvent(
        operationId: OperationId('op-m2-direct-end'),
        personId: person.id,
        requestedAt: DateTime.now().toUtc(),
        eventId: openSleep.id,
        end: _nowInstant(),
        expectedRevision: openSleep.revisionId,
      ),
    );
    await changed.close();

    await tester.tap(find.text('Undo'));
    await pumpUntilFound(tester, find.byKey(const Key('undo-difference')));
    expect(find.textContaining('End added'), findsOneWidget);
    await tester.tap(find.byKey(const Key('undo-confirm')));
    await pumpUntilFound(tester, find.textContaining('start retracted'));

    await tester.tap(find.text('History').first);
    await pumpUntilFound(tester, find.text('Me · Coffee'));
    await tester.tap(find.byKey(Key('history-delete-${coffee.id.value}')));
    await pumpUntilFound(tester, find.text('Delete entry'));
    await tester.tap(find.byKey(const Key('history-delete-confirm')));
    await pumpUntilGone(tester, find.text('Me · Coffee'));
    await tester.tap(find.byKey(const Key('history-show-deleted')));
    await pumpUntilFound(tester, find.textContaining('Me · Coffee'));
    await tester.tap(find.byKey(Key('history-restore-${coffee.id.value}')));
    await pumpUntilFound(tester, find.text('Entry restored'));
    await tester.tap(find.byKey(const Key('history-show-deleted')));
    await pumpUntilFound(tester, find.text('Me · Coffee'));

    final raw = sqlite3.open(path);
    expect(raw.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
    raw.close();

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    deleteDatabaseFiles(path);
  }, semanticsEnabled: false);
}

Future<void> _openPeople(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('person-switcher')));
  await pumpUntilFound(tester, find.byKey(const Key('manage-people')));
  await tester.tap(find.byKey(const Key('manage-people')));
  await pumpUntilFound(tester, find.text('People'));
}

Future<void> _addPerson(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const Key('profiles-add')));
  await pumpUntilFound(tester, find.byKey(const Key('person-name-field')));
  await tester.enterText(find.byKey(const Key('person-name-field')), name);
  await tester.tap(find.byKey(const Key('person-name-confirm')));
  await pumpUntilGone(tester, find.byKey(const Key('person-name-field')));
  await pumpUntilFound(tester, find.text(name));
}

Future<void> _switchPerson(WidgetTester tester, PersonId personId) async {
  await tester.tap(find.byKey(const Key('person-switcher')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  final item = find.byKey(Key('switch-${personId.value}'));
  await pumpUntilFound(tester, item);
  await tester.tap(item);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _skipPrompt(WidgetTester tester) async {
  for (var attempt = 0; attempt < 30; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    final finder = find.byKey(const Key('question-prompt'));
    if (finder.evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('prompt-skip')));
      await pumpUntilGone(tester, finder);
      return;
    }
  }
}

Instant _nowInstant() {
  final local = DateTime.now();
  return Instant(
    utc: local.toUtc(),
    offsetMinutes: local.timeZoneOffset.inMinutes,
  );
}
