import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../domain/event.dart';
import '../domain/ids.dart';
import '../domain/instant.dart';
import 'export_service.dart';
import 'import_service.dart';
import 'mapping.dart';
import 'schema.dart';

/// Values from an explicitly identified entry, not a guessed external file layout. Each pair is start and end in elapsed minutes from the original start, never start and duration.
final class LegacyEntry {
  const LegacyEntry({
    required this.id,
    this.start,
    this.end,
    this.created,
    this.modified,
    this.tagIds = const [],
    this.gaps = const [],
    this.note = '',
    this.additionalData = const {},
  });
  final String id, note;
  final Instant? start, end;
  final DateTime? created, modified;
  final List<TagId> tagIds;
  final List<(int?, int?)> gaps;
  final DataRow additionalData;
}

typedef LegacyReview = ({
  int matched,
  int uncertain,
  int lost,
  List<String> issues,
  ImportPreview? importPlan,
});

class LegacyImport {
  LegacyImport(this._db);
  final Database _db;
  static const _sleep = 't-sleep';

  /// Matched and uncertain count tag links and gaps; lost counts unusable entries. Unknown fields and unplaced values remain on the entry for later interpretation.
  LegacyReview preview(PersonId owner, List<LegacyEntry> entries) {
    final stage = sqlite3.openInMemory();
    try {
      stage.execute('PRAGMA foreign_keys=ON');
      migrateToLatest(stage);
      final people = _db.select('SELECT * FROM persons WHERE id=?', [
        owner.value,
      ]);
      if (people.isEmpty) {
        throw const ReviewRequired('Select an existing person.');
      }
      insertRow(stage, 'persons', people.single);
      bool definition(String family, String id) {
        if (stage.select('SELECT 1 FROM $family WHERE id=?', [id]).isNotEmpty) {
          return true;
        }
        final row = _db.select('SELECT * FROM $family WHERE id=?', [
          id,
        ]).firstOrNull;
        if (row == null) return false;
        insertRow(stage, family, row);
        for (final version in _db.select(
          'SELECT * FROM definition_revisions WHERE family=? AND definition_id=?',
          [family, id],
        )) {
          insertRow(stage, 'definition_revisions', version);
        }
        return true;
      }

      if (!definition('event_types', _sleep) ||
          stage.select('SELECT kind FROM event_types').single['kind'] !=
              'interval') {
        throw const ReviewRequired(
          'This conversion needs the Sleep interval definition.',
        );
      }
      final issues = <String>[];
      var matched = 0, uncertain = 0, lost = 0;
      final ids = <String>{};
      for (final entry in entries) {
        final id = entry.id;
        final start = entry.start, end = entry.end;
        if (id.trim().isEmpty ||
            start == null ||
            (end != null && !end.utc.isAfter(start.utc)) ||
            !ids.add(id)) {
          lost++;
          issues.add('$id: skipped. Check the source ID, start and end.');
          continue;
        }
        final revision = 'legacy:$id';
        final prior = _db.select(
          'SELECT snapshot_json FROM event_revisions WHERE revision_id=?',
          [revision],
        ).firstOrNull;
        final original = prior == null
            ? null
            : EventRecord.fromJson(
                jsonDecode(prior['snapshot_json'] as String),
              );
        final created =
            entry.created?.toUtc() ??
            original?.createdAtUtc ??
            DateTime.now().toUtc();
        final event = EventRecord(
          id: EventId(id),
          personId: owner,
          typeId: const EventTypeId(_sleep),
          start: start,
          end: end,
          note: entry.note,
          createdAtUtc: created,
          modifiedAtUtc: entry.modified?.toUtc() ?? created,
          revisionId: RevisionId(revision),
        );
        insertRow(stage, 'events', eventToRow(event));
        final unmatched = <String>[];
        final unclear = <List<int?>>[];
        for (final tag in entry.tagIds.toSet()) {
          if (!definition('tags', tag.value)) {
            unmatched.add(tag.value);
            issues.add('$id: unknown tag ID ${tag.value}. Kept as extra data.');
          } else {
            matched++;
            stage.execute('INSERT INTO event_tag_links VALUES (?,?,?)', [
              id,
              tag.value,
              created.toIso8601String(),
            ]);
          }
        }
        for (final (index, (from, to)) in entry.gaps.indexed) {
          if (from == null ||
              to == null ||
              from < 0 ||
              to <= from ||
              end == null ||
              to > end.utc.difference(start.utc).inMinutes ||
              start.offsetMinutes != end.offsetMinutes ||
              start.zoneName != end.zoneName) {
            unclear.add([from, to]);
            issues.add(
              '$id: gap ${index + 1} cannot be placed reliably. Kept as extra data.',
            );
            continue;
          }
          matched++;
          stage.execute(
            '''INSERT INTO event_interruptions
            (id,event_id,kind,start_utc,start_offset_minutes,start_zone,end_utc,end_offset_minutes,end_zone,placement_unknown,source,created_at_utc)
            VALUES (?,?,'awake',?,?,?,?,?,?,0,'import',?)''',
            [
              '$revision:gap:$index',
              id,
              for (final minute in [from, to]) ...[
                start.utc.add(Duration(minutes: minute)).toIso8601String(),
                start.offsetMinutes,
                start.zoneName,
              ],
              created.toIso8601String(),
            ],
          );
        }
        uncertain += unmatched.length + unclear.length;
        final extra = {...entry.additionalData};
        var metadata = 'legacy';
        while (extra.containsKey(metadata)) {
          metadata = '_$metadata';
        }
        extra[metadata] = {
          'unmatched_tags': unmatched,
          'uncertain_gaps': unclear,
          if (entry.created == null) 'created_at_import': true,
        };
        stage.execute('UPDATE events SET additional_data=? WHERE id=?', [
          jsonEncode(extra),
          id,
        ]);
        insertRow(stage, 'event_revisions', {
          'revision_id': revision,
          'event_id': id,
          'snapshot_json': jsonEncode(event.toJson()),
          'created_at_utc': event.modifiedAtUtc.toIso8601String(),
          'details_json': revisionDetails(stage, id),
        });
      }
      final file = ids.isEmpty
          ? null
          : ExportService(stage)
                .exportSnapshot(ExportScope.person, personId: owner);
      return (
        matched: matched,
        uncertain: uncertain,
        lost: lost,
        issues: List<String>.unmodifiable(issues),
        importPlan: file == null
            ? null
            : ImportService(_db)
                  .stage(file.bytes)
                  .importPreview({owner: owner}),
      );
    } finally {
      stage.close();
    }
  }
}
