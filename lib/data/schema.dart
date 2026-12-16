import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../domain/event_type.dart';
import '../domain/ids.dart';
import 'mapping.dart';

/// Version 15 tracks local pairing receipts. The portable format is unchanged.
const int currentSchemaVersion = 15;

/// Both review and settled analysis use the same live forks. Historical siblings cease to be disputes once a resolution consumes them.
const openEventFork = '''
  fork.revision_id <> e.revision_id AND NOT EXISTS (
    SELECT 1 FROM event_revisions child
    WHERE child.parent_revision_id=fork.revision_id OR child.second_parent_id=fork.revision_id
  )
''';

/// Seed definitions. Markers live in schema_meta so a one-time seed is never
/// repeated and deleted or renamed definitions are not resurrected.
const String defaultPersonName = 'Me';
const String seedPersonMarker = 'seed.default_person.v1';
const String seedTypesMarker = 'seed.default_types.v1';

const List<EventType> defaultEventTypes = <EventType>[
  EventType(
    id: EventTypeId('t-sleep'),
    name: 'Sleep',
    kind: EventTypeKind.interval,
    pinned: true,
    pinnedPosition: 0,
  ),
  EventType(
    id: EventTypeId('t-coffee'),
    name: 'Coffee',
    kind: EventTypeKind.instant,
    pinned: true,
    pinnedPosition: 1,
  ),
];

