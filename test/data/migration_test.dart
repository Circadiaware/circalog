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
    expect(
      verified.select(
        "SELECT COUNT(*) AS count FROM sqlite_master "
        "WHERE name = 'event_interruptions'",
      ).first['count'],
      1,
    );
    expect(
      verified.select(
        "SELECT COUNT(*) AS count FROM sqlite_master "
        "WHERE name = 'event_session_links'",
      ).first['count'],
      1,
    );
    verified.close();
    await removeDatabaseFiles(path);
  });

  test('an M2 version 4 database keeps stages and tombstones when migrated', () async {
    final path = await tempDatabasePath();
    final raw = sqlite.sqlite3.open(path);
    raw.execute('PRAGMA foreign_keys = ON');
    migrateToLatest(raw, targetVersion: 4);
    expect(_userVersion(raw), 4);

    raw.execute(
      'INSERT INTO persons (id, display_name, created_at_utc) VALUES (?, ?, ?)',
      <Object?>['p-me', 'Me', '2026-12-11T08:00:00.000Z'],
    );
    raw.execute(
      'INSERT INTO event_types '
      '(id, name, kind, pinned, pinned_position, created_at_utc, '
      'is_day_milestone, stage_labels) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        't-sleep',
        'Sleep',
        'interval',
        1,
        0,
        '2026-12-11T08:00:00.000Z',
        1,
        '["In bed","Woke up"]',
      ],
    );
    raw.execute(
      'INSERT INTO events (id, person_id, type_id, start_utc, '
      'start_offset_minutes, start_zone, end_utc, end_offset_minutes, end_zone, '
      'created_at_utc, modified_at_utc, revision_id, note) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        'e-m2-night',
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
        'r-m2-night',
        'Slept well',
      ],
    );
    raw.execute(
      'INSERT INTO event_revisions '
      '(revision_id, event_id, snapshot_json, created_at_utc) '
      'VALUES (?, ?, ?, ?)',
      <Object?>[
        'r-m2-night',
        'e-m2-night',
        '{"id":"e-m2-night"}',
        '2026-12-12T06:10:00.000Z',
      ],
    );
    raw.execute(
      'INSERT INTO event_stages '
      '(id, event_id, stage_kind, at_utc, at_offset_minutes, at_zone, '
      'source, created_at_utc) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        's-m2-in-bed',
        'e-m2-night',
        'inBed',
        '2026-12-11T22:00:00.000Z',
        60,
        'Europe/Paris',
        'manual',
        '2026-12-11T21:55:00.000Z',
      ],
    );
    raw.execute(
      'INSERT INTO tags (id, name, name_key, created_at_utc) '
      'VALUES (?, ?, ?, ?)',
      <Object?>['tag-calm', 'Calm', 'calm', '2026-12-11T20:00:00.000Z'],
    );
    raw.execute(
      'INSERT INTO event_tag_links (event_id, tag_id, created_at_utc) '
      'VALUES (?, ?, ?)',
      <Object?>['e-m2-night', 'tag-calm', '2026-12-11T20:00:00.000Z'],
    );
    raw.execute(
      'INSERT INTO event_links '
      '(id, event_id, label, url, position, created_at_utc) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      <Object?>[
        'l-m2-note',
        'e-m2-night',
        'Article',
        'https://example.invalid/sleep',
        0,
        '2026-12-11T20:00:00.000Z',
      ],
    );
    raw.execute(
      'INSERT INTO questions '
      '(id, prompt, kind, ask_timing, required, position, created_at_utc) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        'q-m2-quality',
        'Sleep quality',
        'rating',
        'afterEnd',
        1,
        0,
        '2026-12-11T20:00:00.000Z',
      ],
    );
    raw.execute(
      'INSERT INTO question_answers '
      '(id, question_id, event_id, value, created_at_utc, modified_at_utc) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      <Object?>[
        'a-m2-quality',
        'q-m2-quality',
        'e-m2-night',
        '4',
        '2026-12-12T06:20:00.000Z',
        '2026-12-12T06:20:00.000Z',
      ],
    );
    raw.execute(
      'INSERT INTO events (id, person_id, type_id, start_utc, '
      'start_offset_minutes, start_zone, end_utc, end_offset_minutes, end_zone, '
      'created_at_utc, modified_at_utc, revision_id, note, deleted_at_utc, '
      'deletion_kind) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        'e-m2-deleted',
        'p-me',
        't-sleep',
        '2026-12-10T22:10:00.000Z',
        60,
        'Europe/Paris',
        '2026-12-11T06:10:00.000Z',
        60,
        'Europe/Paris',
        '2026-12-10T22:10:00.000Z',
        '2026-12-11T07:00:00.000Z',
        'r-m2-deleted',
        '',
        '2026-12-11T07:00:00.000Z',
        'delete',
      ],
    );
    raw.execute(
      'INSERT INTO event_revisions '
      '(revision_id, event_id, parent_revision_id, snapshot_json, '
      'created_at_utc) VALUES (?, ?, ?, ?, ?)',
      <Object?>[
        'r-m2-deleted',
        'e-m2-deleted',
        'r-m2-deleted-parent',
        '{"id":"e-m2-deleted"}',
        '2026-12-11T07:00:00.000Z',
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
    final events = await store.history(person.id, includeDeleted: true);
    expect(events, hasLength(2));
    final night = events.singleWhere((event) => event.id.value == 'e-m2-night');
    expect(night.note, 'Slept well');
    expect(night.start.zoneName, 'Europe/Paris');
    expect(night.end!.utc, DateTime.utc(2026, 12, 12, 6, 10));
    final stages = await store.stagesFor(night.id);
    expect(stages, hasLength(1));
    expect(stages.single.kind.name, 'inBed');
    expect(stages.single.at.zoneName, 'Europe/Paris');
    expect(stages.single.at.offsetMinutes, 60);
    expect(stages.single.source.name, 'manual');
    final details = await store.detailsFor(night);
    expect(details.tags.single.name, 'Calm');
    expect(details.links.single.label, 'Article');
    expect(details.answers.values.single, '4');
    expect(store.settings.selectedPerson, const PersonId('p-me'));
    final deleted = await store.history(person.id);
    expect(deleted, hasLength(1));
    expect(
      (await store.eventById(const EventId('e-m2-deleted')))!.isDeleted,
      isTrue,
    );
    await store.close();

    final verified = sqlite.sqlite3.open(path);
    expect(_userVersion(verified), currentSchemaVersion);
    expect(verified.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(verified.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      verified.select(
        "SELECT COUNT(*) AS count FROM sqlite_master "
        "WHERE name = 'event_stages_event_kind'",
      ).first['count'],
      1,
    );
    expect(
      verified.select(
        "SELECT COUNT(*) AS count FROM sqlite_master "
        "WHERE name = 'event_stages'",
      ).first['count'],
      1,
    );
    expect(
      verified.select(
        "SELECT COUNT(*) AS count FROM sqlite_master "
        "WHERE name = 'event_interruptions'",
      ).first['count'],
      1,
    );
    expect(
      verified.select(
        "SELECT COUNT(*) AS count FROM sqlite_master "
        "WHERE name = 'event_session_links'",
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
