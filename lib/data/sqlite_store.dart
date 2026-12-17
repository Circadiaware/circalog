import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../domain/event.dart';
import '../domain/event_type.dart';
import '../domain/ids.dart';
import '../domain/instant.dart';
import '../domain/correction.dart';
import '../domain/interruption.dart';
import '../domain/light.dart';
import '../domain/operation.dart';
import '../domain/person.dart';
import '../domain/question.dart';
import '../domain/stage.dart';
import 'export_service.dart';
import 'import_service.dart';
import 'legacy_import.dart';
import 'local_store.dart';
import 'mapping.dart';
import 'pairing/pairing_store.dart';
import 'reset_service.dart';
import 'schema.dart';
import 'settings_store.dart';
import 'sleep_import/import.dart';

/// Durable SQLite implementation of [LocalStore]. Every write runs in a
/// `BEGIN IMMEDIATE` transaction; the operation receipt is checked before the
/// expected revision so a retried tap is applied exactly once.
final class SqliteStore implements LocalStore {
  SqliteStore._(this._database);

  final Database _database;
  ExportService get exports => ExportService(_database);
  ImportService get imports => ImportService(_database);
  LegacyImport get legacy => LegacyImport(_database);
  SleepImport get sleepImport => SleepImport(_database);
  ResetService get reset => ResetService(_database);
  PairingStore get pairing => PairingStore(_database);
  final _observedEntries = StreamController<(PersonId, EventId)>.broadcast();
  static const _writerLimit = Duration(seconds: 5);

  static void _restoreWriterLimit(Database database) {
    database.execute('PRAGMA busy_timeout = ${_writerLimit.inMilliseconds}');
  }

