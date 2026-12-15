part of 'import_service.dart';

enum VersionChoice { local, incoming }

/// One comparison, bound to the exact database state that was displayed. A changed head, reset or intervening import invalidates the choice.
final class ConflictReview {
  ConflictReview._(this._db, this.item) : _stamp = diaryStamp(_db) {
    final family = item.family;
    final rows = family == null
        ? _db.select('SELECT * FROM event_revisions WHERE event_id=?', [
            item.recordId,
          ])
        : _db.select(
            'SELECT * FROM definition_revisions WHERE family=? AND definition_id=?',
            [family, item.recordId],
          );
    _versions = {for (final row in rows) row['revision_id'] as String: row};
    final graph = revisionGraph(rows, (_) => item.recordId);
    previousId = graph.commonAncestor(item.localId, item.incomingId);
    if (family == null) {
      final saved = _db.select(
        'SELECT value,occurrence_utc FROM conflict_drafts WHERE revision_id=?',
        [item.incomingId],
      ).firstOrNull;
      _draft = saved?['value'] as String?;
      final utc = saved?['occurrence_utc'] as String?;
      if (utc != null) _occurrence = DateTime.parse(utc);
    }
  }

  final Database _db;
  final Difference item;
  DiaryStamp _stamp;
  late final Map<String, Row> _versions;
  late final String? previousId;
  String? _draft;
  String? get draft => _draft;
  DateTime? _occurrence;
  DateTime? get draftOccurrence => _occurrence;
  String? get previous => _versions[previousId]?['snapshot_json'] as String?;
  String? get previousDetails {
    if (item.family != null) return null;
    return _versions[previousId]?['details_json'] as String?;
  }

  EventRecord? get previousEvent =>
      previousId == null ? null : _event(previousId!);
  EventRecord? get localEvent => _event(item.localId);
  EventRecord? get incomingEvent => _event(item.incomingId);

  EventRecord? _event(String id) => item.family == null
      ? EventRecord.fromJson(
          jsonDecode(_versions[id]!['snapshot_json'] as String) as DataRow,
        )
      : null;

  String _id(VersionChoice choice) =>
      choice == VersionChoice.local ? item.localId : item.incomingId;
  String? details(VersionChoice choice) =>
      _versions[_id(choice)]!['details_json'] as String?;
  String? definition(VersionChoice choice) =>
      _versions[_id(choice)]!['snapshot_json'] as String?;

  List<Interruption> interruptions(String? raw) => raw == null
      ? []
      : [
          for (final row in jsonDecode(raw)['event_interruptions'] as List)
            interruptionFromRow(row as DataRow),
        ];

  /// Never substitute the live entry's related records for a competing version.
  String describeDetails(String? raw) {
    if (raw == null) return 'Earlier details unavailable';
    final data = jsonDecode(raw) as DataRow;
    final answers = data['question_answers'] as List;
    String label(String family, String column, String id) {
      final row = _db.select('SELECT $column FROM $family WHERE id=?', [
        id,
      ]).firstOrNull;
      if (row != null) return row[column] as String;
      final archived = _db.select(
        '''
        SELECT DISTINCT snapshot_json FROM definition_revisions WHERE family=? AND definition_id=? AND snapshot_json IS NOT NULL
      ''',
        [family, id],
      );
      return archived.length == 1
          ? jsonDecode(archived.single['snapshot_json'] as String)[column]
                as String
          : id;
    }

    return [
      for (final tag in data['event_tag_links'] as List)
        '#${label('tags', 'name', tag['tag_id'] as String)}',
      for (final link in data['event_links'] as List)
        '${link['label']} · ${link['url']}',
      for (final answer in answers)
        '${label('questions', 'prompt', answer['question_id'] as String)} → ${answer['value']}',
      if (answers.isEmpty) 'No answers',
      if (data['additional_data'] != '{}')
        'Other data: ${data['additional_data']}',
    ].join('\n');
  }

