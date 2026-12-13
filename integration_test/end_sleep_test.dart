import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/platform/path_provider_adapter.dart';

import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('second process finds the open sleep and ends it once', (
    tester,
  ) async {
    final path = await defaultDatabasePath();

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await pumpUntilFound(tester, find.byKey(const Key('tile-t-sleep')));

    final endSleep = find.text('End sleep');
    if (endSleep.evaluate().isNotEmpty) {
      expect(find.textContaining('since '), findsOneWidget);
      await tester.tap(find.byKey(const Key('tile-t-sleep')));
      await pumpUntilFound(tester, find.textContaining('Sleep ended'));
      expect(find.text('Start sleep'), findsOneWidget);
      expect(find.textContaining('Closed '), findsOneWidget);
      expect(find.text('Me'), findsWidgets);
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
    final openSleeps = events.where(
      (event) => event.typeId.value == 't-sleep' && event.end == null,
    );
    final closedSleeps = events.where(
      (event) => event.typeId.value == 't-sleep' && event.end != null,
    );
    expect(openSleeps, isEmpty);
    expect(closedSleeps, hasLength(1));
    await verification.close();
  });
}
