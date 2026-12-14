import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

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
  testWidgets('first process starts sleep and records the open entry', (
    tester,
  ) async {
    final path = integrationTestDatabasePath();
    deleteDatabaseFiles(path);

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.text('Start sleep'));

    expect(find.text('Me'), findsWidgets);
    await tester.tap(find.byKey(const Key('tile-t-sleep')));
    await pumpUntilFound(tester, find.textContaining('Sleep saved'));

    final receipt = find.textContaining('Sleep saved');
    expect(receipt, findsOneWidget);
    expect(find.text('End sleep'), findsOneWidget);
    expect(find.text('Start sleep'), findsNothing);
    expect(find.textContaining('since '), findsOneWidget);

    final verification = await SqliteStore.open(path);
    final person = await verification.ensureDefaultPerson();
    final events = await verification.history(person.id);
    expect(events, hasLength(1));
    expect(events.single.typeId.value, 't-sleep');
    expect(events.single.end, isNull);
    await verification.close();
  }, semanticsEnabled: false);
}