  void _check() {
    if (diaryStamp(_db) != _stamp) {
      throw const ReviewRequired(
        'The diary changed. Reopen Review conflicts to compare the latest versions.',
      );
    }
  }

  void saveDraft(String value, {DateTime? occurrence, bool retry = false}) {
    if (item.family != null) {
      throw StateError('Only entries have a time draft.');
    }
    _stamp = transaction(_db, () {
      if (retry && diaryStamp(_db) != _stamp) {
        // An unrelated write can invalidate the screen. Recheck both versions and the last saved draft under the write lock before accepting an explicit retry.
        final current = _differences(_db).contains(item)
            ? ConflictReview._(_db, item)
            : null;
        if (current == null ||
            current.draft != _draft ||
            current.draftOccurrence != _occurrence) {
          throw const ReviewRequired(
            'The comparison or saved draft changed. Reopen Review conflicts to see the latest versions.',
          );
        }
      } else {
        _check();
      }
      _db.execute('INSERT OR REPLACE INTO conflict_drafts VALUES (?,?,?)', [
        item.incomingId,
        value,
        occurrence?.toUtc().toIso8601String(),
      ]);
      return diaryStamp(_db);
    }, write: true);
    _draft = value;
    _occurrence = occurrence;
  }

  void resolve(
    VersionChoice choice, {
    Instant? start,
    bool approveShared = false,
    void Function()? beforeCommit,
  }) {
    final family = item.family;
    if (family != null && !approveShared) {
      throw const ReviewRequired(
        'Confirm the shared change for everyone on this device.',
      );
    }
    transaction(_db, () {
      _check();
      final revision = newId();
      if (family == null) {
        _resolveEntry(choice, revision, start);
      } else {
        _resolveDefinition(family, revision, definition(choice));
      }
      _compatible(_db.select('PRAGMA foreign_key_check').isEmpty);
      beforeCommit?.call();
    }, write: true);
  }

  void _resolveEntry(VersionChoice choice, String revision, Instant? start) {
    final selected = _event(_id(choice))!;
    final raw = details(choice);
    if (raw == null) {
      throw const ReviewRequired(
        'This earlier version lacks entry details. Keep the complete version or decide later.',
      );
    }
    if (start != null && selected.isDeleted) {
      throw const ReviewRequired(
        'Choose a saved entry before changing the start.',
      );
    }
    final now = DateTime.now().toUtc();
    final event = selected.withStart(
      start ?? selected.start,
      modifiedAtUtc: now,
      revisionId: RevisionId(revision),
      parentRevisionId: RevisionId(item.localId),
    );
    final type = eventTypeFromRow(
      _db.select('SELECT * FROM event_types WHERE id=?', [
        event.typeId.value,
      ]).single,
    );
    final issue = event.validate(type);
    if (issue != null) throw ReviewRequired(issue.message);
    final data = jsonDecode(raw) as DataRow;
    _replace(_db, 'events', {
      ...eventToRow(event),
      'additional_data': data['additional_data'],
    });
    if (choice == VersionChoice.incoming) {
      // Rebuild every child table from the SAME chosen revision. A start correction alone must not replace the end, interruptions, stages, notes or answers with those from the other branch.
      for (final table in [...entryDetails, 'held_answers']) {
        _db.execute('DELETE FROM $table WHERE event_id=?', [item.recordId]);
      }
      for (final table in entryDetails) {
        for (final value in data[table] as List) {
          final row = _checkedColumns(_db, table, value as DataRow);
          _compatible(row['event_id'] == item.recordId);
          if (table == 'question_answers' &&
              _db.select('SELECT 1 FROM questions WHERE id=?', [
                row['question_id'],
              ]).isEmpty) {
            // The person may already have explicitly kept a deletion in the shared comparison. Its other parent can still identify the prompt for this particular answer.
            final prompt = _db.select(
              '''
              SELECT d.revision_id FROM definition_revisions d
              JOIN definition_revisions current ON current.family=d.family AND current.definition_id=d.definition_id AND current.state='head'
              WHERE d.family='questions' AND d.definition_id=? AND d.snapshot_json IS NOT NULL
                AND (d.state='conflict' OR (current.snapshot_json IS NULL AND current.second_parent_id IS NOT NULL
                  AND d.revision_id IN (current.parent_revision_id,current.second_parent_id)))
            ''',
              [row['question_id']],
            );
            if (prompt.length != 1) {
              throw const ReviewRequired(
                'Review the shared question first so this answer has a matching prompt.',
              );
            }
            insertRow(_db, 'held_answers', {
              ...row,
              'prompt_revision_id': prompt.single['revision_id'],
            });
          } else {
            insertRow(_db, table, row);
          }
        }
      }
    }
    _compatible(revisionDetails(_db, item.recordId) == raw);
    final time = now.toIso8601String();
    insertRow(_db, 'event_revisions', {
      'revision_id': revision,
      'event_id': item.recordId,
      'parent_revision_id': item.localId,
      'second_parent_id': item.incomingId,
      'snapshot_json': jsonEncode(event.toJson()),
      'created_at_utc': time,
      'details_json': raw,
    });
    _db.execute(
      "INSERT INTO change_log(event_id,revision_id,changed_at_utc,kind) VALUES (?,?,?,'resolve')",
      [item.recordId, revision, time],
    );
    _db.execute("INSERT INTO operations VALUES (?,'resolve',?,?,?)", [
      newId(),
      item.recordId,
      time,
      time,
    ]);
    _db.execute('DELETE FROM conflict_drafts WHERE revision_id=?', [
      item.incomingId,
    ]);
  }

