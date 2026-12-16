import 'dart:convert';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../domain/event.dart';
import '../domain/ids.dart';
import '../domain/merge.dart';
import '../domain/stage.dart';
import 'mapping.dart';
import 'schema.dart';

enum ExportScope { household, person, definitions }

const _version11Tables = [
  ...definitionTables,
  'definition_revisions',
  'persons',
  'events',
  'event_revisions',
  ...entryDetails,
  'event_session_links',
  'operations',
  'light_observations',
];
const portableTables = [
  ..._version11Tables,
  'shared_questions',
  'held_answers',
];

List<String> _tables(Database db) =>
    db.userVersion == 11 ? _version11Tables : portableTables;

typedef DataRow = Map<String, Object?>;
typedef DefinitionKey = (String, String);

/// Stage names are free text too. Include them whenever a person approves sharing or retaining a template.
String definitionLabel(DataRow row) {
  final name = (row['name'] ?? row['prompt']) as String;
  if (row['stage_labels'] == null) return name;
  final labels = eventTypeFromRow(row).stageLabels;
  return labels.isEmpty ? name : '$name: ${labels.join(' → ')}';
}

/// Include the actual free text of older versions, even when the current template looks anonymous.
String revisionLabel(DataRow row) {
  final value = jsonDecode(row['snapshot_json'] as String) as DataRow;
  return '${definitionLabel(value)}${row['state'] == 'head' ? '' : ' (other version)'}';
}

/// All table and column names come from the local schema, never an input file.
void insertRow(Database db, String table, DataRow row) {
  db.execute(
    'INSERT INTO $table (${row.keys.join(',')}) VALUES (${List.filled(row.length, '?').join(',')})',
    row.values.toList(),
  );
}

