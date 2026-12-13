import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';

import '../support/fixtures.dart';
import '../support/temp_database.dart';

void main() {
  test('reopen preserves the start and replay adds no duplicate', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() => removeDatabaseFiles(path));
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final operation = StartEvent(
      operationId: OperationId('op-start-1'),
      personId: person.id,
      requestedAt: DateTime.utc(2026, 12, 11, 22, 10),
      typeId: EventTypeId('t-sleep'),
      start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
    );
    final first = await store.apply(operation);
    await store.close();

    final reopened = await SqliteStore.open(path);
    addTearDown(reopened.close);
    final committed = (first as Committed).event;
    final restored = await reopened.eventById(committed.id);
    expect(restored, isNotNull);
    expect(restored!.end, isNull);
    expect(restored.start.utc, committed.start.utc);
    expect(restored.start.offsetMinutes, 60);
    expect(restored.start.zoneName, 'Europe/Paris');
    expect(await reopened.apply(operation), isA<AlreadyApplied>());
    expect(await reopened.countEvents(person.id), 1);
  });
}
