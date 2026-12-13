import 'package:sqlite3/sqlite3.dart';

import '../domain/event_type.dart';
import '../domain/ids.dart';

/// Schema version 1. Migrations are applied in order; the adapter owns them
/// because the plan uses direct SQL rather than a generator.
const int currentSchemaVersion = 1;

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

void migrateToLatest(Database database) {
  final version = _readUserVersion(database);
  if (version == 0) {
    database.execute('BEGIN IMMEDIATE');
    try {
      _createVersion1(database);
      database.execute('PRAGMA user_version = $currentSchemaVersion');
      database.execute('COMMIT');
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
    return;
  }
  if (version != currentSchemaVersion) {
    throw StateError(
      'Unsupported database schema version $version; '
      'this build understands version $currentSchemaVersion.',
    );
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
