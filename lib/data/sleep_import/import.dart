import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/person.dart';
import '../../domain/stage.dart';
import '../export_service.dart';
import '../import_service.dart';
import '../mapping.dart';
import '../schema.dart';
import 'reader.dart';

typedef SleepImportReview = ({
  SleepFileFormat format,
  ImportPreview plan,
  int repeatedInFile,
  int skipped,
  List<String> warnings,
});

/// Projects a bounded external diary into the normal M8 import transaction.
/// Only configuration and data necessary for this one destination enter staging.
final class SleepImport {
  SleepImport(this._db);
  final Database _db;
  static const eventPrefix = 'sleep-file-v1:';
  static const detailsKey = 'sleep_file_import_v1';

  SleepImportReview preview(
    SleepDiaryRead diary,
    Person destination, {
    bool newPerson = false,
  }) {
    final stamp = diaryStamp(_db);
    final existing = _db.select('SELECT * FROM persons WHERE id=?', [
      destination.id.value,
    ]).firstOrNull;
    if ((existing == null) != newPerson ||
        destination.validate() != null ||
        destination.displayName.length > 120) {
      throw const ReviewRequired(
        'Choose an existing diary or enter a name for a separate new diary.',
      );
    }

    final warnings = <String>{...diary.warnings};
    final candidates =
        <String, Map<String, (SleepImportRecord, EventType, String)>>{};
    var repeats = 0, skipped = diary.skipped, payloadBytes = 0;
    final seen = <String, int>{};
    for (final record in diary.records) {
      final type = _definition(record);
      final details = _encodeCanonical({
        detailsKey: {
          'format': diary.format.label,
          'reported kind': record.kind.name,
          'recorded start': record.start.toJson(),
          if (record.end != null) 'recorded end': record.end!.toJson(),
          if (record.sourceId != null) 'source record ID': record.sourceId,
          'creation time unavailable': true,
          'values': record.details,
        },
      });
      final gaps = [
        for (final gap in record.gaps)
          [gap.start?.toJson(), gap.end?.toJson(), gap.minutes],
      ];
      final revision = _digest([
        record.note,
        details,
        record.inBed?.toJson(),
        ...gaps,
      ]);
      final id =
          '$eventPrefix${_digest([destination.id.value, diary.format.name, record.sourceId ?? revision])}';
      final versions = candidates[id] ??= {};
      if (versions.containsKey(revision)) {
        repeats++;
      } else {
        versions[revision] = (record, type, details);
        payloadBytes +=
            utf8.encode(details).length +
            utf8.encode(record.note).length +
            utf8.encode(_encodeCanonical(gaps)).length;
        if (payloadBytes > 8 * 1024 * 1024) {
          throw const ReviewRequired(
            'Imported source details and interruptions exceed the 8 MiB budget. Split the source file or export a shorter date range and try again.',
          );
        }
      }
      seen.update(id, (count) => count + 1, ifAbsent: () => 1);
    }
    final stage = sqlite3.openInMemory();
    try {
      stage.execute('PRAGMA foreign_keys=ON');
      migrateToLatest(stage);
      insertRow(
        stage,
        'persons',
        existing ??
            {
              'id': destination.id.value,
              'display_name': destination.displayName.trim(),
              'created_at_utc': DateTime.now().toUtc().toIso8601String(),
            },
      );
      for (final candidate in candidates.entries) {
        final versions = candidate.value;
        if (versions.length != 1) {
          skipped += seen[candidate.key]!;
          repeats -= seen[candidate.key]! - versions.length;
          warnings.add(
            'Conflicting versions of the same source ID in this file were skipped. Keep one version per source ID and try again.',
          );
          continue;
        }
        final version = versions.entries.single;
        final (record, type, details) = version.value;
        if (!type.isInterval && record.end == null) {
          warnings.add(
            'Records without an end are historical markers. They do not start a timer or enter sleep totals.',
          );
        }
        _putDefinition(stage, type);
        _putRecord(
          stage,
          destination.id,
          candidate.key,
          version.key,
          record,
          type,
          details,
        );
      }
      if (stage.select('SELECT 1 FROM events LIMIT 1').isEmpty) {
        throw const ReviewRequired(
          'No entries can be imported. Review competing or incomplete source records.',
        );
      }
      final snapshot = ExportService(stage)
          .exportSnapshot(ExportScope.person, personId: destination.id);
      checkDiary(_db, stamp);
      final staged = ImportService(_db).stage(snapshot.bytes);
      checkDiary(_db, stamp);
      return (
        format: diary.format,
        plan: staged.importPreview({
          destination.id: newPerson ? null : destination.id,
        }),
        repeatedInFile: repeats,
        skipped: skipped,
        warnings: List.unmodifiable(warnings),
      );
    } finally {
      stage.close();
    }
  }

