import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/schema.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/exchange_fixture.dart';
import '../support/fixtures.dart';
import '../support/temp_database.dart';

void main() {
  late String path;
  setUp(() async {
    path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
  });

  test('one person travels with open night, details and lineage but no other bytes', () async {
    final store = await diary(path: path);
    final other = await store.createPerson(leoPerson());
    await store.createEventType(mealType().copyWith(name: 'PrivateMeal'));
    await store.ensureTag('PrivateTag');
    final meal = (await store.apply(
      StartEvent(
        operationId: const OperationId('private-operation'),
        personId: other.id,
        requestedAt: bedtime.utc,
        typeId: mealType().id,
        start: bedtime,
      ),
    ) as Committed).event;
    await annotate(store, meal, 'OtherSecret');
    final night = await richNight(store);
    store.settings.write('private-setting', 'LocalSecret');
    final db = sqlite3.open(path);
    db.execute(
      "CREATE TABLE peers (identity TEXT); INSERT INTO peers VALUES ('PairSecret')",
    );
    db.execute("INSERT INTO schema_meta VALUES ('local', 'MetadataSecret')");
    db.close();
    final snapshot = store.exports.exportSnapshot(
      ExportScope.person,
      personId: night.personId,
    );
    final bytes = snapshot.bytes;
    for (final secret in [
      'OtherSecret',
      'Leo',
      'p-leo',
      'private-operation',
      'PrivateTag',
      'PrivateMeal',
      'PairSecret',
      'MetadataSecret',
      'LocalSecret',
      meal.id.value,
      meal.revisionId.value,
    ]) {
      expect(latin1.decode(bytes).contains(secret), isFalse, reason: secret);
    }
    final saved = File('$path.portable')..writeAsBytesSync(bytes, flush: true);
    final read = sqlite3.open(saved.path, mode: OpenMode.readOnly);
    try {
      expect(
        read.select('PRAGMA user_version').single.values.single,
        currentSchemaVersion,
      );
      expect(
        read.select('SELECT * FROM persons').single['display_name'],
        'Inez',
      );
      expect(read.select('SELECT * FROM events').single['end_utc'], isNull);
      expect(read.select('SELECT * FROM event_types').single['name'], 'Sleep');
      expect(read.select('SELECT * FROM event_revisions'), hasLength(7));
      expect(read.select('SELECT * FROM event_stages').single['source'], 'tap');
      expect(
        read
            .select('SELECT * FROM event_interruptions')
            .single['duration_minutes'],
        20,
      );
      expect(read.select('SELECT * FROM tags').single['name'], 'Rest');
      expect(
        read.select('SELECT * FROM question_answers').single['value'],
        'Calm',
      );
      expect(read.select('SELECT * FROM event_links').single['label'], 'Study');
      final reading = read.select('SELECT * FROM light_observations').single;
      expect(reading['sampled_offset_minutes'], 120);
      expect(reading['received_offset_minutes'], 60);
      expect(reading['lux'], 0);
      expect(read.select('PRAGMA foreign_key_check'), isEmpty);
      expect(
        read.select(
          "SELECT name FROM sqlite_master WHERE name IN ('peers','app_settings','schema_meta')",
        ),
        isEmpty,
      );
    } finally {
      read.close();
    }
    final household = store.exports.exportSnapshot(ExportScope.household);
    expect(household.counts['persons'], 2);
    expect(household.counts['events'], 2);
    expect(latin1.decode(household.bytes), isNot(contains('PairSecret')));
    expect(
      () => store.exports.exportSnapshot(ExportScope.person),
      throwsArgumentError,
    );
    expect(
      () => store.exports.exportSnapshot(
        ExportScope.person,
        personId: mePerson().id,
      ),
      throwsStateError,
    );
  });

  test(
    'definitions travel from an empty diary and exclude all personal history',
    () async {
      final store = await diary();
      await store.saveQuestion(mood);
      final empty = store.exports.exportSnapshot(ExportScope.definitions);
      expect(empty.counts['event_types'], 2);
      expect(empty.counts['questions'], 1);
      await richNight(store);
      final study = store.exports.exportSnapshot(ExportScope.definitions);
      for (final key in [
        'persons',
        'events',
        'operations',
        'event_revisions',
        'light_observations',
        'question_answers',
      ]) {
        expect(study.counts[key], 0);
      }
      expect(latin1.decode(study.bytes), isNot(contains('Calm')));
      expect(latin1.decode(study.bytes), isNot(contains('Inez')));
    },
  );

  test('closed snapshot is independently verified for truncation, counts and owner references', () async {
    final store = await diary();
    await startNight(store);
    final snapshot = store.exports.exportSnapshot(ExportScope.household);
    final bytes = snapshot.bytes;
    expect(
      () => PortableSnapshot.verify(
        Uint8List.sublistView(bytes, 0, bytes.length - 1),
      ),
      throwsFormatException,
    );
    for (final sql in [
      'PRAGMA user_version = 999',
      'DELETE FROM operations',
      "UPDATE events SET person_id='missing'",
      "UPDATE event_revisions SET parent_revision_id=revision_id",
      "UPDATE event_revisions SET snapshot_json=replace(snapshot_json,'p-inez','p-leo')",
      "UPDATE events SET note='tampered'",
    ]) {
      final file = File('$path.changed')..writeAsBytesSync(bytes);
      sqlite3.open(file.path)
        ..execute(sql)
        ..close();
      expect(
        () => PortableSnapshot.verify(file.readAsBytesSync()),
        throwsFormatException,
        reason: sql,
      );
    }
    expect((await store.history(inezPerson().id)).single.start, bedtime);
  });
}
