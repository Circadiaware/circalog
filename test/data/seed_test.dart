import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';

import '../support/temp_database.dart';

void main() {
  test('seeds one Me, one Coffee and one Sleep across two opens', () async {
    final path = await tempDatabasePath();
    final first = await SqliteStore.open(path);
    final me = await first.ensureDefaultPerson();
    final firstTypes = await first.ensureDefaultTypes();

    expect(me.displayName, 'Me');
    expect(firstTypes.map((type) => type.name), containsAll(<String>[
      'Coffee',
      'Sleep',
    ]));
    expect(await first.countPersons(), 1);
    expect(await first.types(), hasLength(2));
    final coffeeId = firstTypes
        .firstWhere((type) => type.name == 'Coffee')
        .id;
    final sleepId = firstTypes.firstWhere((type) => type.name == 'Sleep').id;

    final repeatedTypes = await first.ensureDefaultTypes();
    expect(repeatedTypes, hasLength(2));
    expect(await first.countPersons(), 1);
    await first.close();

    final second = await SqliteStore.open(path);
    addTearDown(second.close);
    final sameMe = await second.ensureDefaultPerson();
    final secondTypes = await second.ensureDefaultTypes();
    expect(sameMe.id, me.id);
    expect(secondTypes, hasLength(2));
    expect(
      secondTypes.firstWhere((type) => type.name == 'Coffee').id,
      coffeeId,
    );
    expect(
      secondTypes.firstWhere((type) => type.name == 'Sleep').id,
      sleepId,
    );
    expect(await second.countPersons(), 1);
    expect(await second.types(), hasLength(2));
  });

  test('a one-time seed never recreates a type after its marker is set', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    await store.close();

    final raw = sqlite.sqlite3.open(path);
    raw.execute("DELETE FROM event_types WHERE id = 't-coffee'");
    raw.close();

    final reopened = await SqliteStore.open(path);
    addTearDown(reopened.close);
    final types = await reopened.ensureDefaultTypes();
    expect(types.map((type) => type.name), isNot(contains('Coffee')));
    expect(types.map((type) => type.name), contains('Sleep'));
    expect(types, hasLength(1));
  });

  test('selected person is device-local and survives a reopen', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    final me = await store.ensureDefaultPerson();
    expect(store.settings.selectedPerson, isNull);
    store.settings.selectedPerson = me.id;
    expect(store.settings.selectedPerson, me.id);
    await store.close();

    final reopened = await SqliteStore.open(path);
    addTearDown(() async {
      await reopened.close();
      await removeDatabaseFiles(path);
    });
    expect(reopened.settings.selectedPerson, me.id);
    reopened.settings.selectedPerson = const PersonId('p-other');
    expect(reopened.settings.selectedPerson, const PersonId('p-other'));
    reopened.settings.selectedPerson = null;
    expect(reopened.settings.selectedPerson, isNull);
  });
}
