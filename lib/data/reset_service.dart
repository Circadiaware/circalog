import 'package:sqlite3/sqlite3.dart';

import '../domain/ids.dart';
import '../domain/person.dart';
import 'export_service.dart';
import 'import_service.dart';
import 'mapping.dart';
import 'schema.dart';
import 'settings_store.dart';

sealed class ResetRequest {
  const ResetRequest();
}

final class ResetPersonOnDevice extends ResetRequest {
  const ResetPersonOnDevice(this.id);
  final PersonId id;
}

final class FullLocalReset extends ResetRequest {
  const FullLocalReset();
}

final class ResetService {
  ResetService(this._db);
  final Database _db;

  ResetReview review(ResetRequest request) {
    final stamp = diaryStamp(_db);
    final people = _db
        .select('SELECT * FROM persons')
        .map(personFromRow)
        .toList();
    Person? person;
    final optional = <DefinitionKey, String>{};
    final retained = <String>{};
    final historical = <String>{};
    if (request is ResetPersonOnDevice) {
      person = people.where((p) => p.id == request.id).firstOrNull;
      if (person == null) {
        throw const ReviewRequired('Choose a person still on this device.');
      }
      final protected = _protected(_db, request.id.value);
      void describe(Database db, Set<DefinitionKey> keys) {
        for (final row in db.select(
          'SELECT * FROM definition_revisions WHERE snapshot_json IS NOT NULL',
        )) {
          final key = (row['family'] as String, row['definition_id'] as String);
          if (!keys.contains(key) ||
              row['revision_id'] == 'seed-v1:${key.$2}') {
            continue;
          }
          (row['state'] == 'head' ? retained : historical).add(
            revisionLabel(row),
          );
        }
      }

      describe(_db, protected);
      // The recovery copy can contain a different protocol, including earlier names absent from the current diary.
      ImportService(_db).recovery?.read((source) {
        if (source.select('SELECT 1 FROM persons WHERE id=?', [
          request.id.value,
        ]).isNotEmpty) {
          describe(source, _protected(source, request.id.value));
        }
      });
      for (final family in definitionTables) {
        for (final row in _db.select('SELECT * FROM $family')) {
          final key = (family, row['id'] as String);
          if (!protected.contains(key)) {
            optional[key] = definitionLabel(row);
          }
        }
      }
    }
    checkDiary(_db, stamp);
    return ResetReview._(
      _db,
      stamp,
      request,
      person,
      List.unmodifiable(people),
      Map.unmodifiable(optional),
      List.unmodifiable(retained),
      List.unmodifiable(historical),
    );
  }
}

/// Keep dependencies of other diaries (including their revision history) and unchanged factory templates. Never infer approval from a custom name.
Set<DefinitionKey> _protected(
  Database db,
  String id, {
  bool includeSeeds = true,
}) {
  final keys = <DefinitionKey>{};
  for (final row in db.select('SELECT id FROM persons WHERE id<>?', [id])) {
    keys.addAll(referencedDefinitions(db, row['id'] as String));
  }
  if (!includeSeeds) return keys;
  for (final type in defaultEventTypes) {
    if (db.select(
      "SELECT 1 FROM definition_revisions WHERE family='event_types' AND definition_id=? AND state='head' AND revision_id=?",
      [type.id.value, 'seed-v1:${type.id.value}'],
    ).isNotEmpty) {
      keys.add(('event_types', type.id.value));
    }
  }
  return keys;
}

void _forget(Database db, String id, Set<DefinitionKey> approved) {
  db.execute('DELETE FROM events WHERE person_id=?', [id]);
  db.execute('DELETE FROM persons WHERE id=?', [id]);
  final required = _protected(db, id, includeSeeds: false);
  for (final row in db.select(
    "SELECT family,definition_id FROM definition_revisions WHERE state='head'",
  )) {
    final key = (row['family'] as String, row['definition_id'] as String);
    if (required.contains(key)) continue;
    if (!definitionTables.contains(key.$1)) {
      throw StateError('Unknown definition');
    }
    // Approval covers only the displayed template. A formerly personal label or isolated variant must not follow the next participant.
    final seed =
        key.$1 == 'event_types' &&
        db.select(
          "SELECT 1 FROM definition_revisions WHERE revision_id=? AND state='head'",
          ['seed-v1:${key.$2}'],
        ).isNotEmpty;
    final keep = seed || approved.contains(key);
    if (!keep) db.execute('DELETE FROM ${key.$1} WHERE id=?', [key.$2]);
    db.execute(
      'DELETE FROM definition_revisions WHERE family=? AND definition_id=?',
      [key.$1, key.$2],
    );
    if (keep) recordDefinition(db, key.$1, key.$2);
  }
}