/// Applies every migration up to [targetVersion], which defaults to the
/// latest. Tests use a lower target to build a real older database and then
/// prove the same production migration path preserves its data.
void migrateToLatest(Database database, {int? targetVersion}) {
  final target = targetVersion ?? currentSchemaVersion;
  if (target < 1 || target > currentSchemaVersion) {
    throw ArgumentError.value(target, 'targetVersion', 'Unsupported schema');
  }
  var version = _readUserVersion(database);
  if (version > currentSchemaVersion) {
    throw StateError(
      'Unsupported database schema version $version; '
      'this build understands version $currentSchemaVersion.',
    );
  }
  while (version < target) {
    final next = version + 1;
    database.execute('BEGIN IMMEDIATE');
    try {
      switch (next) {
        case 1:
          _createVersion1(database);
          break;
        case 2:
          _migrateTo2(database);
          break;
        case 3:
          _migrateTo3(database);
          break;
        case 4:
          _migrateTo4(database);
          break;
        case 5:
          _migrateTo5(database);
          break;
        case 6:
          _migrateTo6(database);
          break;
        case 7:
          _migrateTo7(database);
          break;
        case 8:
          _migrateTo8(database);
          break;
        case 9:
          _migrateTo9(database);
          break;
        case 10:
          _migrateTo10(database);
          break;
        case 11:
          database.execute('''
            CREATE TABLE local_pairings (
              person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
              peer_id TEXT NOT NULL, key_handle TEXT NOT NULL,
              PRIMARY KEY(person_id, peer_id)
            ) STRICT
          ''');
          break;
        case 12:
          database.execute('''
            CREATE TABLE shared_questions (
              person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
              revision_id TEXT NOT NULL REFERENCES definition_revisions(revision_id) ON DELETE CASCADE,
              PRIMARY KEY(person_id, revision_id)
            ) STRICT;
            CREATE TABLE held_answers (
              id TEXT PRIMARY KEY,
              question_id TEXT NOT NULL,
              event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
              value TEXT NOT NULL,
              created_at_utc TEXT NOT NULL,
              modified_at_utc TEXT NOT NULL,
              prompt_revision_id TEXT NOT NULL REFERENCES definition_revisions(revision_id),
              UNIQUE (question_id, event_id)
            ) STRICT;
            CREATE INDEX held_by_event ON held_answers(event_id);
          ''');
          break;
        case 13:
          database.execute('''
            ALTER TABLE event_revisions ADD COLUMN second_parent_id TEXT;
            ALTER TABLE definition_revisions ADD COLUMN second_parent_id TEXT;
            CREATE INDEX revision_second_parent ON event_revisions(second_parent_id);
            CREATE TABLE conflict_drafts (
              revision_id TEXT PRIMARY KEY REFERENCES event_revisions(revision_id) ON DELETE CASCADE,
              value TEXT NOT NULL,
              occurrence_utc TEXT
            ) STRICT;
          ''');
          break;
        case 14:
          database.execute('''
            CREATE TABLE pairing_peers (
              id TEXT PRIMARY KEY,
              person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
              remote_owner TEXT NOT NULL,
              remote_key BLOB CHECK (length(remote_key)=32),
              key_handle TEXT,
              CHECK ((remote_key IS NULL) = (key_handle IS NULL)),
              UNIQUE (person_id, remote_key)
            ) STRICT;
            CREATE TABLE pairing_outbox (
              peer_id TEXT NOT NULL REFERENCES pairing_peers(id) ON DELETE CASCADE,
              change_id TEXT NOT NULL,
              payload BLOB NOT NULL,
              PRIMARY KEY (peer_id, change_id)
            ) STRICT;
            CREATE TABLE pairing_inbox (
              peer_id TEXT NOT NULL REFERENCES pairing_peers(id) ON DELETE CASCADE,
              change_id TEXT NOT NULL,
              PRIMARY KEY (peer_id, change_id)
            ) STRICT;
          ''');
          break;
        case 15:
          database.execute(
            'ALTER TABLE pairing_peers ADD COLUMN last_receipt_utc TEXT',
          );
          break;
        default:
          throw StateError('No migration is defined to version $next.');
      }
      database.execute('PRAGMA user_version = $next');
      database.execute('COMMIT');
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
    version = next;
  }
}

int _readUserVersion(Database database) {
  final rows = database.select('PRAGMA user_version');
  if (rows.isEmpty) {
    return 0;
  }
  return rows.first['user_version']! as int;
}

void _createVersion1(Database database) {
  database.execute('''
    CREATE TABLE persons (
      id TEXT PRIMARY KEY,
      display_name TEXT NOT NULL,
      created_at_utc TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE event_types (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      kind TEXT NOT NULL CHECK (kind IN ('instant', 'interval')),
      pinned INTEGER NOT NULL CHECK (pinned IN (0, 1)),
      pinned_position INTEGER NOT NULL DEFAULT 0,
      created_at_utc TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE events (
      id TEXT PRIMARY KEY,
      person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE RESTRICT,
      type_id TEXT NOT NULL REFERENCES event_types(id) ON DELETE RESTRICT,
      start_utc TEXT NOT NULL,
      start_offset_minutes INTEGER NOT NULL,
      start_zone TEXT,
      end_utc TEXT,
      end_offset_minutes INTEGER,
      end_zone TEXT,
      created_at_utc TEXT NOT NULL,
      modified_at_utc TEXT NOT NULL,
      revision_id TEXT NOT NULL,
      parent_revision_id TEXT,
      CHECK (end_utc IS NULL OR end_utc > start_utc)
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE event_revisions (
      revision_id TEXT PRIMARY KEY,
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      parent_revision_id TEXT,
      snapshot_json TEXT NOT NULL,
      created_at_utc TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE operations (
      operation_id TEXT PRIMARY KEY,
      kind TEXT NOT NULL,
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      requested_at_utc TEXT NOT NULL,
      applied_at_utc TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE change_log (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      revision_id TEXT NOT NULL,
      changed_at_utc TEXT NOT NULL,
      kind TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE schema_meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE app_settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    ) STRICT
  ''');
  database.execute(
    'CREATE INDEX events_person_start ON events(person_id, start_utc)',
  );
  database.execute('CREATE INDEX events_type ON events(type_id)');
  database.execute(
    'CREATE INDEX event_revisions_event ON event_revisions(event_id)',
  );
  database.execute('CREATE INDEX change_log_event ON change_log(event_id)');
}

void _migrateTo2(Database database) {
  database.execute(
    'ALTER TABLE event_types ADD COLUMN '
    'is_day_milestone INTEGER NOT NULL DEFAULT 0',
  );
  database.execute(
    "ALTER TABLE event_types ADD COLUMN "
    "stage_labels TEXT NOT NULL DEFAULT '[]'",
  );
  database.execute('''
    CREATE TABLE event_stages (
      id TEXT PRIMARY KEY,
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      stage_kind TEXT NOT NULL
        CHECK (stage_kind IN ('inBed', 'sleepStart', 'wake', 'outOfBed')),
      at_utc TEXT NOT NULL,
      at_offset_minutes INTEGER NOT NULL,
      at_zone TEXT,
      source TEXT NOT NULL,
      created_at_utc TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('CREATE INDEX event_stages_event ON event_stages(event_id)');
}

void _migrateTo3(Database database) {
  database.execute(
    "ALTER TABLE events ADD COLUMN note TEXT NOT NULL DEFAULT ''",
  );
  database.execute('''
    CREATE TABLE tags (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      name_key TEXT NOT NULL UNIQUE,
      created_at_utc TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE event_tag_links (
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE RESTRICT,
      created_at_utc TEXT NOT NULL,
      PRIMARY KEY (event_id, tag_id)
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE event_links (
      id TEXT PRIMARY KEY,
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      label TEXT NOT NULL,
      url TEXT NOT NULL,
      position INTEGER NOT NULL,
      created_at_utc TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE questions (
      id TEXT PRIMARY KEY,
      prompt TEXT NOT NULL,
      kind TEXT NOT NULL CHECK (kind IN ('rating', 'yesNo', 'text')),
      ask_timing TEXT NOT NULL
        CHECK (ask_timing IN ('onEdit', 'afterStart', 'afterEnd', 'nextStart')),
      required INTEGER NOT NULL CHECK (required IN (0, 1)),
      position INTEGER NOT NULL,
      created_at_utc TEXT NOT NULL
    ) STRICT
  ''');
  database.execute('''
    CREATE TABLE question_answers (
      id TEXT PRIMARY KEY,
      question_id TEXT NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      value TEXT NOT NULL,
      created_at_utc TEXT NOT NULL,
      modified_at_utc TEXT NOT NULL,
      UNIQUE (question_id, event_id)
    ) STRICT
  ''');
  database.execute(
    'CREATE INDEX event_tag_links_tag ON event_tag_links(tag_id)',
  );
  database.execute('CREATE INDEX event_links_event ON event_links(event_id)');
  database.execute(
    'CREATE INDEX question_answers_event ON question_answers(event_id)',
  );
}

void _migrateTo4(Database database) {
  database.execute('ALTER TABLE events ADD COLUMN deleted_at_utc TEXT');
  database.execute('ALTER TABLE events ADD COLUMN deletion_kind TEXT');
  database.execute(
    'CREATE INDEX events_person_deleted ON events(person_id, deleted_at_utc)',
  );
}

void _migrateTo5(Database database) {
  database.execute(
    'CREATE UNIQUE INDEX event_stages_event_kind '
    'ON event_stages(event_id, stage_kind)',
  );
}

void _migrateTo6(Database database) {
  database.execute('''
    CREATE TABLE event_interruptions (
      id TEXT PRIMARY KEY,
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      kind TEXT NOT NULL CHECK (kind IN ('awake', 'sleep')),
      start_utc TEXT,
      start_offset_minutes INTEGER,
      start_zone TEXT,
      end_utc TEXT,
      end_offset_minutes INTEGER,
      end_zone TEXT,
      duration_minutes INTEGER,
      placement_unknown INTEGER NOT NULL
        CHECK (placement_unknown IN (0, 1)),
      source TEXT NOT NULL,
      created_at_utc TEXT NOT NULL,
      CHECK (
        (
          placement_unknown = 1
          AND start_utc IS NULL
          AND end_utc IS NULL
          AND duration_minutes IS NOT NULL
          AND duration_minutes > 0
        )
        OR
        (
          placement_unknown = 0
          AND start_utc IS NOT NULL
          AND duration_minutes IS NULL
          AND (end_utc IS NULL OR end_utc > start_utc)
        )
      )
    ) STRICT
  ''');
  database.execute(
    'CREATE INDEX event_interruptions_event '
    'ON event_interruptions(event_id, start_utc)',
  );
}

/// Session relationships are separate from labelled URLs in event_links. A link records the gap without filling it with a new event.
void _migrateTo7(Database database) {
  database.execute('''
    CREATE TABLE event_session_links (
      id TEXT PRIMARY KEY,
      earlier_event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      later_event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      created_at_utc TEXT NOT NULL,
      UNIQUE (earlier_event_id, later_event_id),
      CHECK (earlier_event_id <> later_event_id)
    ) STRICT
  ''');
  database.execute(
    'CREATE INDEX event_session_links_later '
    'ON event_session_links(later_event_id)',
  );
}

void _migrateTo8(Database database) {
  // Two independent foreign keys would allow a callback for one person's tap to be attributed to a different person or event.
  database.execute('CREATE UNIQUE INDEX events_owner ON events(id, person_id)');
  database.execute(
    'CREATE UNIQUE INDEX operations_event ON operations(operation_id, event_id)',
  );
  database.execute('''
    CREATE TABLE light_observations (
      id TEXT PRIMARY KEY,
      person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
      event_id TEXT,
      operation_id TEXT UNIQUE,
      source TEXT NOT NULL CHECK (length(trim(source)) > 0),
      status TEXT NOT NULL,
      lux REAL,
      sampled_utc TEXT,
      sampled_offset_minutes INTEGER,
      sampled_zone TEXT,
      received_utc TEXT NOT NULL,
      received_offset_minutes INTEGER NOT NULL,
      received_zone TEXT,
      FOREIGN KEY (event_id, person_id) REFERENCES events(id, person_id) ON DELETE CASCADE,
      FOREIGN KEY (operation_id, event_id) REFERENCES operations(operation_id, event_id) ON DELETE CASCADE,
      CHECK ((event_id IS NULL) = (operation_id IS NULL)),
      CHECK ((sampled_utc IS NULL) = (sampled_offset_minutes IS NULL)),
      CHECK (
        (status = 'ok' AND lux IS NOT NULL AND lux > 0 AND lux <= 1.7976931348623157e308)
        OR (status = 'zero' AND lux IS NOT NULL AND lux = 0)
        OR (status IN ('unavailable', 'denied', 'stale', 'error') AND lux IS NULL)
      )
    ) STRICT
  ''');
  database.execute(
    'CREATE INDEX light_by_event ON light_observations(person_id, event_id, received_utc)',
  );
}

const definitionTables = ['event_types', 'questions', 'tags'];

void _migrateTo10(Database db) {
  // Two independently created tags can have the same spelling. Keep both identities without reassigning historical links by name.
  db.execute('''
    CREATE TABLE incoming_tags (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, name_key TEXT NOT NULL, created_at_utc TEXT NOT NULL
    ) STRICT;
    INSERT INTO incoming_tags SELECT * FROM tags;
    CREATE TABLE incoming_links (
      event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE,
      tag_id TEXT NOT NULL REFERENCES incoming_tags(id) ON DELETE RESTRICT,
      created_at_utc TEXT NOT NULL, PRIMARY KEY (event_id, tag_id)
    ) STRICT;
    INSERT INTO incoming_links SELECT * FROM event_tag_links;
    DROP TABLE event_tag_links;
    DROP TABLE tags;
    ALTER TABLE incoming_tags RENAME TO tags;
    ALTER TABLE incoming_links RENAME TO event_tag_links;
    CREATE INDEX tags_by_name ON tags(name_key);
    CREATE INDEX event_tag_links_tag ON event_tag_links(tag_id);
    CREATE INDEX revision_parent ON event_revisions(parent_revision_id);
    CREATE TABLE owner_mappings (
      source_id TEXT PRIMARY KEY, person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE
    ) STRICT;
    CREATE TABLE import_recovery (
      id INTEGER PRIMARY KEY CHECK(id=1), snapshot BLOB NOT NULL
    ) STRICT;
  ''');
}

const entryDetails = [
  'event_stages',
  'event_interruptions',
  'event_links',
  'event_tag_links',
  'question_answers',
];

void _migrateTo9(Database db) {
  db.execute('''
    ALTER TABLE events ADD COLUMN additional_data TEXT NOT NULL DEFAULT '{}';
    ALTER TABLE event_revisions ADD COLUMN details_json TEXT;
    CREATE TABLE definition_revisions (
      revision_id TEXT PRIMARY KEY,
      family TEXT NOT NULL CHECK (family IN ('event_types','questions','tags')),
      definition_id TEXT NOT NULL,
      parent_revision_id TEXT,
      snapshot_json TEXT,
      state TEXT NOT NULL CHECK (state IN ('head','history','conflict'))
    ) STRICT;
    CREATE UNIQUE INDEX current_definition ON definition_revisions(family, definition_id) WHERE state = 'head';
    CREATE INDEX definition_history ON definition_revisions(family, definition_id);
    CREATE INDEX answers_by_question ON question_answers(question_id);
  ''');
  for (final table in definitionTables) {
    for (final row in db.select('SELECT id FROM $table')) {
      recordDefinition(db, table, row['id'] as String);
    }
  }
  // Only the current child rows survived in earlier files. Never attribute those rows to an earlier revision.
  for (final row in db.select('SELECT id, revision_id FROM events')) {
    db.execute(
      'UPDATE event_revisions SET details_json = ? WHERE revision_id = ? AND event_id = ?',
      [revisionDetails(db, row['id'] as String), row['revision_id'], row['id']],
    );
  }
}

// The storage location is local to the receiving protocol. Moving an answer out of the editor must not change its identity, timestamps or the canonical contents of an event revision.
const heldAnswerFields =
    'id,question_id,event_id,value,created_at_utc,modified_at_utc';

String revisionDetails(Database db, String id) => jsonEncode({
  for (final table in entryDetails)
    table: db.select(
      table == 'question_answers' && db.userVersion >= 12
          ? 'SELECT * FROM question_answers WHERE event_id=?1 UNION ALL SELECT $heldAnswerFields FROM held_answers WHERE event_id=?1 ORDER BY id'
          : 'SELECT * FROM $table WHERE event_id = ? ORDER BY ${table == 'event_tag_links' ? 'tag_id' : 'id'}',
      [id],
    ).toList(),
  'additional_data': db.select(
    'SELECT additional_data FROM events WHERE id=?',
    [id],
  ).single['additional_data'],
});

/// Called in the same transaction as the definition change. A null snapshot is a deletion, not an instruction to forget its identity.
void recordDefinition(Database db, String family, String id) {
  if (!definitionTables.contains(family)) throw ArgumentError.value(family);
  final row = db.select('SELECT * FROM $family WHERE id=?', [id]).firstOrNull;
  final previous = db.select(
    "SELECT * FROM definition_revisions WHERE family=? AND definition_id=? AND state='head'",
    [family, id],
  ).firstOrNull;
  final payload = row == null ? null : jsonEncode(row);
  if (previous?['snapshot_json'] == payload) return;
  // The two immutable seed templates have a common origin on independent installations. Custom definitions never share an origin by name.
  final seed =
      previous == null &&
      family == 'event_types' &&
      row != null &&
      defaultEventTypes.any(
        (type) =>
            jsonEncode(type.toJson()) ==
            jsonEncode(eventTypeFromRow(row).toJson()),
      );
  db.execute(
    "UPDATE definition_revisions SET state='history' WHERE revision_id=?",
    [previous?['revision_id']],
  );
  db.execute(
    "INSERT INTO definition_revisions (revision_id,family,definition_id,parent_revision_id,snapshot_json,state) VALUES (?,?,?,?,?,'head')",
    [
      seed ? 'seed-v1:$id' : newId(),
      family,
      id,
      previous?['revision_id'],
      payload,
    ],
  );
}
