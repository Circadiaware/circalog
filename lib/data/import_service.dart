import 'dart:convert';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../domain/ids.dart';
import '../domain/person.dart';
import 'export_service.dart';
import 'mapping.dart';
import 'schema.dart';

final class ReviewRequired implements Exception {
  const ReviewRequired(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef ImportCounts = ({
  int newOwners,
  int newEvents,
  int updatedEvents,
  int newDefinitions,
  int updatedDefinitions,
  int newObservations,
  int newLinks,
  int newQuestionLinks,
  int newVersions,
  int newOperations,
  int conflicts,
});

extension ImportChanges on ImportCounts {
  bool get hasChanges =>
      newOwners +
          newEvents +
          updatedEvents +
          newDefinitions +
          updatedDefinitions +
          newObservations +
          newLinks +
          newQuestionLinks +
          newVersions +
          newOperations +
          conflicts >
      0;
}

typedef Difference = ({String title, String local, String incoming});

// data_version detects other connections; total_changes detects this connection's own commits (and conservatively refuses after a rollback). Both are meaningful only on the exact connection that staged the review.
typedef DiaryStamp = (int, int);
DiaryStamp diaryStamp(Database db) => (
  db.select('PRAGMA data_version').single.values.single as int,
  db.select('SELECT total_changes()').single.values.single as int,
);
void checkDiary(Database db, DiaryStamp expected) {
  if (diaryStamp(db) != expected) {
    throw const ReviewRequired(
      'This diary changed. Open the file again and review the new preview.',
    );
  }
}

final class ImportService {
  ImportService(this._db);
  final Database _db;
  bool get hasRecovery =>
      _db.select('SELECT 1 FROM import_recovery').isNotEmpty;

  PortableSnapshot? get recovery {
    final row = _db.select('SELECT snapshot FROM import_recovery').firstOrNull;
    return row == null
        ? null
        : PortableSnapshot.verify(row['snapshot'] as Uint8List);
  }

  StagedImport stage(Uint8List bytes) {
    final file = PortableSnapshot.verify(bytes);
    final stamp = diaryStamp(_db);
    final people = _db
        .select('SELECT * FROM persons ORDER BY created_at_utc,id')
        .map(personFromRow)
        .toList();
    return file.read((source) {
      final owners = source
          .select('SELECT * FROM persons ORDER BY created_at_utc,id')
          .map(personFromRow);
      final warnings = <String>[];
      final missing = source
          .select(
            '''SELECT count(*) FROM events WHERE start_zone IS NULL OR (end_utc IS NOT NULL AND end_zone IS NULL)''',
          )
          .single
          .values
          .single;
      if (missing != 0) {
        warnings.add(
          '$missing entries lack a named time zone. Recorded offsets will be kept.',
        );
      }
      final outside = source
          .select(
            '''SELECT count(*) FROM event_interruptions i JOIN events e ON i.event_id=e.id
        WHERE i.start_utc < e.start_utc OR i.end_utc > e.end_utc OR i.start_utc > e.end_utc''',
          )
          .single
          .values
          .single;
      if (outside != 0) {
        warnings.add(
          '$outside gaps fall outside the entry. Their original times will be kept.',
        );
      }
      final deleted = source
          .select(
            'SELECT count(*) FROM events WHERE deleted_at_utc IS NOT NULL',
          )
          .single
          .values
          .single;
      if (deleted != 0) {
        warnings.add(
          '$deleted deletion markers in this file. Newer deletions can hide entries.',
        );
      }
      for (final row in source.select('''
        SELECT prior.snapshot_json FROM definition_revisions marker
        JOIN definition_revisions prior ON prior.revision_id=marker.parent_revision_id
        WHERE marker.family='questions' AND marker.state='head'
          AND marker.snapshot_json IS NULL AND prior.snapshot_json IS NOT NULL
      ''')) {
        final prompt = jsonDecode(row['snapshot_json'] as String)['prompt'];
        warnings.add('Question deleted in this file: $prompt');
      }
      return StagedImport._(
        _db,
        stamp,
        file,
        List.unmodifiable(owners),
        List.unmodifiable(people),
        List.unmodifiable(warnings),
      );
    });
  }

  List<Difference> get conflicts => _differences(_db);
}

final class StagedImport {
  StagedImport._(
    this._db,
    this._stampAtReview,
    this.file,
    this.owners,
    this.localPeople,
    this.warnings,
  );
  final Database _db;
  final DiaryStamp _stampAtReview;
  final PortableSnapshot file;
  final List<Person> owners, localPeople;
  final List<String> warnings;

  /// A missing choice is not consent. An explicit null means keep separate using the original stable ID.
  ImportPreview importPreview(Map<PersonId, PersonId?> choices) {
    checkDiary(_db, _stampAtReview);
    if (choices.length != owners.length ||
        owners.any((p) => !choices.containsKey(p.id))) {
      throw const ReviewRequired('Choose a destination for each person.');
    }
    final mapping = <String, String>{};
    final localIds = localPeople.map((p) => p.id).toSet();
    for (final owner in owners) {
      final id = owner.id;
      final target = choices[id];
      final previous = _db.select(
        'SELECT person_id FROM owner_mappings WHERE source_id=?',
        [id.value],
      ).firstOrNull?['person_id'];
      if ((target == null && localIds.contains(id)) ||
          (target != null && !localIds.contains(target)) ||
          (localIds.contains(id) && target != id) ||
          (previous != null && previous != target?.value)) {
        throw const ReviewRequired(
          'This identity is already linked or unavailable. Choose its existing profile.',
        );
      }
      mapping[id.value] = (target ?? id).value;
    }
    if (mapping.values.toSet().length != mapping.length) {
      throw const ReviewRequired(
        'Choose a different destination for each person.',
      );
    }
    // Exercise the same constraints and revision decisions on a disposable database. A cancelled preview never touches live rows, pending changes, or the previous recovery.
    final copy = sqlite3.copyIntoMemory(_db);
    try {
      copy.execute('PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY');
      final before = _differences(copy).toSet();
      final result = file.read((source) => _Merge(copy, source, mapping).run());
      final differences = _differences(copy)
          .where((d) => !before.contains(d))
          .toList();
      checkDiary(_db, _stampAtReview);
      return ImportPreview._(
        this,
        Map.unmodifiable(mapping),
        result,
        List.unmodifiable(differences),
      );
    } on SqliteException {
      throw const ReviewRequired(
        'Some records cannot be combined safely. Check the owners or choose another file.',
      );
    } finally {
      copy.close();
    }
  }
}

final class ImportPreview {
  ImportPreview._(this.stage, this.mapping, this.counts, this.differences);
  final StagedImport stage;
  final Map<String, String> mapping;
  final ImportCounts counts;
  final List<Difference> differences;
  bool _spent = false;
  void cancel() {
    _spent = true;
  }

  void importApply({void Function()? beforeCommit}) {
    if (_spent) {
      throw const ReviewRequired('Review the file again before importing.');
    }
    _spent = true;
    final db = stage._db;
    transaction(db, () {
      checkDiary(db, stage._stampAtReview);
      if (!counts.hasChanges) return;
      final copy = ExportService(db)
          .snapshotInTransaction(ExportScope.household);
      // Store the verified pre-image in the same durable transaction as the merge. A power loss keeps either the old pair or the new pair, never a partial file.
      db.execute('INSERT OR REPLACE INTO import_recovery VALUES (1,?)', [
        copy.bytes,
      ]);
      final actual = stage.file.read(
        (source) => _Merge(db, source, mapping).run(),
      );
      if (actual != counts) {
        throw const ReviewRequired(
          'The preview changed. Review the file again.',
        );
      }
      beforeCommit?.call();
    }, write: true);
  }
}

void _compatible(bool condition) {
  if (!condition) {
    throw const ReviewRequired(
      'A saved ID refers to different data. Check the owners and choose the matching file.',
    );
  }
}

/// Never derive priority from device clocks. Repeating a known fork has no effect, even when its timestamp is newer.
bool _descends(String head, String prior, Map<Object?, Object?> parents) {
  Object? cursor = head;
  while (cursor != null) {
    if (cursor == prior) return true;
    cursor = parents[cursor];
  }
  return false;
}

void _replace(Database db, String table, DataRow row) {
  final columns = row.keys.where((k) => k != 'id');
  db.execute(
    'UPDATE $table SET ${columns.map((k) => '$k=?').join(',')} WHERE id=?',
    [for (final key in columns) row[key], row['id']],
  );
}

class _Merge {
  _Merge(this.db, this.source, this.mapping);
  final Database db, source;
  final Map<String, String> mapping;
  int newOwners = 0,
      newEvents = 0,
      updatedEvents = 0,
      newDefinitions = 0,
      updatedDefinitions = 0,
      newObservations = 0,
      newLinks = 0,
      newVersions = 0,
      newOperations = 0,
      conflicts = 0;
  final _remove = <({String table, String id, String head, String? prior})>[];

  ImportCounts run() {
    _people();
    _definitions();
    _events();
    final newQuestionLinks = rememberSharedQuestions(
      db,
      source,
      mapping: mapping,
    );
    for (final deletion in _remove) {
      final (:table, :id, :head, :prior) = deletion;
      // Only after merging entries do we know whether the deletion would cascade into a surviving answer. Retain the tombstone as a competing version in that case.
      if (table == 'questions' &&
          db.select(
            'SELECT 1 FROM question_answers WHERE question_id=? LIMIT 1',
            [id],
          ).isNotEmpty) {
        _conflict(head);
        continue;
      }
      _advanceDefinition(head, prior);
      db.execute('DELETE FROM $table WHERE id=?', [id]);
    }
    newOperations = _independent('operations', 'operation_id');
    newLinks = _independent('event_session_links', 'id');
    newObservations = _independent('light_observations', 'id');
    _compatible(db.select('PRAGMA foreign_key_check').isEmpty);
    return (
      newOwners: newOwners,
      newEvents: newEvents,
      updatedEvents: updatedEvents,
      newDefinitions: newDefinitions,
      updatedDefinitions: updatedDefinitions,
      newObservations: newObservations,
      newLinks: newLinks,
      newQuestionLinks: newQuestionLinks,
      newVersions: newVersions,
      newOperations: newOperations,
      conflicts: conflicts,
    );
  }

  void _people() {
    for (final owner in source.select('SELECT * FROM persons')) {
      final id = owner['id'] as String;
      final mapped = mapping[id]!;
      if (db.select('SELECT 1 FROM persons WHERE id=?', [mapped]).isEmpty) {
        _compatible(mapped == id);
        insertRow(db, 'persons', owner);
        newOwners++;
      }
      if (mapped != id) {
        db.execute('INSERT OR IGNORE INTO owner_mappings VALUES (?,?)', [
          id,
          mapped,
        ]);
      }
    }
  }

  void _definitions() {
    // Choosing all owners in a household is not approval to rename a shared type or change another person's questions. Only a sole, explicitly mapped participant can accept a successor without separate review.
    final people = db.select('SELECT id FROM persons LIMIT 2');
    final otherPeople =
        people.length > 1 ||
        (people.isNotEmpty && !mapping.containsValue(people.single['id']));
    final rows = source.select('SELECT * FROM definition_revisions');
    final parents = {
      for (final row in rows) row['revision_id']: row['parent_revision_id'],
    };
    final incoming = <String>{};
    for (final row in rows) {
      final id = row['revision_id'] as String;
      final old = db.select(
        'SELECT * FROM definition_revisions WHERE revision_id=?',
        [id],
      ).firstOrNull;
      if (old != null) {
        _compatible(
          old['family'] == row['family'] &&
              old['definition_id'] == row['definition_id'] &&
              old['parent_revision_id'] == row['parent_revision_id'],
        );
        if (old['snapshot_json'] != row['snapshot_json']) {
          // Each factory installation writes its own creation timestamp for the same two templates.
          _compatible(
            id == 'seed-v1:${row['definition_id']}' &&
                row['family'] == 'event_types',
          );
          DataRow template(DataRow record) =>
              (jsonDecode(record['snapshot_json'] as String) as DataRow)
                ..remove('created_at_utc');
          _compatible(jsonEncode(template(old)) == jsonEncode(template(row)));
        }
        continue;
      }
      incoming.add(id);
      insertRow(db, 'definition_revisions', {
        ...row,
        'state': row['state'] == 'conflict' ? 'conflict' : 'history',
      });
      newVersions++;
      if (row['state'] == 'conflict') conflicts++;
    }
    for (final row in rows.where(
      (r) => r['state'] == 'head' && incoming.contains(r['revision_id']),
    )) {
      final table = row['family'] as String;
      final id = row['definition_id'] as String;
      final head = row['revision_id'] as String;
      final old = db.select(
        "SELECT * FROM definition_revisions WHERE family=? AND definition_id=? AND state='head'",
        [table, id],
      ).firstOrNull;
      final next = source.select('SELECT * FROM $table WHERE id=?', [
        id,
      ]).firstOrNull;
      final local = db.select('SELECT * FROM $table WHERE id=?', [
        id,
      ]).firstOrNull;
      if (old != null &&
          (otherPeople ||
              !_descends(head, old['revision_id'] as String, parents) ||
              (table == 'event_types' && next?['kind'] != local?['kind']) ||
              (local == null && next != null))) {
        _conflict(head);
        continue;
      }
      final prior = old?['revision_id'] as String?;
      if (next == null) {
        _remove.add((table: table, id: id, head: head, prior: prior));
        continue;
      }
      _advanceDefinition(head, prior);
      if (local == null) {
        insertRow(db, table, next);
      } else {
        _replace(db, table, next);
      }
    }
  }

  void _advanceDefinition(String head, String? prior) {
    if (prior == null) {
      newDefinitions++;
    } else {
      updatedDefinitions++;
      db.execute(
        "UPDATE definition_revisions SET state='history' WHERE revision_id=?",
        [prior],
      );
    }
    db.execute(
      "UPDATE definition_revisions SET state='head' WHERE revision_id=?",
      [head],
    );
  }

  void _conflict(String revision) {
    db.execute(
      "UPDATE definition_revisions SET state='conflict' WHERE revision_id=? AND state='history'",
      [revision],
    );
    conflicts += db.updatedRows;
  }

  void _events() {
    // A type can already be in local history without being the current definition. Reusing the ID alone could turn an open interval into a completed instant.
    for (final type in source.select(
      'SELECT id,kind FROM event_types WHERE id IN (SELECT type_id FROM events)',
    )) {
      final local = db.select('SELECT kind FROM event_types WHERE id=?', [
        type['id'],
      ]).firstOrNull;
      if (local?['kind'] != type['kind']) {
        throw const ReviewRequired(
          'An entry type is an interval in one diary and an instant in the other. Check the type settings or import into a separate installation.',
        );
      }
    }
    final revisions = source.select('SELECT * FROM event_revisions');
    final parents = {
      for (final row in revisions)
        row['revision_id']: row['parent_revision_id'],
    };
    final leaves = parents.keys.toSet()..removeAll(parents.values);
    final changed = <String>{};
    final current = <String>{};
    for (final row in source.select('SELECT * FROM events')) {
      final id = row['id'] as String;
      final owner = mapping[row['person_id']]!;
      final next = {...row, 'person_id': owner};
      final old = db.select('SELECT * FROM events WHERE id=?', [
        id,
      ]).firstOrNull;
      final head = row['revision_id'] as String;
      if (old == null) {
        insertRow(db, 'events', next);
        newEvents++;
      } else {
        _compatible(
          old['person_id'] == owner && old['type_id'] == row['type_id'],
        );
        if (db.select('SELECT 1 FROM event_revisions WHERE revision_id=?', [
          head,
        ]).isNotEmpty) {
          continue;
        }
        if (!_descends(head, old['revision_id'] as String, parents)) continue;
        // Even a deliberate restore elsewhere is a review decision here. Preserve its version without making a deleted entry visible again.
        if (old['deleted_at_utc'] != null && row['deleted_at_utc'] == null) {
          continue;
        }
        _replace(db, 'events', next);
        updatedEvents++;
        for (final table in [...entryDetails, 'held_answers']) {
          db.execute('DELETE FROM $table WHERE event_id=?', [id]);
        }
      }
      changed.add(id);
      current.add(head);
    }
    for (final row in revisions) {
      final revision = row['revision_id'];
      final event = jsonDecode(row['snapshot_json'] as String) as DataRow;
      event['personId'] = mapping[event['personId']]!;
      final mapped = {...row, 'snapshot_json': jsonEncode(event)};
      final prior = db.select(
        'SELECT * FROM event_revisions WHERE revision_id=?',
        [revision],
      ).firstOrNull;
      if (prior != null) {
        _compatible(jsonEncode(prior) == jsonEncode(mapped));
        continue;
      }
      insertRow(db, 'event_revisions', mapped);
      db.execute(
        "INSERT INTO change_log(event_id,revision_id,changed_at_utc,kind) VALUES (?,?,?,'import')",
        [row['event_id'], revision, row['created_at_utc']],
      );
      newVersions++;
      if (leaves.contains(revision) && !current.contains(revision)) {
        conflicts++;
        // In the reverse direction the local tombstone stays in use. The question can already be in history, but a newly arrived competing answer makes that version relevant for review again.
        final details = row['details_json'] as String?;
        if (details == null) continue;
        for (final answer in jsonDecode(details)['question_answers'] as List) {
          _competingPrompt(answer['question_id'] as String);
        }
      }
    }
    for (final table in [
      ...entryDetails,
      if (source.userVersion >= 12) 'held_answers',
    ]) {
      for (final row in source.select('SELECT * FROM $table')) {
        if (!changed.contains(row['event_id'])) continue;
        if (table == 'question_answers' || table == 'held_answers') {
          _placeAnswer(row);
        } else {
          insertRow(db, table, row);
        }
      }
    }
  }

  String? _competingPrompt(String id, {String? archived}) {
    if (db.select('SELECT 1 FROM questions WHERE id=?', [id]).isNotEmpty) {
      return null;
    }
    final prompt =
        archived ??
        source.select(
          "SELECT revision_id FROM definition_revisions WHERE family='questions' AND definition_id=? AND state='head' AND snapshot_json IS NOT NULL",
          [id],
        ).firstOrNull?['revision_id'];
    if (prompt == null) return null;
    _conflict(prompt as String);
    return prompt;
  }

  // A new event and an uncontested successor both need a complete current projection. Keep the original cells, but bind an orphaned answer to the archived prompt instead of reviving it in the editor.
  void _placeAnswer(DataRow row) {
    final answer = {...row};
    final prompt = _competingPrompt(
      answer['question_id'] as String,
      archived: answer.remove('prompt_revision_id') as String?,
    );
    if (prompt == null) {
      insertRow(db, 'question_answers', answer);
      return;
    }
    insertRow(db, 'held_answers', {...answer, 'prompt_revision_id': prompt});
  }

  int _independent(String table, String key) {
    var count = 0;
    for (final row in source.select('SELECT * FROM $table')) {
      final data = {
        ...row,
        if (table == 'light_observations')
          'person_id': mapping[row['person_id']]!,
      };
      final old = db.select('SELECT * FROM $table WHERE $key=?', [
        row[key],
      ]).firstOrNull;
      if (old == null) {
        // Two devices can link the same sessions independently. Keep the existing link ID and timestamp, as for a local retry. Each operation has its own receipt on the earlier event. A reused ID must still match exactly below.
        if (table == 'event_session_links' &&
            db.select(
              'SELECT 1 FROM event_session_links WHERE earlier_event_id=? AND later_event_id=?',
              [row['earlier_event_id'], row['later_event_id']],
            ).isNotEmpty) {
          continue;
        }
        insertRow(db, table, data);
        count++;
      } else {
        _compatible(jsonEncode(old) == jsonEncode(data));
      }
    }
    return count;
  }
}

List<Difference> _differences(Database db) {
  final result = <Difference>[];
  final prompts = {
    for (final row in db.select('SELECT id,prompt FROM questions'))
      row['id']: row['prompt'],
  };
  for (final row in db.select('''
    SELECT p.display_name,t.name, live.snapshot_json AS saved,live.details_json AS details,
      fork.snapshot_json AS incoming,fork.details_json AS other
    FROM events e JOIN persons p ON p.id=e.person_id JOIN event_types t ON t.id=e.type_id
    JOIN event_revisions live ON live.revision_id=e.revision_id
    JOIN event_revisions fork ON fork.event_id=e.id AND fork.revision_id<>e.revision_id
    WHERE NOT EXISTS (SELECT 1 FROM event_revisions child WHERE child.parent_revision_id=fork.revision_id)
  ''')) {
    String describe(String snapshot, String details) {
      final event = jsonDecode(row[snapshot] as String);
      final raw = row[details] as String?;
      final answers = raw == null
          ? null
          : jsonDecode(raw)['question_answers'] as List;
      final summary = answers == null
          ? 'Earlier answer details unavailable'
          : answers.isEmpty
          ? 'No answers'
          : answers
                .map(
                  (a) =>
                      '${prompts[a['question_id']] ?? a['question_id']} → ${a['value']}',
                )
                .join('\n');
      return '${event['deletedAtUtc'] == null ? 'Entry' : 'deleted'} · ${event['start']['utc']} · ${event['note'] ?? ''}\n$summary\n${row[snapshot]}\n${raw ?? ''}';
    }

    result.add((
      title: "${row['display_name']} · ${row['name']}",
      local: describe('saved', 'details'),
      incoming: describe('incoming', 'other'),
    ));
  }
  for (final row in db.select('''
    SELECT a.family,a.definition_id,b.revision_id,a.snapshot_json AS saved,b.snapshot_json AS incoming
    FROM definition_revisions a JOIN definition_revisions b
      ON a.family=b.family AND a.definition_id=b.definition_id
    WHERE a.state='head' AND b.state='conflict'
  ''')) {
    final question = row['saved'] ?? row['incoming'];
    String describe(String side) {
      final raw = row[side] as String?;
      if (raw == null) return 'deleted';
      if (row['family'] != 'questions' ||
          (row['saved'] != null && row['incoming'] != null)) {
        return raw;
      }
      final held = side == 'incoming';
      final prompt = jsonDecode(raw)['prompt'];
      final answers = db.select(
        '''
        SELECT p.display_name,t.name,e.start_utc,a.value FROM ${held ? 'held_answers' : 'question_answers'} a
        JOIN events e ON e.id=a.event_id JOIN persons p ON p.id=e.person_id JOIN event_types t ON t.id=e.type_id
        WHERE a.question_id=? ${held ? 'AND a.prompt_revision_id=?' : ''}
        ORDER BY e.start_utc,e.id
      ''',
        [row['definition_id'], if (held) row['revision_id']],
      );
      return [
        for (final a in answers)
          "${a['display_name']} · ${a['name']} · ${a['start_utc']} · $prompt → ${a['value']}",
        raw,
      ].join('\n');
    }

    result.add((
      title: row['family'] == 'questions' && question != null
          ? 'Shared question · ${jsonDecode(question as String)['prompt']}'
          : 'Shared definition · ${row['family']}',
      local: describe('saved'),
      incoming: describe('incoming'),
    ));
  }
  return result;
}