final class ResetReview {
  ResetReview._(
    this._db,
    this._stamp,
    this.request,
    this.person,
    this.people,
    this.optional,
    this.retained,
    this.historical,
  );
  final Database _db;
  DiaryStamp _stamp;
  final ResetRequest request;
  final Person? person;
  final List<Person> people;
  final Map<DefinitionKey, String> optional;
  final List<String> retained, historical;

  // A separate backup can add links for the selected scope even if the reset is cancelled. Never refresh the consent stamp over someone else's intervening edit.
  void recordBackup(PortableSnapshot file) {
    _stamp = transaction(_db, () {
      checkDiary(_db, _stamp);
      file.read((out) {
        final target = person;
        if (target == null
            ? file.scope != ExportScope.household
            : file.scope != ExportScope.person ||
                  out.select('SELECT id FROM persons').single['id'] !=
                      target.id.value) {
          throw const ReviewRequired('Review the backup owner again.');
        }
        rememberSharedQuestions(_db, out);
      });
      return diaryStamp(_db);
    }, write: true);
  }

  PortableSnapshot backup() {
    checkDiary(_db, _stamp);
    return ExportService(_db).exportSnapshot(
      person == null ? ExportScope.household : ExportScope.person,
      personId: person?.id,
      preview: true,
    );
  }

  /// Always rebuild mixed recovery files into clean pages. A blanket drop would destroy another participant's recovery; row deletion alone would leave old bytes in the file.
  void _redactRecovery(String id) {
    final recovery = ImportService(_db).recovery;
    if (recovery == null) return;
    final remaining = recovery.read((source) {
      if (source.select('SELECT 1 FROM persons WHERE id=?', [id]).isEmpty) {
        return recovery;
      }
      if (recovery.counts['persons'] == 1) return null;
      final copy = sqlite3.copyIntoMemory(source);
      try {
        copy.execute('PRAGMA foreign_keys=ON');
        _forget(copy, id, {});
        return transaction(
          copy,
          () =>
              ExportService(copy).snapshotInTransaction(ExportScope.household),
        );
      } finally {
        copy.close();
      }
    });
    if (remaining == null) {
      _db.execute('DELETE FROM import_recovery');
    } else {
      _db.execute('UPDATE import_recovery SET snapshot=?', [remaining.bytes]);
    }
  }

  Person? confirm({
    Set<DefinitionKey> approved = const {},
    bool approveHistory = false,
  }) {
    final result = transaction(_db, () {
      checkDiary(_db, _stamp);
      if (historical.isNotEmpty && !approveHistory) {
        throw const ReviewRequired(
          'Review the shared history before resetting.',
        );
      }
      if (!optional.keys.toSet().containsAll(approved)) {
        throw const ReviewRequired('Review the study definitions again.');
      }
      final target = person;
      if (target == null) {
        _db.execute('''
          DELETE FROM events;
          DELETE FROM persons;
          DELETE FROM definition_revisions;
          DELETE FROM event_types;
          DELETE FROM questions;
          DELETE FROM tags;
          DELETE FROM import_recovery;
          DELETE FROM app_settings;
          DELETE FROM schema_meta;
          DELETE FROM sqlite_sequence WHERE name='change_log';
        ''');
        return null;
      }
      final id = target.id.value;
      _redactRecovery(id);
      _forget(_db, id, approved);
      _db.execute('DELETE FROM schema_meta WHERE key=?', [seedTypesMarker]);
      final settings = SettingsStore(_db);
      settings.remove('graph_view_$id');
      final fresh = Person(
        id: PersonId(newId()),
        displayName: 'New participant',
      );
      _db.execute('INSERT INTO persons VALUES (?,?,?)', [
        fresh.id.value,
        fresh.displayName,
        DateTime.now().toUtc().toIso8601String(),
      ]);
      _db.execute('UPDATE schema_meta SET value=? WHERE key=? AND value=?', [
        fresh.id.value,
        seedPersonMarker,
        id,
      ]);
      if (settings.selectedPerson == target.id) {
        settings.selectedPerson = fresh.id;
      }
      return fresh;
    }, write: true);
    // The logical reset is committed. A concurrent reader may delay recycling older WAL frames; this is not a physical erasure guarantee.
    try {
      _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    } on SqliteException {
      /* A later checkpoint can reclaim the frames. */
    }
    return result;
  }
}