  void _putDefinition(Database stage, EventType type) {
    final id = type.id.value;
    if (stage.select('SELECT 1 FROM event_types WHERE id=?', [id]).isNotEmpty) {
      return;
    }
    final existing = _db.select('SELECT * FROM event_types WHERE id=?', [
      id,
    ]).firstOrNull;
    final revisions = _db.select(
      "SELECT * FROM definition_revisions WHERE family='event_types' AND definition_id=?",
      [id],
    );
    if (existing != null) {
      if (existing['kind'] != type.kind.name) {
        throw const ReviewRequired(
          'The diary has changed the kind of a required entry type. Correct the type before importing.',
        );
      }
      insertRow(stage, 'event_types', existing);
      for (final revision in revisions) {
        insertRow(stage, 'definition_revisions', revision);
      }
    } else {
      if (revisions.isNotEmpty) {
        throw const ReviewRequired(
          'A required import entry type was removed. Restore it before importing.',
        );
      }
      final row = {
        ...eventTypeToRow(type),
        'created_at_utc': DateTime.utc(1970).toIso8601String(),
      };
      insertRow(stage, 'event_types', row);
      insertRow(stage, 'definition_revisions', {
        'revision_id': '$eventPrefix$id',
        'family': 'event_types',
        'definition_id': id,
        'snapshot_json': jsonEncode(
          stage.select('SELECT * FROM event_types WHERE id=?', [id]).single,
        ),
        'state': 'head',
      });
    }
  }
}

EventType _definition(SleepImportRecord record) {
  final end = record.end;
  if (end == null || !end.utc.isAfter(record.start.utc)) {
    return const EventType(
      id: EventTypeId('source-diary-marker'),
      name: 'Imported diary marker',
      kind: EventTypeKind.instant,
    );
  }
  final (id, name) = switch (record.kind) {
    SleepRecordKind.asleep => ('t-sleep', 'Sleep'),
    SleepRecordKind.awake => ('source-diary-awake', 'Imported awake'),
    SleepRecordKind.inBed => ('source-diary-in-bed', 'Imported time in bed'),
    SleepRecordKind.recording => (
      'source-diary-recording',
      'Sleep tracking record',
    ),
    SleepRecordKind.activity => ('source-diary-activity', 'Recorded activity'),
    SleepRecordKind.inactivity => (
      'source-diary-inactivity',
      'Estimated inactivity',
    ),
  };
  return EventType(
    id: EventTypeId(id),
    name: name,
    kind: EventTypeKind.interval,
    pinned: id == 't-sleep',
  );
}

void _putRecord(
  Database stage,
  PersonId owner,
  String id,
  String digest,
  SleepImportRecord record,
  EventType type,
  String extra,
) {
  final revision = '$id:$digest';
  final start = record.inBed ?? record.start;
  final event = EventRecord(
    id: EventId(id),
    personId: owner,
    typeId: type.id,
    start: start,
    end: type.isInterval ? record.end : null,
    note: record.note,
    // Unknown source creation/modification times are explicitly flagged in
    // provenance. A deterministic bookkeeping instant keeps replays portable.
    createdAtUtc: record.start.utc,
    modifiedAtUtc: record.start.utc,
    revisionId: RevisionId(revision),
  );
  insertRow(stage, 'events', {...eventToRow(event), 'additional_data': extra});
  final stamped = record.start.utc.toIso8601String();
  final stages = {
    if (record.inBed != null && type.isInterval) StageKind.inBed: record.inBed!,
    if (record.kind == SleepRecordKind.asleep && type.isInterval) ...{
      StageKind.sleepStart: record.start,
      StageKind.wake: record.end!,
    },
  };
  for (final entry in stages.entries) {
    insertRow(stage, 'event_stages', {
      // Revision-specific child identities are distinct in competing versions.
      'id': '$revision:${entry.key.name}',
      'event_id': id,
      'stage_kind': entry.key.name,
      ..._instantColumns('at', entry.value),
      'source': StageSource.import.name,
      'created_at_utc': stamped,
    });
  }
  for (final (index, gap) in record.gaps.indexed) {
    insertRow(stage, 'event_interruptions', {
      'id': '$revision:gap:$index',
      'event_id': id,
      'kind': 'awake',
      ..._instantColumns('start', gap.start),
      ..._instantColumns('end', gap.end),
      'duration_minutes': gap.minutes,
      'placement_unknown': gap.minutes == null ? 0 : 1,
      'source': StageSource.import.name,
      'created_at_utc': stamped,
    });
  }
  insertRow(stage, 'event_revisions', {
    'revision_id': revision,
    'event_id': id,
    'snapshot_json': jsonEncode(event.toJson()),
    'created_at_utc': stamped,
    'details_json': revisionDetails(stage, id),
  });
}

Map<String, Object?> _instantColumns(String prefix, Instant? instant) => {
  '${prefix}_utc': instant?.utc.toIso8601String(),
  '${prefix}_offset_minutes': instant?.offsetMinutes,
  '${prefix}_zone': instant?.zoneName,
};

Object? _canonical(Object? data) => switch (data) {
  Map<String, Object?> value => {
    for (final key in value.keys.toList()..sort()) key: _canonical(value[key]),
  },
  List<Object?> value => value.map(_canonical).toList(),
  _ => data,
};

String _encodeCanonical(Object? data) => jsonEncode(_canonical(data));
String _digest(Object data) =>
    sha256.convert(utf8.encode(_encodeCanonical(data))).toString();