T transaction<T>(Database db, T Function() action, {bool write = false}) {
  db.execute(write ? 'BEGIN IMMEDIATE' : 'BEGIN');
  try {
    final result = action();
    db.execute('COMMIT');
    return result;
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
}

/// A separate SQLite file in the binding's memory filesystem. Closing the writer before reopening catches incomplete output without leaving personal staging files behind on process death.
T _withFile<T>(T Function(InMemoryFileSystem) action) {
  final fs = InMemoryFileSystem(name: 'exchange-${newId()}');
  sqlite3.registerVirtualFileSystem(fs);
  try {
    return action(fs);
  } finally {
    sqlite3.unregisterVirtualFileSystem(fs);
  }
}

void _createPortableSchema(Database db, int version) {
  db.execute('PRAGMA foreign_keys=ON');
  migrateToLatest(db, targetVersion: version);
  if (version >= 13) db.execute('DROP TABLE conflict_drafts');
  db.execute('''
    DROP TABLE app_settings;
    DROP TABLE schema_meta;
    DROP TABLE change_log;
    DROP TABLE owner_mappings;
    DROP TABLE import_recovery;
    DROP TABLE local_pairings;
    CREATE TABLE manifest(scope TEXT NOT NULL, counts TEXT NOT NULL) STRICT;
  ''');
}

String _schema(Database db) => jsonEncode(
  db
      .select(
        "SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY type, name",
      )
      .toList(),
);

String _expectedSchema(int version) {
  final db = sqlite3.openInMemory();
  try {
    _createPortableSchema(db, version);
    return _schema(db);
  } finally {
    db.close();
  }
}

final _schemas = {
  for (var v = 11; v <= PortableSnapshot.version; v++) v: _expectedSchema(v),
};

/// Immutable bytes are the unit of review. No caller receives a writable connection to the reviewed file or to the live diary.
final class PortableSnapshot {
  PortableSnapshot._(this.bytes, this.scope, this.counts, this.fileVersion);
  final Uint8List bytes;
  final ExportScope scope;
  final Map<String, int> counts;
  final int fileVersion;
  // Local pairing tables are never part of a portable file.
  static const version = 13;
  static const maxBytes = 32 * 1024 * 1024;

  static PortableSnapshot verify(Uint8List input) {
    if (input.length > maxBytes) {
      throw const FormatException(
        'This file exceeds 32 MiB. Export one person at a time.',
      );
    }
    final bytes = Uint8List.fromList(input).asUnmodifiableView();
    try {
      return _read(bytes, (db) {
        _require(_schema(db) == _schemas[db.userVersion]);
        final pageSize =
            db.select('PRAGMA page_size').single.values.single as int;
        final pages =
            db.select('PRAGMA page_count').single.values.single as int;
        _require(pageSize * pages == bytes.length);
        _require(
          db.select('PRAGMA integrity_check').single.values.single == 'ok',
        );
        _require(db.select('PRAGMA foreign_key_check').isEmpty);
        final manifest = db.select('SELECT * FROM manifest').single;
        final scope = ExportScope.values.byName(manifest['scope'] as String);
        final counts = {
          for (final table in _tables(db))
            table:
                db.select('SELECT count(*) FROM $table').single.values.single
                    as int,
        };
        _require(jsonEncode(counts) == manifest['counts']);
        if (scope == ExportScope.person) _require(counts['persons'] == 1);
        if (scope == ExportScope.definitions) _require(counts['persons'] == 0);
        _validate(db, scope);
        return PortableSnapshot._(
          bytes,
          scope,
          Map.unmodifiable(counts),
          db.userVersion,
        );
      });
    } catch (_) {
      throw const FormatException(
        'This file is incomplete, inconsistent or from an unsupported version. Choose another Circalog export.',
      );
    }
  }

  T read<T>(T Function(Database db) action) => _read(bytes, action);

  static T _read<T>(Uint8List bytes, T Function(Database db) action) =>
      _withFile((fs) {
        sqlite3.open('snapshot', vfs: fs.name).close();
        fs.fileData.values.single!
          ..clear()
          ..addAll(bytes);
        final db = sqlite3.open(
          'snapshot',
          vfs: fs.name,
          mode: OpenMode.readOnly,
        );
        try {
          db.execute(
            'PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; PRAGMA temp_store=MEMORY',
          );
          return action(db);
        } finally {
          db.close();
        }
      });
}

/// Map the protocol actually shared with each diary. Only a v11 person file identifies a sole recipient without explicit links; never infer older household memberships.
int rememberSharedQuestions(
  Database db,
  Database file, {
  Map<String, String>? mapping,
}) {
  final rows = file.userVersion >= 12
      ? file.select('SELECT * FROM shared_questions')
      : file.select('''
          SELECT p.id AS person_id,d.revision_id FROM persons p,definition_revisions d,manifest m
          WHERE m.scope='person' AND d.family='questions' AND d.state='head' AND d.snapshot_json IS NOT NULL
        ''');
  var added = 0;
  for (final row in rows) {
    final person = row['person_id'] as String;
    db.execute('INSERT OR IGNORE INTO shared_questions VALUES (?,?)', [
      mapping == null ? person : mapping[person]!,
      row['revision_id'],
    ]);
    added += db.updatedRows;
  }
  return added;
}

final class ExportService {
  ExportService(this._source);
  final Database _source;

  /// Issuing a backup records which protocol went to each included diary. Interactive previews defer this until the verified write.
  PortableSnapshot exportSnapshot(
    ExportScope scope, {
    PersonId? personId,
    bool preview = false,
  }) {
    if ((scope == ExportScope.person) != (personId != null)) {
      throw ArgumentError('Choose exactly one person for a person export.');
    }
    final issue = !preview && scope != ExportScope.definitions;
    return transaction(_source, () {
      final file = snapshotInTransaction(
        scope,
        personId: personId,
        forExchange: true,
      );
      if (issue) file.read((out) => rememberSharedQuestions(_source, out));
      return file;
    }, write: issue);
  }

  void recordIssued(PortableSnapshot file) {
    if (file.scope == ExportScope.definitions) return;
    transaction(
      _source,
      () => file.read((out) => rememberSharedQuestions(_source, out)),
      write: true,
    );
  }

  /// New pages only. Copying an entire diary and subsequently deleting people would retain unrelated data in unused pages, metadata and local counters.
  PortableSnapshot snapshotInTransaction(
    ExportScope scope, {
    PersonId? personId,
    bool forExchange = false,
  }) {
    if (_source.autocommit) throw StateError('A consistent read is required.');
    final bytes = _withFile((fs) {
      final out = sqlite3.open('snapshot', vfs: fs.name);
      try {
        _createPortableSchema(out, PortableSnapshot.version);
        transaction(out, () {
          final counts = <String, int>{};
          final required = scope == ExportScope.person
              ? referencedDefinitions(_source, personId!.value)
              : null;
          final available = _tables(_source);
          for (final table in portableTables) {
            final columns = out
                .select('SELECT * FROM $table LIMIT 0')
                .columnNames;
            final definition =
                definitionTables.contains(table) ||
                table == 'definition_revisions';
            var predicate = '';
            if (!definition && scope == ExportScope.definitions) {
              predicate = ' WHERE 0';
            }
            if (!definition && scope == ExportScope.person) {
              predicate = switch (table) {
                'persons' => ' WHERE id=?',
                'events' ||
                'light_observations' ||
                'shared_questions' => ' WHERE person_id=?',
                'event_session_links' => ' WHERE earlier_event_id IN (SELECT id FROM events WHERE person_id=?)',
                _ => ' WHERE event_id IN (SELECT id FROM events WHERE person_id=?)',
              };
            }
            // A recovery saved by v11 has neither table. Never infer earlier sharing from the ages of profiles or questions.
            final rows = !available.contains(table)
                ? <Row>[]
                : _source.select(
                    'SELECT ${columns.map((c) => c == 'second_parent_id' && _source.userVersion < 13 ? 'NULL AS second_parent_id' : c).join(',')} FROM $table$predicate',
                    [if (!definition && personId != null) personId.value],
                  );
            var count = 0;
            for (final row in rows) {
              if (definition && required != null) {
                final key = table == 'definition_revisions'
                    ? (row['family'] as String, row['definition_id'] as String)
                    : (table, row['id'] as String);
                if (!required.contains(key)) continue;
              }
              insertRow(out, table, row);
              count++;
            }
            // Only a backup being issued introduces a protocol. Internal recovery must copy existing links exactly, including when a reset rebuilds it.
            if (table == 'shared_questions' && forExchange) {
              out.execute('''
                INSERT OR IGNORE INTO shared_questions
                SELECT diary.person_id,revision_id FROM (SELECT DISTINCT person_id FROM events) diary
                CROSS JOIN definition_revisions
                WHERE family='questions' AND state='head' AND snapshot_json IS NOT NULL
              ''');
              count += out.updatedRows;
            }
            counts[table] = count;
            if (table == 'persons' &&
                scope == ExportScope.person &&
                count != 1) {
              throw StateError('Choose a person still on this device.');
            }
          }
          out.execute('INSERT INTO manifest VALUES (?,?)', [
            scope.name,
            jsonEncode(counts),
          ]);
        }, write: true);
      } finally {
        out.close();
      }
      return Uint8List.fromList(fs.fileData.values.single!);
    });
    return PortableSnapshot.verify(bytes);
  }
}

Set<DefinitionKey> referencedDefinitions(Database db, String person) {
  final keys = <DefinitionKey>{};
  for (final row in db.select(
    'SELECT e.type_id, r.details_json FROM events e LEFT JOIN event_revisions r ON e.id=r.event_id WHERE e.person_id=?',
    [person],
  )) {
    keys.add(('event_types', row['type_id'] as String));
    if (row['details_json'] == null) continue;
    final details = jsonDecode(row['details_json'] as String) as DataRow;
    for (final link in details['event_tag_links'] as List) {
      keys.add(('tags', link['tag_id'] as String));
    }
    for (final answer in details['question_answers'] as List) {
      keys.add(('questions', answer['question_id'] as String));
    }
  }
  // The editor offers every live question on every entry. Timing determines when an answer is due, not which questions belong to the entry. Historical answers above also retain deleted questions.
  if (keys.isNotEmpty) {
    for (final row in db.select('SELECT id FROM questions')) {
      keys.add(('questions', row['id'] as String));
    }
    if (db.userVersion >= 12) {
      for (final row in db.select(
        '''
        SELECT d.definition_id FROM shared_questions s
        JOIN definition_revisions d ON d.revision_id=s.revision_id
        WHERE s.person_id=?
      ''',
        [person],
      )) {
        keys.add(('questions', row['definition_id'] as String));
      }
    }
  }
  return keys;
}

void _require(bool ok) {
  if (!ok) throw const FormatException('Invalid diary relationship.');
}

/// Validate links not enforced by the historical local schema, including the JSON copies of identity, event parentage and the materialized version of every live row.
void _validate(Database db, ExportScope scope) {
  final people = db.select('SELECT * FROM persons');
  for (final person in people) {
    _require(personFromRow(person).validate() == null);
  }
  final heads = <DefinitionKey>{};
  final definitions = db.select('SELECT * FROM definition_revisions');
  final graph = revisionGraph(
    definitions,
    (row) => (row['family'], row['definition_id']),
  );
  final archived = <String>{};
  for (final revision in definitions) {
    final family = revision['family'] as String;
    final id = revision['definition_id'] as String;
    _require(definitionTables.contains(family));
    final payload = revision['snapshot_json'];
    if (db.userVersion >= 13 &&
        family == 'questions' &&
        payload == null &&
        revision['state'] == 'head' &&
        revision['second_parent_id'] != null) {
      archived.addAll(graph.ancestry(revision['revision_id'] as String));
    }
    if (payload != null) {
      final value = jsonDecode(payload as String) as DataRow;
      _require(value['id'] == id);
      if (family == 'event_types') {
        _require(eventTypeFromRow(value).validate() == null);
      }
      if (family == 'questions') {
        _require((value['prompt'] as String).trim().isNotEmpty);
      }
      if (family == 'tags') {
        _require(
          (value['name'] as String).trim().toLowerCase() == value['name_key'],
        );
      }
    }
    if (revision['state'] == 'head') {
      heads.add((family, id));
      final current = db.select('SELECT * FROM $family WHERE id=?', [
        id,
      ]).firstOrNull;
      _require((current == null ? null : jsonEncode(current)) == payload);
    }
  }
  if (db.userVersion >= 12) {
    _require(
      db.select('''
      SELECT 1 FROM shared_questions s JOIN definition_revisions d ON d.revision_id=s.revision_id
      WHERE d.family<>'questions' OR d.snapshot_json IS NULL
         OR NOT EXISTS (SELECT 1 FROM events e WHERE e.person_id=s.person_id)
    ''').isEmpty,
    );
    _require(
      db.select('''
      SELECT 1 FROM held_answers a JOIN definition_revisions d ON d.revision_id=a.prompt_revision_id
      WHERE d.family<>'questions' OR d.definition_id<>a.question_id OR d.snapshot_json IS NULL
         OR EXISTS (SELECT 1 FROM questions q WHERE q.id=a.question_id)
         OR EXISTS (SELECT 1 FROM question_answers live WHERE live.id=a.id)
    ''').isEmpty,
    );
    // A held answer normally needs review. Explicitly keeping a deletion retires that dispute without erasing the answer or pretending the prompt is live again.
    for (final row in db.select('''
      SELECT DISTINCT d.revision_id FROM held_answers a JOIN definition_revisions d ON d.revision_id=a.prompt_revision_id
      WHERE d.state<>'conflict'
    ''')) {
      _require(archived.contains(row['revision_id']));
    }
  }
  for (final table in definitionTables) {
    for (final row in db.select('SELECT id FROM $table')) {
      _require(heads.contains((table, row['id'] as String)));
    }
  }
  for (final revision in definitions) {
    _require(
      heads.contains((
        revision['family'] as String,
        revision['definition_id'] as String,
      )),
    );
  }
  if (scope == ExportScope.person) {
    final required = referencedDefinitions(db, people.single['id'] as String);
    _require(required.length == heads.length && heads.containsAll(required));
  }
  final events = {
    for (final row in db.select('SELECT * FROM events')) row['id']: row,
  };
  final revisions = db.select('SELECT * FROM event_revisions');
  revisionGraph(revisions, (row) => row['event_id']);
  final current = <String>{};
  for (final row in revisions) {
    final event = events[row['event_id']]!;
    final snapshot = EventRecord.fromJson(
      jsonDecode(row['snapshot_json'] as String) as DataRow,
    );
    _require(
      snapshot.personId.value == event['person_id'] &&
          snapshot.id.value == event['id'] &&
          snapshot.typeId.value == event['type_id'],
    );
    _require(
      snapshot.revisionId.value == row['revision_id'] &&
          snapshot.parentRevisionId?.value == row['parent_revision_id'],
    );
    _require(snapshot.isDeleted == (snapshot.deletionKind != null));
    _require(row['created_at_utc'] == snapshot.modifiedAtUtc.toIso8601String());
    final details = row['details_json'] as String?;
    if (details != null) {
      final data = jsonDecode(details) as DataRow;
      for (final table in entryDetails) {
        for (final child in data[table] as List) {
          _require(child['event_id'] == event['id']);
          // A competing snapshot can be displayed and chosen independently of today's live rows. Its dated details must be readable before we accept the file.
          if (table == 'event_interruptions') {
            interruptionFromRow(child as DataRow);
          }
          if (table == 'event_stages') instantFromRow(child as DataRow, 'at');
          if (table == 'question_answers') {
            _require(
              heads.contains(('questions', child['question_id'] as String)),
            );
          }
          if (table == 'event_tag_links') {
            _require(heads.contains(('tags', child['tag_id'] as String)));
          }
        }
      }
      _require(jsonDecode(data['additional_data'] as String) is DataRow);
    }
    if (event['revision_id'] == row['revision_id']) {
      current.add(snapshot.id.value);
      _require(
        jsonEncode(eventFromRow(event).toJson()) ==
            jsonEncode(snapshot.toJson()),
      );
      _require(details == revisionDetails(db, snapshot.id.value));
    }
  }
  _require(current.length == events.length);
  for (final link in db.select('SELECT * FROM event_session_links')) {
    _require(
      events[link['earlier_event_id']]!['person_id'] ==
          events[link['later_event_id']]!['person_id'],
    );
  }
  for (final table in _tables(db)) {
    for (final row in db.select('SELECT * FROM $table')) {
      for (final column in row.keys) {
        final value = row[column];
        if (column == 'id' || column.endsWith('_id')) {
          if (value != null) _require((value as String).trim().isNotEmpty);
        } else if (column.endsWith('_utc') && value != null) {
          final time = DateTime.parse(value as String);
          _require(time.isUtc && time.toIso8601String() == value);
        } else if (column.endsWith('_offset_minutes')) {
          final prefix = column.substring(
            0,
            column.length - '_offset_minutes'.length,
          );
          _require((value == null) == (row['${prefix}_utc'] == null));
          if (value != null) _require((value as int).abs() <= 14 * 60);
        }
      }
      if (table == 'event_stages' || table == 'event_interruptions') {
        StageSource.values.byName(row['source'] as String);
      }
      if (table == 'light_observations') observationFromRow(row);
    }
  }
}

RevisionGraph revisionGraph(List<Row> rows, Object? Function(Row) owner) {
  final byId = {for (final row in rows) row['revision_id']: row};
  final links = <String, List<String>>{};
  for (final row in rows) {
    final primary = row['parent_revision_id'] as String?;
    final second = row.containsKey('second_parent_id')
        ? row['second_parent_id'] as String?
        : null;
    _require(second == null || primary != null);
    final parents = <String>[?primary, ?second];
    for (final parent in parents) {
      _require(byId.containsKey(parent) && owner(byId[parent]!) == owner(row));
    }
    links[row['revision_id'] as String] = parents;
  }
  return RevisionGraph(links);
}