  void _resolveDefinition(String family, String revision, String? raw) {
    _compatible(definitionTables.contains(family));
    final id = item.recordId;
    final current = _db.select('SELECT * FROM $family WHERE id=?', [
      id,
    ]).firstOrNull;
    if (raw == null) {
      if (family == 'questions' && current != null) {
        // Deleting a prompt must not cascade into the surviving versions of answered entries.
        _db.execute(
          '''
          INSERT INTO held_answers SELECT $heldAnswerFields,? FROM question_answers WHERE question_id=?
        ''',
          [item.localId, id],
        );
      }
      _db.execute('DELETE FROM $family WHERE id=?', [id]);
    } else {
      final row = _checkedColumns(_db, family, jsonDecode(raw) as DataRow);
      _compatible(row['id'] == id);
      if (current == null) {
        insertRow(_db, family, row);
      } else {
        if (family == 'event_types' &&
            current['kind'] != row['kind'] &&
            _db.select('SELECT 1 FROM events WHERE type_id=? LIMIT 1', [
              id,
            ]).isNotEmpty) {
          throw const ReviewRequired(
            'This would change the meaning of existing entries. Keep the current type or decide later.',
          );
        }
        _replace(_db, family, row);
      }
      if (family == 'questions') {
        _db.execute(
          'INSERT INTO question_answers SELECT $heldAnswerFields FROM held_answers WHERE question_id=?',
          [id],
        );
        _db.execute('DELETE FROM held_answers WHERE question_id=?', [id]);
      }
      _compatible(
        jsonEncode(
              _db.select('SELECT * FROM $family WHERE id=?', [id]).single,
            ) ==
            raw,
      );
    }
    _db.execute(
      "UPDATE definition_revisions SET state='history' WHERE revision_id IN (?,?)",
      [item.localId, item.incomingId],
    );
    insertRow(_db, 'definition_revisions', {
      'revision_id': revision,
      'family': family,
      'definition_id': id,
      'parent_revision_id': item.localId,
      'second_parent_id': item.incomingId,
      'snapshot_json': raw,
      'state': 'head',
    });
  }
}

/// JSON keys in historical snapshots are file data, never SQL identifiers.
DataRow _checkedColumns(Database db, String table, DataRow row) {
  final columns = db.select('SELECT * FROM $table LIMIT 0').columnNames;
  _compatible(columns.length == row.length && columns.every(row.containsKey));
  return {for (final key in columns) key: row[key]};
}