  static Future<SqliteStore> open(String path) async {
    final file = File(path);
    // Synchronous directory creation keeps the open path free of real I/O
    // futures, which matters for widget tests under a fake-async zone.
    file.parent.createSync(recursive: true);
    final database = sqlite3.open(path);
    try {
      database.execute('PRAGMA foreign_keys = ON');
      database.execute('PRAGMA secure_delete = ON');
      database.execute('PRAGMA journal_mode = WAL');
      database.execute('PRAGMA synchronous = FULL');
      _restoreWriterLimit(database);
      migrateToLatest(database);
      return SqliteStore._(database);
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  @override
  String get engineVersion {
    return _database
        .select('SELECT sqlite_version() AS version')
        .first['version']! as String;
  }

  @override
  Future<void> close() async {
    _database.close();
    await _observedEntries.close();
  }

  @override
  Stream<void> observationChanges(PersonId personId, EventId eventId) =>
      _observedEntries.stream.where((entry) => entry == (personId, eventId));

  @override
  Future<void> saveObservation(Observation observation) async {
    final reading = observation.reading;
    final sampled = reading.sampled;
    final received = reading.received;
    // A single atomic insert, independent of the already committed event. Never wait behind a competing writer for an optional observation.
    _database.execute('PRAGMA busy_timeout = 0');
    try {
      _database.execute('''
        INSERT INTO light_observations (
          id, person_id, event_id, operation_id, source, status, lux,
          sampled_utc, sampled_offset_minutes, sampled_zone,
          received_utc, received_offset_minutes, received_zone
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO NOTHING
      ''', [
        observation.id.value, observation.personId.value, observation.eventId?.value,
        observation.operationId?.value, reading.source, reading.status.name, reading.lux,
        sampled?.utc.toIso8601String(), sampled?.offsetMinutes, sampled?.zoneName,
        received.utc.toIso8601String(), received.offsetMinutes, received.zoneName,
      ]);
      final eventId = observation.eventId;
      if (eventId != null && _database.updatedRows == 1) {
        _observedEntries.add((observation.personId, eventId));
      }
    } finally {
      _restoreWriterLimit(_database);
    }
  }

  @override
  Future<List<Observation>> observationsFor(PersonId personId, {EventId? eventId}) async {
    final rows = _database.select(
      'SELECT l.*, o.kind AS action FROM light_observations l '
      'LEFT JOIN operations o ON o.operation_id = l.operation_id '
      'WHERE l.person_id = ? '
      '${eventId == null ? '' : 'AND l.event_id = ? '}'
      'ORDER BY l.received_utc, l.id',
      [personId.value, if (eventId != null) eventId.value],
    );
    return rows.map(observationFromRow).toList(growable: false);
  }

  @override
  Future<Person> ensureDefaultPerson() async {
    _database.execute('BEGIN IMMEDIATE');
    try {
      final marker = _readSchemaMeta(seedPersonMarker);
      if (marker != null) {
        final existing = _personById(marker);
        if (existing != null) {
          _database.execute('COMMIT');
          return existing;
        }
        // A reset flow must clear the marker. If the row is nevertheless
        // missing, create a fresh Me rather than leaving the app unusable.
        final replacement = Person(
          id: PersonId(newId()),
          displayName: defaultPersonName,
        );
        _insertPerson(replacement);
        _writeSchemaMeta(seedPersonMarker, replacement.id.value);
        _database.execute('COMMIT');
        return replacement;
      }
      final first = _firstPerson();
      if (first != null) {
        _writeSchemaMeta(seedPersonMarker, first.id.value);
        _database.execute('COMMIT');
        return first;
      }
      final person = Person(
        id: PersonId(newId()),
        displayName: defaultPersonName,
      );
      _insertPerson(person);
      _writeSchemaMeta(seedPersonMarker, person.id.value);
      _database.execute('COMMIT');
      return person;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<List<Person>> people() async {
    final rows = _database.select(
      'SELECT * FROM persons ORDER BY created_at_utc ASC, id ASC',
    );
    return <Person>[for (final row in rows) personFromRow(row)];
  }

  @override
  Future<Person> createPerson(Person person) async {
    final issue = person.validate();
    if (issue != null) {
      throw StateError(issue.message);
    }
    _database.execute('BEGIN IMMEDIATE');
    try {
      final existing = _personById(person.id.value);
      if (existing != null) {
        _database.execute('COMMIT');
        return existing;
      }
      _insertPerson(person);
      _database.execute('COMMIT');
      return person;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<Person> renamePerson(PersonId personId, String displayName) async {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) {
      throw StateError('A person needs a display name.');
    }
    _database.execute('BEGIN IMMEDIATE');
    try {
      final existing = _personById(personId.value);
      if (existing == null) {
        throw StateError('The person is not present on this device.');
      }
      _database.execute(
        'UPDATE persons SET display_name = ? WHERE id = ?',
        <Object?>[trimmed, personId.value],
      );
      _database.execute('COMMIT');
      return Person(id: personId, displayName: trimmed);
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<List<EventType>> ensureDefaultTypes() async {
    _database.execute('BEGIN IMMEDIATE');
    try {
      if (_readSchemaMeta(seedTypesMarker) == null) {
        for (final type in defaultEventTypes) {
          if (_eventTypeById(type.id.value) == null) {
            _insertEventType(type);
          }
        }
        _writeSchemaMeta(seedTypesMarker, '1');
      }
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
    return types();
  }

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    // SQLite's busy handler sleeps on the calling isolate. Yield between failed lock attempts so native replies, timeouts and cancellation can run during contention. Never yield inside a transaction or replay a write.
    final waiting = Stopwatch()..start();
    while (true) {
      _database.execute('PRAGMA busy_timeout = 0');
      try {
        _database.execute('BEGIN IMMEDIATE');
        break;
      } on SqliteException catch (error) {
        if (error.resultCode != SqlError.SQLITE_BUSY ||
            waiting.elapsed >= _writerLimit) {
          rethrow;
        }
      } finally {
        _restoreWriterLimit(_database);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    try {
      final receipt = _receiptFor(operation.operationId);
      if (receipt != null) {
        final event = _eventById(receipt['event_id']! as String);
        _database.execute('COMMIT');
        if (event == null || event.personId != operation.personId) {
          return const Rejected(
            DiaryIssue('event', 'The saved entry is no longer present.'),
          );
        }
        return AlreadyApplied(event);
      }
      final result = _applyUnchecked(operation);
      if (result is Committed) {
        _database.execute('COMMIT');
      } else {
        _database.execute('ROLLBACK');
      }
      return result;
    } catch (error) {
      try {
        _database.execute('ROLLBACK');
      } catch (_) {
        // The transaction may already be gone; the original error matters.
      }
      return Rejected(
        DiaryIssue('store', 'The entry was not saved: $error'),
      );
    }
  }

  @override
  Future<EventRecord?> eventById(EventId eventId) async {
    return _eventById(eventId.value);
  }

  @override
  Future<List<EventStage>> stagesFor(EventId eventId) async {
    return _stagesFor(eventId.value);
  }

  @override
  Future<List<Interruption>> interruptionsFor(EventId eventId) async {
    return _interruptionsFor(eventId.value);
  }

  @override
  Future<List<EventSessionLink>> sessionLinksFor(EventId eventId) async {
    final rows = _database.select(
      'SELECT * FROM event_session_links '
      'WHERE earlier_event_id = ? OR later_event_id = ? '
      'ORDER BY created_at_utc ASC, id ASC',
      <Object?>[eventId.value, eventId.value],
    );
    return <EventSessionLink>[
      for (final row in rows)
        EventSessionLink(
          id: SessionLinkId(row['id']! as String),
          earlierId: EventId(row['earlier_event_id']! as String),
          laterId: EventId(row['later_event_id']! as String),
        ),
    ];
  }

  @override
  Future<List<EventRecord>> history(
    PersonId personId, {
    bool includeDeleted = false,
  }) async {
    final rows = _database.select(
      'SELECT * FROM events WHERE person_id = ? '
      '${includeDeleted ? '' : 'AND deleted_at_utc IS NULL '}'
      'ORDER BY start_utc DESC, id DESC',
      <Object?>[personId.value],
    );
    return <EventRecord>[for (final row in rows) eventFromRow(row)];
  }

  @override
  Future<List<EventRecord>> eventsInRange(
    PersonId personId,
    DateTime fromUtc,
    DateTime toUtc,
  ) async {
    final rows = _database.select(
      '''
      SELECT e.* FROM events e
      JOIN event_types t ON t.id = e.type_id
      WHERE e.person_id = ?
        AND e.deleted_at_utc IS NULL
        AND e.start_utc < ?
        AND (
          (t.kind = 'interval' AND (e.end_utc IS NULL OR e.end_utc > ?))
          OR (t.kind = 'instant' AND e.start_utc >= ?)
        )
      ORDER BY e.start_utc ASC, e.id ASC
      ''',
      <Object?>[
        personId.value,
        toUtc.toUtc().toIso8601String(),
        fromUtc.toUtc().toIso8601String(),
        fromUtc.toUtc().toIso8601String(),
      ],
    );
    return <EventRecord>[for (final row in rows) eventFromRow(row)];
  }

  @override
  Future<Set<EventId>> disputedEventIds(PersonId personId) async {
    final rows = _database.select(
      '''
      SELECT DISTINCT e.id AS event_id
      FROM events e
      JOIN event_revisions fork ON fork.event_id = e.id
      WHERE e.person_id = ?
        AND e.deleted_at_utc IS NULL
        AND $openEventFork
      ORDER BY e.id ASC
      ''',
      <Object?>[personId.value],
    );
    return <EventId>{
      for (final row in rows) EventId(row['event_id']! as String),
    };
  }

  @override
  Future<int> countEvents(PersonId personId) async {
    final row = _database
        .select(
          'SELECT COUNT(*) AS count FROM events '
          'WHERE person_id = ? AND deleted_at_utc IS NULL',
          <Object?>[personId.value],
        )
        .first;
    return row['count']! as int;
  }

  @override
  Future<int> countPersons() async {
    final row = _database
        .select('SELECT COUNT(*) AS count FROM persons')
        .first;
    return row['count']! as int;
  }

  @override
  SettingsStore get settings => SettingsStore(_database);

  @override
  Future<Person?> personById(PersonId personId) async {
    final rows = _database.select(
      'SELECT * FROM persons WHERE id = ?',
      <Object?>[personId.value],
    );
    return rows.isEmpty ? null : personFromRow(rows.first);
  }

  @override
  Future<EventType?> eventTypeById(EventTypeId typeId) async {
    return _eventTypeById(typeId.value);
  }

  @override
  Future<List<EventType>> types() async {
    final rows = _database.select(
      'SELECT * FROM event_types '
      'ORDER BY name COLLATE NOCASE ASC, id ASC',
    );
    return <EventType>[for (final row in rows) eventTypeFromRow(row)];
  }

  @override
  Future<EventType> createEventType(EventType type) async {
    final issue = type.validate();
    if (issue != null) {
      throw StateError(issue.message);
    }
    _database.execute('BEGIN IMMEDIATE');
    try {
      final existing = _eventTypeById(type.id.value);
      if (existing != null) {
        _database.execute('COMMIT');
        return existing;
      }
      _insertEventType(type);
      _database.execute('COMMIT');
      return type;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<EventType> updateEventType(EventType type) async {
    final issue = type.validate();
    if (issue != null) {
      throw StateError(issue.message);
    }
    _database.execute('BEGIN IMMEDIATE');
    try {
      if (_eventTypeById(type.id.value) == null) {
        throw StateError('The event type is not present on this device.');
      }
      final row = eventTypeToRow(type);
      _database.execute(
        'UPDATE event_types SET name = ?, kind = ?, pinned = ?, '
        'pinned_position = ?, is_day_milestone = ?, stage_labels = ? '
        'WHERE id = ?',
        <Object?>[
          row['name'],
          row['kind'],
          row['pinned'],
          row['pinned_position'],
          row['is_day_milestone'],
          row['stage_labels'],
          type.id.value,
        ],
      );
      recordDefinition(_database, 'event_types', type.id.value);
      _database.execute('COMMIT');
      return type;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<Map<EventTypeId, int>> usageCounts(
    PersonId personId,
    DateTime fromUtc,
  ) async {
    final rows = _database.select(
      'SELECT type_id, COUNT(*) AS count FROM events '
      'WHERE person_id = ? AND deleted_at_utc IS NULL AND start_utc >= ? '
      'GROUP BY type_id',
      <Object?>[personId.value, fromUtc.toUtc().toIso8601String()],
    );
    return <EventTypeId, int>{
      for (final row in rows)
        EventTypeId(row['type_id']! as String): row['count']! as int,
    };
  }

  /// Counts stored stage rows for one event. Stage definitions are M3 work;
  /// M2 only proves a type edit cannot rewrite rows already stored.
  Future<int> countStageRows(EventId eventId) async {
    final row = _database
        .select(
          'SELECT COUNT(*) AS count FROM event_stages WHERE event_id = ?',
          <Object?>[eventId.value],
        )
        .first;
    return row['count']! as int;
  }

  @override
  Future<List<Tag>> tags() async {
    final rows = _database.select(
      'SELECT * FROM tags ORDER BY name COLLATE NOCASE ASC, id ASC',
    );
    return <Tag>[for (final row in rows) _tagFromRow(row)];
  }

  @override
  Future<Tag> ensureTag(String name) async {
    _database.execute('BEGIN IMMEDIATE');
    try {
      final tag = _ensureTagRow(name);
      _database.execute('COMMIT');
      return tag;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<List<Tag>> ensureTags(Iterable<String> names) async {
    _database.execute('BEGIN IMMEDIATE');
    try {
      final tags = <Tag>[];
      final seen = <TagId>{};
      for (final name in names) {
        final tag = _ensureTagRow(name);
        if (seen.add(tag.id)) {
          tags.add(tag);
        }
      }
      _database.execute('COMMIT');
      tags.sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.id.value.compareTo(b.id.value);
      });
      return tags;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<EventDetails> detailsFor(EventRecord event) async {
    final tagRows = _database.select(
      'SELECT t.* FROM tags t JOIN event_tag_links l ON l.tag_id = t.id '
      'WHERE l.event_id = ? ORDER BY t.name COLLATE NOCASE ASC, t.id ASC',
      <Object?>[event.id.value],
    );
    final links = await linksFor(event.id);
    final answers = await answersFor(event.id);
    final sourceRow = event.id.value.startsWith(SleepImport.eventPrefix)
        ? _database.select(
            'SELECT additional_data FROM events WHERE id=? AND person_id=?',
            [event.id.value, event.personId.value],
          ).firstOrNull
        : null;
    final source = sourceRow?['additional_data'];
    final import = source == null
        ? null
        : (jsonDecode(source as String) as DataRow)[SleepImport.detailsKey];
    return EventDetails(
      tags: <Tag>[for (final row in tagRows) _tagFromRow(row)],
      links: links,
      answers: <QuestionId, String>{
        for (final answer in answers) answer.questionId: answer.value,
      },
      importedSource: import is DataRow ? import : null,
    );
  }

  @override
  Future<List<EventLink>> linksFor(EventId eventId) async {
    final rows = _database.select(
      'SELECT * FROM event_links WHERE event_id = ? '
      'ORDER BY position ASC, id ASC',
      <Object?>[eventId.value],
    );
    return <EventLink>[
      for (final row in rows)
        EventLink(
          id: EventLinkId(row['id']! as String),
          label: row['label']! as String,
          url: row['url']! as String,
          position: row['position']! as int,
        ),
    ];
  }

  @override
  Future<List<QuestionAnswer>> answersFor(EventId eventId) async {
    final rows = _database.select(
      'SELECT * FROM question_answers WHERE event_id = ?',
      <Object?>[eventId.value],
    );
    return <QuestionAnswer>[
      for (final row in rows)
        QuestionAnswer(
          questionId: QuestionId(row['question_id']! as String),
          eventId: EventId(row['event_id']! as String),
          value: row['value']! as String,
        ),
    ];
  }

  @override
  Future<List<Question>> questions() async {
    final rows = _database.select(
      'SELECT * FROM questions ORDER BY position ASC, id ASC',
    );
    return <Question>[for (final row in rows) _questionFromRow(row)];
  }

  @override
  Future<Question> saveQuestion(Question question) async {
    final issue = question.validate();
    if (issue != null) {
      throw StateError(issue.message);
    }
    _database.execute('BEGIN IMMEDIATE');
    try {
      _database.execute(
        'INSERT INTO questions '
        '(id, prompt, kind, ask_timing, required, position, created_at_utc) '
        'VALUES (?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET prompt = excluded.prompt, '
        'kind = excluded.kind, ask_timing = excluded.ask_timing, '
        'required = excluded.required, position = excluded.position',
        <Object?>[
          question.id.value,
          question.prompt.trim(),
          question.kind.name,
          question.askTiming.name,
          question.required ? 1 : 0,
          question.position,
          _nowUtc().toIso8601String(),
        ],
      );
      recordDefinition(_database, 'questions', question.id.value);
      _database.execute('COMMIT');
      return question;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<void> deleteQuestion(QuestionId questionId) async {
    _database.execute('BEGIN IMMEDIATE');
    try {
      final affected = _database.select(
        'SELECT e.* FROM events e JOIN question_answers a ON a.event_id=e.id WHERE a.question_id=?',
        [questionId.value],
      );
      _database.execute('DELETE FROM questions WHERE id = ?', [questionId.value]);
      recordDefinition(_database, 'questions', questionId.value);
      for (final row in affected) {
        _reviseAnswers(eventFromRow(row), _nowUtc());
      }
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<Set<EventId>> incompleteEventIds(PersonId personId) async {
    final events = await history(personId);
    if (events.isEmpty) {
      return <EventId>{};
    }
    final required = (await questions())
        .where((question) => question.required)
        .toList();
    if (required.isEmpty) {
      return <EventId>{};
    }
    final typeById = <String, EventType>{
      for (final type in await types()) type.id.value: type,
    };
    final laterByType = _hasLaterByEvent(events);
    final answerRows = _database.select(
      'SELECT a.question_id, a.event_id FROM question_answers a '
      'JOIN events e ON e.id = a.event_id WHERE e.person_id = ?',
      <Object?>[personId.value],
    );
    final answered = <String>{
      for (final row in answerRows)
        '${row['event_id']}|${row['question_id']}',
    };
    final incomplete = <EventId>{};
    for (final event in events) {
      final type = typeById[event.typeId.value];
      for (final question in required) {
        if (!_questionDue(
          question,
          event,
          type,
          hasLater: laterByType.contains(event.id),
          forEdit: false,
        )) {
          continue;
        }
        if (!answered.contains('${event.id.value}|${question.id.value}')) {
          incomplete.add(event.id);
          break;
        }
      }
    }
    return incomplete;
  }

  @override
  Future<List<Question>> dueQuestionsFor(
    PersonId personId,
    EventRecord event, {
    bool forEdit = false,
  }) async {
    final type = _eventTypeById(event.typeId.value);
    final hasLater = _hasLaterEvent(personId, event);
    final all = await questions();
    return <Question>[
      for (final question in all)
        if (_questionDue(
          question,
          event,
          type,
          hasLater: hasLater,
          forEdit: forEdit,
        ))
          question,
    ];
  }

  @override
  Future<EventRecord?> previousEventFor(
    PersonId personId,
    EventTypeId typeId,
    Instant before,
  ) async {
    final rows = _database.select(
      'SELECT * FROM events WHERE person_id = ? AND type_id = ? '
      'AND deleted_at_utc IS NULL AND start_utc < ? '
      'ORDER BY start_utc DESC, id DESC LIMIT 1',
      <Object?>[
        personId.value,
        typeId.value,
        before.utc.toIso8601String(),
      ],
    );
    return rows.isEmpty ? null : eventFromRow(rows.first);
  }

  CommitResult _applyUnchecked(DiaryOperation operation) {
    return switch (operation) {
      CreateEvent() => _applyCreateEvent(operation),
      StartEvent() => _applyStart(operation),
      EndEvent() => _applyEnd(operation),
      CorrectStart() => _applyCorrectStart(operation),
      SetStage() => _applySetStage(operation),
      EndAtWake() => _applyEndAtWake(operation),
      AddInterruption() => _applyAddInterruption(operation),
      StartInterruption() => _applyStartInterruption(operation),
      ResumeSleep() => _applyResumeSleep(operation),
      LinkSessions() => _applyLinkSessions(operation),
      UnlinkSessions() => _applyUnlinkSessions(operation),
      SetEventNote() => _applySetNote(operation),
      SetEventTags() => _applySetTags(operation),
      SetEventLinks() => _applySetLinks(operation),
      AnswerQuestion() => _applyAnswerQuestion(operation),
      UndoEnd() => _applyUndoEnd(operation),
      UndoStart() => _applyRetract(operation, 'undo-start'),
      DeleteEvent() => _applyRetract(operation, 'delete'),
      RestoreEvent() => _applyRestore(operation),
    };
  }

  /// Creates a complete event (instant, closed interval or open interval) and
  /// its revision and operation receipt in the single transaction owned by
  /// [apply]. The receipt makes replay after an uncertain acknowledgement or
  /// process restart idempotent.
  CommitResult _applyCreateEvent(CreateEvent operation) {
    if (_personById(operation.personId.value) == null) {
      return const Rejected(
        DiaryIssue('person', 'The person is not present on this device.'),
      );
    }
    final type = _eventTypeById(operation.typeId.value);
    if (type == null) {
      return const Rejected(
        DiaryIssue('type', 'The event type is not present on this device.'),
      );
    }
    final event = EventRecord(
      id: EventId(newId()),
      personId: operation.personId,
      typeId: operation.typeId,
      start: operation.start,
      end: operation.end,
      createdAtUtc: operation.requestedAt,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
    );
    final issue = event.validate(type);
    if (issue != null) {
      return Rejected(issue);
    }
    _insertEvent(event);
    _insertRevision(event, 'create');
    _insertOperation(operation, event.id, 'create');
    return Committed(event);
  }

  CommitResult _applyStart(StartEvent operation) {
    if (_personById(operation.personId.value) == null) {
      return const Rejected(
        DiaryIssue('person', 'The person is not present on this device.'),
      );
    }
    final type = _eventTypeById(operation.typeId.value);
    if (type == null) {
      return const Rejected(
        DiaryIssue('type', 'The event type is not present on this device.'),
      );
    }
    final event = EventRecord(
      id: EventId(newId()),
      personId: operation.personId,
      typeId: operation.typeId,
      start: operation.start,
      createdAtUtc: operation.requestedAt,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
    );
    final issue = event.validate(type);
    if (issue != null) {
      return Rejected(issue);
    }
    _insertEvent(event);
    _insertRevision(event, 'start');
    _insertOperation(operation, event.id, 'start');
    return Committed(event);
  }

  CommitResult _applyEnd(EndEvent operation) {
    final event = _eventById(operation.eventId.value);
    if (event == null) {
      return const Rejected(
        DiaryIssue('event', 'The entry is not present on this device.'),
      );
    }
    if (event.personId != operation.personId) {
      return const Rejected(
        DiaryIssue('event', 'The entry belongs to another person.'),
      );
    }
    if (event.revisionId != operation.expectedRevision) {
      return RevisionConflict(event);
    }
    if (event.end != null) {
      return const Rejected(
        DiaryIssue('end', 'This entry already has an end.'),
      );
    }
    final type = _eventTypeById(event.typeId.value);
    if (type == null) {
      return const Rejected(
        DiaryIssue('type', 'The event type is not present on this device.'),
      );
    }
    final updated = event.withEnd(
      operation.end,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    final issue = updated.validate(type);
    if (issue != null) {
      return Rejected(issue);
    }
    _updateEventColumns(updated, <String>[
      'end_utc',
      'end_offset_minutes',
      'end_zone',
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    // A normal End is also a wake: if an interruption is still open, close it
    // at the same instant so the closed night never carries a dangling gap.
    _closeOpenInterruptions(event.id, operation.end);
    _insertRevision(updated, 'end');
    _insertOperation(operation, event.id, 'end');
    return Committed(updated);
  }

  CommitResult _applyCorrectStart(CorrectStart operation) {
    final event = _eventById(operation.eventId.value);
    if (event == null) {
      return const Rejected(
        DiaryIssue('event', 'The entry is not present on this device.'),
      );
    }
    if (event.personId != operation.personId) {
      return const Rejected(
        DiaryIssue('event', 'The entry belongs to another person.'),
      );
    }
    if (event.revisionId != operation.expectedRevision) {
      return RevisionConflict(event);
    }
    final type = _eventTypeById(event.typeId.value);
    if (type == null) {
      return const Rejected(
        DiaryIssue('type', 'The event type is not present on this device.'),
      );
    }
    final gaps = _interruptionsFor(event.id.value);
    final preview = planStartCorrection(
      event: event,
      newStart: operation.start,
      interruptions: gaps,
    );
    // A dated gap must be explicitly anchored. Without the flag the correction
    // is refused rather than silently deciding whether the gap moves.
    if (!operation.anchorDatedGaps &&
        gaps.any((gap) => gap.hasKnownPlacement)) {
      return const Rejected(
        DiaryIssue(
          'interruption',
          'Dated gaps must be anchored explicitly before the start moves.',
        ),
      );
    }
    final updated = event.withStart(
      operation.start,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    final issue = updated.validate(type);
    if (issue != null) {
      return Rejected(issue);
    }
    // Only start columns are written; the end fields are untouched.
    _updateEventColumns(updated, <String>[
      'start_utc',
      'start_offset_minutes',
      'start_zone',
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'correct-start');
    _insertOperation(operation, event.id, 'correct-start');
    return Committed(updated, issues: preview.flags);
  }

  /// Stores one explicit stage without touching the event endpoints. The stage
  /// order is validated against the rows already present; an invalid insertion
  /// is rejected and never reordered.
  CommitResult _applySetStage(SetStage operation) {
    final check = _validateEventWrite(
      operation.eventId,
      operation.personId,
      operation.expectedRevision,
    );
    if (check.failure != null) {
      return check.failure!;
    }
    final event = check.event!;
    final existing = _stagesFor(event.id.value);
    final proposed = <EventStage>[
      for (final stage in existing)
        if (stage.kind != operation.kind) stage,
      EventStage(
        id: StageId('draft-${operation.kind.name}'),
        eventId: event.id,
        kind: operation.kind,
        at: operation.at,
        source: operation.source,
      ),
    ];
    final issue = validateStageOrder(proposed, event: event);
    if (issue != null) {
      return Rejected(issue);
    }
    final matches = existing
        .where((stage) => stage.kind == operation.kind)
        .toList();
    final prior = matches.isEmpty ? null : matches.first;
    if (prior == null) {
      _database.execute(
        'INSERT INTO event_stages '
        '(id, event_id, stage_kind, at_utc, at_offset_minutes, at_zone, '
        'source, created_at_utc) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        <Object?>[
          newId(),
          event.id.value,
          operation.kind.name,
          operation.at.utc.toIso8601String(),
          operation.at.offsetMinutes,
          operation.at.zoneName,
          operation.source.name,
          _nowUtc().toIso8601String(),
        ],
      );
    } else {
      _database.execute(
        'UPDATE event_stages SET at_utc = ?, at_offset_minutes = ?, '
        'at_zone = ?, source = ? WHERE id = ?',
        <Object?>[
          operation.at.utc.toIso8601String(),
          operation.at.offsetMinutes,
          operation.at.zoneName,
          operation.source.name,
          prior.id.value,
        ],
      );
    }
    final updated = event.withChildChange(
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    _updateEventColumns(updated, <String>[
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'stage');
    _insertOperation(operation, event.id, 'stage');
    return Committed(updated);
  }

  /// Ends an interval at an explicit wake instant. No resume is invented; the
  /// person chose the wake time. Open interruptions are closed by Task 3.2.
  CommitResult _applyEndAtWake(EndAtWake operation) {
    final check = _validateEventWrite(
      operation.eventId,
      operation.personId,
      operation.expectedRevision,
    );
    if (check.failure != null) {
      return check.failure!;
    }
    final event = check.event!;
    if (event.end != null) {
      return const Rejected(
        DiaryIssue('end', 'This entry already has an end.'),
      );
    }
    final type = _eventTypeById(event.typeId.value);
    if (type == null || type.kind != EventTypeKind.interval) {
      return const Rejected(
        DiaryIssue('type', 'Only an interval can end at wake.'),
      );
    }
    final updated = event.withEnd(
      operation.wake,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    final issue = updated.validate(type);
    if (issue != null) {
      return Rejected(issue);
    }
    _updateEventColumns(updated, <String>[
      'end_utc',
      'end_offset_minutes',
      'end_zone',
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    // "End at wake" closes every still-open interruption at the same instant;
    // no resume is invented and no gap is left dangling.
    _closeOpenInterruptions(event.id, operation.wake);
    _insertRevision(updated, 'end-at-wake');
    _insertOperation(operation, event.id, 'end-at-wake');
    return Committed(updated);
  }

  /// Adds one interruption without touching the event endpoints. A duration
  /// without a placement is stored as such; the store never invents a notch.
  CommitResult _applyAddInterruption(AddInterruption operation) {
    final check = _validateEventWrite(
      operation.eventId,
      operation.personId,
      operation.expectedRevision,
    );
    if (check.failure != null) {
      return check.failure!;
    }
    final event = check.event!;
    final type = _eventTypeById(event.typeId.value);
    if (type == null || type.kind != EventTypeKind.interval) {
      return const Rejected(
        DiaryIssue('type', 'Only an interval can carry an interruption.'),
      );
    }
    final interruption = Interruption(
      id: InterruptionId(newId()),
      eventId: event.id,
      kind: operation.kind,
      placementUnknown: operation.placementUnknown,
      start: operation.start,
      end: operation.end,
      durationMinutes: operation.durationMinutes,
      source: operation.source,
    );
    final issue = interruption.validate();
    if (issue != null) {
      return Rejected(issue);
    }
    _insertInterruption(interruption, operation.requestedAt);
    final updated = _touchEvent(event, operation);
    _updateEventColumns(updated, <String>[
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'interruption');
    _insertOperation(operation, event.id, 'interruption');
    return Committed(updated);
  }

  CommitResult _applyStartInterruption(StartInterruption operation) {
    final check = _validateEventWrite(
      operation.eventId,
      operation.personId,
      operation.expectedRevision,
    );
    if (check.failure != null) {
      return check.failure!;
    }
    final event = check.event!;
    final type = _eventTypeById(event.typeId.value);
    if (type == null || type.kind != EventTypeKind.interval) {
      return const Rejected(
        DiaryIssue('type', 'Only an interval can carry an interruption.'),
      );
    }
    if (event.end != null) {
      return const Rejected(
        DiaryIssue('event', 'This entry is already closed.'),
      );
    }
    final interruption = Interruption(
      id: InterruptionId(newId()),
      eventId: event.id,
      kind: InterruptionKind.awake,
      placementUnknown: false,
      start: operation.start,
      source: StageSource.tap,
    );
    final issue = interruption.validate();
    if (issue != null) {
      return Rejected(issue);
    }
    _insertInterruption(interruption, operation.requestedAt);
    final updated = _touchEvent(event, operation);
    _updateEventColumns(updated, <String>[
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'interruption-start');
    _insertOperation(operation, event.id, 'interruption-start');
    return Committed(updated);
  }

  CommitResult _applyResumeSleep(ResumeSleep operation) {
    final check = _validateEventWrite(
      operation.eventId,
      operation.personId,
      operation.expectedRevision,
    );
    if (check.failure != null) {
      return check.failure!;
    }
    final event = check.event!;
    final rows = _database.select(
      'SELECT * FROM event_interruptions WHERE id = ? AND event_id = ?',
      <Object?>[operation.interruptionId.value, event.id.value],
    );
    if (rows.isEmpty) {
      return const Rejected(
        DiaryIssue('interruption', 'The interruption is not present.'),
      );
    }
    final interruption = interruptionFromRow(rows.first);
    if (interruption.placementUnknown || interruption.start == null) {
      return const Rejected(
        DiaryIssue('interruption', 'This interruption has no dated start.'),
      );
    }
    if (interruption.end != null) {
      return const Rejected(
        DiaryIssue('interruption', 'This interruption is already closed.'),
      );
    }
    if (!operation.end.utc.isAfter(interruption.start!.utc)) {
      return const Rejected(
        DiaryIssue('interruption', 'The resume must follow the interruption.'),
      );
    }
    _database.execute(
      'UPDATE event_interruptions SET end_utc = ?, end_offset_minutes = ?, '
      'end_zone = ? WHERE id = ?',
      <Object?>[
        operation.end.utc.toIso8601String(),
        operation.end.offsetMinutes,
        operation.end.zoneName,
        operation.interruptionId.value,
      ],
    );
    final updated = _touchEvent(event, operation);
    _updateEventColumns(updated, <String>[
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'interruption-resume');
    _insertOperation(operation, event.id, 'interruption-resume');
    return Committed(updated);
  }

  /// Links two closed sleep sessions. The link row keeps the relationship; no
  /// event is created in the gap and neither session's revision is rewritten.
  CommitResult _applyLinkSessions(LinkSessions operation) {
    final earlier = _eventById(operation.earlierId.value);
    final later = _eventById(operation.laterId.value);
    if (earlier == null || later == null) {
      return const Rejected(
        DiaryIssue('event', 'Both linked entries must be present.'),
      );
    }
    if (earlier.personId != operation.personId ||
        later.personId != operation.personId) {
      return const Rejected(
        DiaryIssue('event', 'Both linked entries must belong to the person.'),
      );
    }
    if (earlier.revisionId != operation.expectedEarlierRevision) {
      return RevisionConflict(earlier);
    }
    if (later.revisionId != operation.expectedLaterRevision) {
      return RevisionConflict(later);
    }
    if (!earlier.start.utc.isBefore(later.start.utc)) {
      return const Rejected(
        DiaryIssue('link', 'The earlier session must start first.'),
      );
    }
    final earlierEnd = earlier.end;
    if (earlierEnd == null) {
      return const Rejected(
        DiaryIssue('link', 'The earlier session must have an end.'),
      );
    }
    if (later.start.utc.isBefore(earlierEnd.utc)) {
      return const Rejected(
        DiaryIssue('link', 'The later session cannot start before the gap.'),
      );
    }
    final existing = _database.select(
      'SELECT 1 FROM event_session_links '
      'WHERE earlier_event_id = ? AND later_event_id = ?',
      <Object?>[earlier.id.value, later.id.value],
    );
    if (existing.isNotEmpty) {
      _insertOperation(operation, earlier.id, 'session-link');
      return AlreadyApplied(earlier);
    }
    _database.execute(
      'INSERT INTO event_session_links '
      '(id, earlier_event_id, later_event_id, created_at_utc) '
      'VALUES (?, ?, ?, ?)',
      <Object?>[
        newId(),
        earlier.id.value,
        later.id.value,
        operation.requestedAt.toIso8601String(),
      ],
    );
    _insertOperation(operation, earlier.id, 'session-link');
    return Committed(earlier);
  }

  /// Removes one explicit session link. Both endpoint events keep their
  /// revisions and timestamps; the recorded gap is never synthesized or moved.
  CommitResult _applyUnlinkSessions(UnlinkSessions operation) {
    final earlier = _eventById(operation.earlierId.value);
    final later = _eventById(operation.laterId.value);
    if (earlier == null || later == null) {
      return const Rejected(
        DiaryIssue('event', 'Both linked entries must be present.'),
      );
    }
    if (earlier.personId != operation.personId ||
        later.personId != operation.personId) {
      return const Rejected(
        DiaryIssue('event', 'Both linked entries must belong to the person.'),
      );
    }
    final existing = _database.select(
      'SELECT id FROM event_session_links '
      'WHERE earlier_event_id = ? AND later_event_id = ?',
      <Object?>[earlier.id.value, later.id.value],
    );
    if (existing.isEmpty) {
      return const Rejected(
        DiaryIssue('link', 'The sleep link is not present.'),
      );
    }
    _database.execute(
      'DELETE FROM event_session_links WHERE id = ?',
      <Object?>[existing.first['id']! as String],
    );
    _insertOperation(
      operation,
      earlier.id,
      sessionUnlinkKind(later.id),
    );
    return Committed(earlier);
  }

  EventRecord _touchEvent(EventRecord event, DiaryOperation operation) {
    return event.withChildChange(
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
  }

  /// Closes every open dated interruption of an event at [at]. Used by both the
  /// normal End and End at wake, so no closed night keeps an open gap.
  void _closeOpenInterruptions(EventId eventId, Instant at) {
    _database.execute(
      'UPDATE event_interruptions SET end_utc = ?, end_offset_minutes = ?, '
      'end_zone = ? WHERE event_id = ? AND end_utc IS NULL '
      'AND placement_unknown = 0',
      <Object?>[
        at.utc.toIso8601String(),
        at.offsetMinutes,
        at.zoneName,
        eventId.value,
      ],
    );
  }

  void _insertInterruption(Interruption interruption, DateTime createdAtUtc) {
    _database.execute(
      'INSERT INTO event_interruptions '
      '(id, event_id, kind, start_utc, start_offset_minutes, start_zone, '
      'end_utc, end_offset_minutes, end_zone, duration_minutes, '
      'placement_unknown, source, created_at_utc) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        interruption.id.value,
        interruption.eventId.value,
        interruption.kind.name,
        interruption.start?.utc.toIso8601String(),
        interruption.start?.offsetMinutes,
        interruption.start?.zoneName,
        interruption.end?.utc.toIso8601String(),
        interruption.end?.offsetMinutes,
        interruption.end?.zoneName,
        interruption.durationMinutes,
        interruption.placementUnknown ? 1 : 0,
        interruption.source.name,
        createdAtUtc.toIso8601String(),
      ],
    );
  }

  CommitResult _applySetNote(SetEventNote operation) {    final event = _eventById(operation.eventId.value);
    if (event == null) {
      return const Rejected(
        DiaryIssue('event', 'The entry is not present on this device.'),
      );
    }
    if (event.personId != operation.personId) {
      return const Rejected(
        DiaryIssue('event', 'The entry belongs to another person.'),
      );
    }
    if (event.revisionId != operation.expectedRevision) {
      return RevisionConflict(event);
    }
    final updated = event.withNote(
      operation.note,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    _updateEventColumns(updated, <String>[
      'note',
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'note');
    _insertOperation(operation, event.id, 'note');
    return Committed(updated);
  }

  CommitResult _applySetTags(SetEventTags operation) {
    final event = _eventById(operation.eventId.value);
    if (event == null) {
      return const Rejected(
        DiaryIssue('event', 'The entry is not present on this device.'),
      );
    }
    if (event.personId != operation.personId) {
      return const Rejected(
        DiaryIssue('event', 'The entry belongs to another person.'),
      );
    }
    if (event.revisionId != operation.expectedRevision) {
      return RevisionConflict(event);
    }
    final tagIds = <TagId>{
      ...operation.tagIds,
      for (final name in operation.tagNames) _ensureTagRow(name, eventId: event.id).id,
    };
    _database.execute(
      'DELETE FROM event_tag_links WHERE event_id = ?',
      <Object?>[event.id.value],
    );
    final now = _nowUtc().toIso8601String();
    for (final tagId in tagIds) {
      _database.execute(
        'INSERT INTO event_tag_links (event_id, tag_id, created_at_utc) '
        'VALUES (?, ?, ?)',
        <Object?>[event.id.value, tagId.value, now],
      );
    }
    final updated = event.withNote(
      event.note,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    _updateEventColumns(updated, <String>[
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'tags');
    _insertOperation(operation, event.id, 'tags');
    return Committed(updated);
  }

  CommitResult _applySetLinks(SetEventLinks operation) {
    final event = _eventById(operation.eventId.value);
    if (event == null) {
      return const Rejected(
        DiaryIssue('event', 'The entry is not present on this device.'),
      );
    }
    if (event.personId != operation.personId) {
      return const Rejected(
        DiaryIssue('event', 'The entry belongs to another person.'),
      );
    }
    if (event.revisionId != operation.expectedRevision) {
      return RevisionConflict(event);
    }
    final drafts = <EventLinkDraft>[];
    for (final draft in operation.links) {
      final issue = EventLink(
        id: EventLinkId(newId()),
        label: draft.label,
        url: draft.url,
        position: 0,
      ).validate();
      if (issue != null) {
        return Rejected(issue);
      }
      drafts.add(draft);
    }
    _database.execute(
      'DELETE FROM event_links WHERE event_id = ?',
      <Object?>[event.id.value],
    );
    final now = _nowUtc().toIso8601String();
    for (var index = 0; index < drafts.length; index++) {
      final draft = drafts[index];
      _database.execute(
        'INSERT INTO event_links '
        '(id, event_id, label, url, position, created_at_utc) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        <Object?>[
          newId(),
          event.id.value,
          draft.label.trim(),
          draft.url.trim(),
          index,
          now,
        ],
      );
    }
    final updated = event.withNote(
      event.note,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    _updateEventColumns(updated, <String>[
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'links');
    _insertOperation(operation, event.id, 'links');
    return Committed(updated);
  }

  CommitResult _applyAnswerQuestion(AnswerQuestion operation) {
    final event = _eventById(operation.eventId.value);
    if (event == null) {
      return const Rejected(
        DiaryIssue('event', 'The entry is not present on this device.'),
      );
    }
    if (event.personId != operation.personId) {
      return const Rejected(
        DiaryIssue('event', 'The entry belongs to another person.'),
      );
    }
    final questionRows = _database.select(
      'SELECT * FROM questions WHERE id = ?',
      <Object?>[operation.questionId.value],
    );
    if (questionRows.isEmpty) {
      return const Rejected(
        DiaryIssue('question', 'The question is not present on this device.'),
      );
    }
    final value = operation.value?.trim() ?? '';
    if (value.isEmpty) {
      _database.execute(
        'DELETE FROM question_answers WHERE question_id = ? AND event_id = ?',
        <Object?>[operation.questionId.value, event.id.value],
      );
    } else {
      final now = _nowUtc().toIso8601String();
      _database.execute(
        'INSERT INTO question_answers '
        '(id, question_id, event_id, value, created_at_utc, modified_at_utc) '
        'VALUES (?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(question_id, event_id) DO UPDATE SET '
        'value = excluded.value, modified_at_utc = excluded.modified_at_utc',
        <Object?>[
          newId(),
          operation.questionId.value,
          event.id.value,
          value,
          now,
          now,
        ],
      );
    }
    final updated = _reviseAnswers(event, operation.requestedAt);
    _insertOperation(operation, event.id, 'answer');
    return Committed(updated);
  }

  EventRecord _reviseAnswers(EventRecord event, DateTime at) {
    final updated = event.withChildChange(
      modifiedAtUtc: at, revisionId: RevisionId(newId()), parentRevisionId: event.revisionId,
    );
    _updateEventColumns(updated, ['modified_at_utc', 'revision_id', 'parent_revision_id']);
    _insertRevision(updated, 'answer');
    return updated;
  }

  CommitResult _applyUndoEnd(UndoEnd operation) {
    final check = _validateEventWrite(
      operation.eventId,
      operation.personId,
      operation.expectedRevision,
    );
    if (check.failure != null) {
      return check.failure!;
    }
    final event = check.event!;
    if (event.end == null) {
      return const Rejected(
        DiaryIssue('end', 'This entry is already open.'),
      );
    }
    final updated = event.withoutEnd(
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    _updateEventColumns(updated, <String>[
      'end_utc',
      'end_offset_minutes',
      'end_zone',
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'undo-end');
    _insertOperation(operation, event.id, 'undo-end');
    return Committed(updated);
  }

  CommitResult _applyRetract(DiaryOperation operation, String kind) {
    final eventId = switch (operation) {
      UndoStart() => operation.eventId,
      DeleteEvent() => operation.eventId,
      _ => throw StateError('Unsupported retraction operation.'),
    };
    final expectedRevision = switch (operation) {
      UndoStart() => operation.expectedRevision,
      DeleteEvent() => operation.expectedRevision,
      _ => throw StateError('Unsupported retraction operation.'),
    };
    final check = _validateEventWrite(
      eventId,
      operation.personId,
      expectedRevision,
    );
    if (check.failure != null) {
      return check.failure!;
    }
    final event = check.event!;
    if (event.isDeleted) {
      return const Rejected(
        DiaryIssue('event', 'This entry is already deleted.'),
      );
    }
    final updated = event.withDeletion(
      operation.requestedAt,
      deletionKind: kind,
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    _updateEventColumns(updated, <String>[
      'deleted_at_utc',
      'deletion_kind',
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, kind);
    _insertOperation(operation, event.id, kind);
    return Committed(updated);
  }

  CommitResult _applyRestore(RestoreEvent operation) {
    final check = _validateEventWrite(
      operation.eventId,
      operation.personId,
      operation.expectedRevision,
    );
    if (check.failure != null) {
      return check.failure!;
    }
    final event = check.event!;
    if (!event.isDeleted) {
      return const Rejected(
        DiaryIssue('event', 'This entry is not deleted.'),
      );
    }
    final updated = event.withRestored(
      modifiedAtUtc: operation.requestedAt,
      revisionId: RevisionId(newId()),
      parentRevisionId: event.revisionId,
    );
    _updateEventColumns(updated, <String>[
      'deleted_at_utc',
      'deletion_kind',
      'modified_at_utc',
      'revision_id',
      'parent_revision_id',
    ]);
    _insertRevision(updated, 'restore');
    _insertOperation(operation, event.id, 'restore');
    return Committed(updated);
  }

  ({EventRecord? event, CommitResult? failure}) _validateEventWrite(
    EventId eventId,
    PersonId personId,
    RevisionId expectedRevision,
  ) {
    final event = _eventById(eventId.value);
    if (event == null) {
      return (
        event: null,
        failure: const Rejected(
          DiaryIssue('event', 'The entry is not present on this device.'),
        ),
      );
    }
    if (event.personId != personId) {
      return (
        event: null,
        failure: const Rejected(
          DiaryIssue('event', 'The entry belongs to another person.'),
        ),
      );
    }
    if (event.revisionId != expectedRevision) {
      return (event: null, failure: RevisionConflict(event));
    }
    return (event: event, failure: null);
  }

  Row? _receiptFor(OperationId operationId) {
    final rows = _database.select(
      'SELECT * FROM operations WHERE operation_id = ?',
      <Object?>[operationId.value],
    );
    return rows.isEmpty ? null : rows.first;
  }

  EventRecord? _eventById(String eventId) {
    final rows = _database.select(
      'SELECT * FROM events WHERE id = ?',
      <Object?>[eventId],
    );
    return rows.isEmpty ? null : eventFromRow(rows.first);
  }

  List<EventStage> _stagesFor(String eventId) {
    final rows = _database.select(
      'SELECT * FROM event_stages WHERE event_id = ?',
      <Object?>[eventId],
    );
    final stages = <EventStage>[
      for (final row in rows)
        EventStage(
          id: StageId(row['id']! as String),
          eventId: EventId(row['event_id']! as String),
          kind: StageKind.values.firstWhere(
            (kind) => kind.name == row['stage_kind'],
            orElse: () => StageKind.inBed,
          ),
          at: Instant(
            utc: DateTime.parse(row['at_utc']! as String).toUtc(),
            offsetMinutes: row['at_offset_minutes']! as int,
            zoneName: row['at_zone'] as String?,
          ),
          source: StageSource.values.firstWhere(
            (source) => source.name == row['source'],
            orElse: () => StageSource.manual,
          ),
        ),
    ];
    stages.sort((a, b) => a.kind.index.compareTo(b.kind.index));
    return stages;
  }

  List<Interruption> _interruptionsFor(String eventId) {
    final rows = _database.select(
      'SELECT * FROM event_interruptions WHERE event_id = ?',
      <Object?>[eventId],
    );
    return sortInterruptions(<Interruption>[
      for (final row in rows) interruptionFromRow(row),
    ]);
  }

  Person? _personById(String personId) {
    final rows = _database.select(
      'SELECT * FROM persons WHERE id = ?',
      <Object?>[personId],
    );
    return rows.isEmpty ? null : personFromRow(rows.first);
  }

  Person? _firstPerson() {
    final rows = _database.select(
      'SELECT * FROM persons ORDER BY created_at_utc ASC, id ASC LIMIT 1',
    );
    return rows.isEmpty ? null : personFromRow(rows.first);
  }

  void _insertPerson(Person person) {
    _database.execute(
      'INSERT INTO persons (id, display_name, created_at_utc) VALUES (?, ?, ?)',
      <Object?>[
        person.id.value,
        person.displayName,
        _nowUtc().toIso8601String(),
      ],
    );
  }

  String? _readSchemaMeta(String key) {
    final rows = _database.select(
      'SELECT value FROM schema_meta WHERE key = ?',
      <Object?>[key],
    );
    return rows.isEmpty ? null : rows.first['value']! as String;
  }

  void _writeSchemaMeta(String key, String value) {
    _database.execute(
      'INSERT INTO schema_meta (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      <Object?>[key, value],
    );
  }

  EventType? _eventTypeById(String typeId) {
    final rows = _database.select(
      'SELECT * FROM event_types WHERE id = ?',
      <Object?>[typeId],
    );
    return rows.isEmpty ? null : eventTypeFromRow(rows.first);
  }

  void _insertEventType(EventType type) {
    _database.execute(
      'INSERT INTO event_types '
      '(id, name, kind, pinned, pinned_position, is_day_milestone, '
      'stage_labels, created_at_utc) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        type.id.value,
        type.name,
        eventTypeKindToRow(type.kind),
        type.pinned ? 1 : 0,
        type.pinnedPosition,
        type.isDayMilestone ? 1 : 0,
        jsonEncode(type.stageLabels),
        _nowUtc().toIso8601String(),
      ],
    );
    recordDefinition(_database, 'event_types', type.id.value);
  }

  void _insertEvent(EventRecord event) {
    final row = eventToRow(event);
    final columns = row.keys.join(', ');
    final placeholders = List<String>.filled(row.length, '?').join(', ');
    _database.execute(
      'INSERT INTO events ($columns) VALUES ($placeholders)',
      row.values.toList(),
    );
  }

  void _updateEventColumns(EventRecord event, List<String> columns) {
    final row = eventToRow(event);
    final assignments = columns.map((column) => '$column = ?').join(', ');
    _database.execute(
      'UPDATE events SET $assignments WHERE id = ?',
      <Object?>[
        for (final column in columns) row[column],
        event.id.value,
      ],
    );
  }

  void _insertRevision(EventRecord event, String kind) {
    _database.execute(
      'INSERT INTO event_revisions '
      '(revision_id, event_id, parent_revision_id, snapshot_json, '
      'created_at_utc, details_json) VALUES (?, ?, ?, ?, ?, ?)',
      <Object?>[
        event.revisionId.value,
        event.id.value,
        event.parentRevisionId?.value,
        jsonEncode(event.toJson()),
        event.modifiedAtUtc.toIso8601String(),
        revisionDetails(_database, event.id.value),
      ],
    );
    _database.execute(
      'INSERT INTO change_log '
      '(event_id, revision_id, changed_at_utc, kind) VALUES (?, ?, ?, ?)',
      <Object?>[
        event.id.value,
        event.revisionId.value,
        event.modifiedAtUtc.toIso8601String(),
        kind,
      ],
    );
  }

  void _insertOperation(
    DiaryOperation operation,
    EventId eventId,
    String kind,
  ) {
    _database.execute(
      'INSERT INTO operations '
      '(operation_id, kind, event_id, requested_at_utc, applied_at_utc) '
      'VALUES (?, ?, ?, ?, ?)',
      <Object?>[
        operation.operationId.value,
        kind,
        eventId.value,
        operation.requestedAt.toIso8601String(),
        _nowUtc().toIso8601String(),
      ],
    );
  }

  DateTime _nowUtc() => DateTime.now().toUtc();

  Tag _tagFromRow(Map<String, Object?> row) {
    return Tag(
      id: TagId(row['id']! as String),
      name: row['name']! as String,
    );
  }

  Tag _ensureTagRow(String name, {EventId? eventId}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw StateError('A tag needs a name.');
    }
    final key = trimmed.toLowerCase();
    final rows = _database.select(
      'SELECT t.* FROM tags t LEFT JOIN event_tag_links l ON l.tag_id=t.id AND l.event_id=? '
      'WHERE name_key=? ORDER BY l.tag_id IS NULL, t.rowid LIMIT 1',
      <Object?>[eventId?.value, key],
    );
    if (rows.isNotEmpty) {
      return _tagFromRow(rows.first);
    }
    final tag = Tag(id: TagId(newId()), name: trimmed);
    _database.execute(
      'INSERT INTO tags (id, name, name_key, created_at_utc) '
      'VALUES (?, ?, ?, ?)',
      <Object?>[
        tag.id.value,
        tag.name,
        key,
        _nowUtc().toIso8601String(),
      ],
    );
    recordDefinition(_database, 'tags', tag.id.value);
    return tag;
  }

  Question _questionFromRow(Map<String, Object?> row) {
    return Question(
      id: QuestionId(row['id']! as String),
      prompt: row['prompt']! as String,
      kind: QuestionKind.values.firstWhere(
        (kind) => kind.name == row['kind'],
        orElse: () => QuestionKind.text,
      ),
      askTiming: AskTiming.values.firstWhere(
        (timing) => timing.name == row['ask_timing'],
        orElse: () => AskTiming.afterEnd,
      ),
      required: (row['required']! as int) == 1,
      position: row['position']! as int,
    );
  }

  bool _questionDue(
    Question question,
    EventRecord event,
    EventType? type, {
    required bool hasLater,
    required bool forEdit,
  }) {
    return switch (question.askTiming) {
      AskTiming.onEdit => forEdit,
      AskTiming.afterStart => true,
      AskTiming.afterEnd =>
        event.end != null || type?.kind == EventTypeKind.instant,
      AskTiming.nextStart => hasLater,
    };
  }

  Set<EventId> _hasLaterByEvent(List<EventRecord> events) {
    final groups = <String, List<EventRecord>>{};
    for (final event in events) {
      final key = '${event.personId.value}|${event.typeId.value}';
      groups.putIfAbsent(key, () => <EventRecord>[]).add(event);
    }
    final result = <EventId>{};
    for (final group in groups.values) {
      group.sort((a, b) => a.start.utc.compareTo(b.start.utc));
      for (var index = 0; index < group.length - 1; index++) {
        for (var later = index + 1; later < group.length; later++) {
          if (group[later].start.utc.isAfter(group[index].start.utc)) {
            result.add(group[index].id);
            break;
          }
        }
      }
    }
    return result;
  }

  bool _hasLaterEvent(PersonId personId, EventRecord event) {
    final rows = _database.select(
      'SELECT 1 AS present FROM events WHERE person_id = ? AND type_id = ? '
      'AND deleted_at_utc IS NULL AND start_utc > ? LIMIT 1',
      <Object?>[
        personId.value,
        event.typeId.value,
        event.start.utc.toIso8601String(),
      ],
    );
    return rows.isNotEmpty;
  }
}
