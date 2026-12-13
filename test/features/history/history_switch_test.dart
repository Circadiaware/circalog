import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  testWidgets('History follows the selected person immediately', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final me = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final inez = await store.createPerson(inezPerson());
    final meCoffee = await _coffee(
      store,
      me.id,
      'op-history-switch-me',
      atUtc(2026, 12, 11, 16, 5, 60),
      DateTime.utc(2026, 12, 11, 15, 5),
    );
    final inezCoffee = await _coffee(
      store,
      inez.id,
      'op-history-switch-inez',
      atUtc(2026, 12, 11, 17, 5, 60),
      DateTime.utc(2026, 12, 11, 16, 5),
    );
    store.settings.selectedPerson = me.id;
    await store.close();

    await tester.pumpWidget(CircalogApp(databasePath: path));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tile-t-coffee')), findsOneWidget);

    await tester.tap(find.text('History').last);
    await tester.pumpAndSettle();
    expect(find.text('Me · Coffee'), findsOneWidget);
    expect(find.text('Inez · Coffee'), findsNothing);

    await tester.tap(find.text('Log').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('person-switcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('switch-${inez.id.value}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History').last);
    await tester.pumpAndSettle();

    expect(find.text('Inez · Coffee'), findsOneWidget);
    expect(find.text('Me · Coffee'), findsNothing);

    await tester.tap(find.byKey(Key('history-${inezCoffee.id.value}')));
    await tester.pumpAndSettle();
    expect(find.text('Person: Inez'), findsOneWidget);
    expect(find.text('Person: Me'), findsNothing);
    await tester.tap(find.byKey(const Key('editor-cancel')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Log').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('person-switcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('switch-${me.id.value}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History').last);
    await tester.pumpAndSettle();

    expect(find.text('Me · Coffee'), findsOneWidget);
    expect(find.text('Inez · Coffee'), findsNothing);
    expect(find.byKey(Key('history-${meCoffee.id.value}')), findsOneWidget);
    expect(find.byKey(Key('history-${inezCoffee.id.value}')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await removeDatabaseFiles(path);
  });
}

Future<EventRecord> _coffee(
  SqliteStore store,
  PersonId personId,
  String operationId,
  Instant start,
  DateTime requestedAt,
) async {
  final result = await store.apply(
    StartEvent(
      operationId: OperationId(operationId),
      personId: personId,
      requestedAt: requestedAt,
      typeId: const EventTypeId('t-coffee'),
      start: start,
    ),
  );
  return (result as Committed).event;
}
