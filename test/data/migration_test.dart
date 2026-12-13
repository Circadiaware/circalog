import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'package:circalog/data/schema.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';

import '../support/temp_database.dart';

void main() {
  test('an M1 database migrates additively with all data preserved', () async {
    final path = await tempDatabasePath();
    final raw = sqlite.sqlite3.open(path);
    raw.execute('PRAGMA foreign_keys = ON');
    migrateToLatest(raw, targetVersion: 1);
    expect(_userVersion(raw), 1);

    raw.execute(
      'INSERT INTO persons (id, display_name, created_at_utc) VALUES (?, ?, ?)',
      <Object?>['p-me', 'Me', '2026-12-11T08:00:00.000Z'],
    );
    raw.execute(
      'INSERT INTO event_types '
      '(id, name, kind, pinned, pinned_position, created_at_utc) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      <Object?>[
        't-sleep',
        'Sleep',
        'interval',
        1,
        0,
        '2026-12-11T08:00:00.000Z',
      ],
    );
    raw.execute(
      'INSERT INTO events (id, person_id, type_id, start_utc, '
      'start_offset_minutes, start_zone, end_utc, end_offset_minutes, end_zone, '
      'created_at_utc, modified_at_utc, revision_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        'e-m1-night',
        'p-me',
        't-sleep',
        '2026-12-11T22:10:00.000Z',
        60,
        'Europe/Paris',
        '2026-12-12T06:10:00.000Z',
        60,
        'Europe/Paris',
        '2026-12-11T22:10:00.000Z',
        '2026-12-12T06:10:00.000Z',
        'r-m1-night',
      ],
    );
    raw.execute(
      'INSERT INTO event_revisions '
      '(revision_id, event_id, snapshot_json, created_at_utc) '
      'VALUES (?, ?, ?, ?)',
      <Object?>[
        'r-m1-night',
        'e-m1-night',
        '{"id":"e-m1-night"}',
        '2026-12-12T06:10:00.000Z',
      ],
    );
    raw.execute(
      'INSERT INTO app_settings (key, value) VALUES (?, ?)',
      <Object?>['selected_person', 'p-me'],
    );
    raw.close();

    final store = await SqliteStore.open(path);
    final person = await store.ensureDefaultPerson();
    expect(person.id, const PersonId('p-me'));
    final events = await store.history(person.id);
    expect(events, hasLength(1));
    expect(events.single.id.value, 'e-m1-night');
    expect(events.single.start.zoneName, 'Europe/Paris');
    expect(events.single.end!.utc, DateTime.utc(2026, 12, 12, 6, 10));
    expect(events.single.note, '');
    expect(events.single.isDeleted, isFalse);
    final type = await store.eventTypeById(const EventTypeId('t-sleep'));
    expect(type!.isDayMilestone, isFalse);
    expect(type.stageLabels, isEmpty);
    expect(store.settings.selectedPerson, const PersonId('p-me'));
    expect(await store.tags(), isEmpty);
    expect(await store.questions(), isEmpty);
    await store.close();

    final verified = sqlite.sqlite3.open(path);
    expect(_userVersion(verified), currentSchemaVersion);
    expect(verified.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(verified.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      verified.select('SELECT COUNT(*) AS count FROM event_revisions').first[
          'count'],
      1,
    );
    expect(
      verified.select(
        "SELECT COUNT(*) AS count FROM sqlite_master "
        "WHERE name = 'event_stages'",
      ).first['count'],
      1,
    );
    verified.close();
    await removeDatabaseFiles(path);
  });
}

int _userVersion(sqlite.Database database) {
  return database.select('PRAGMA user_version').first['user_version']! as int;
}
