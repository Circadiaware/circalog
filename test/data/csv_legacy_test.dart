import 'dart:convert';

import 'package:circalog/data/csv_export.dart';
import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/legacy_import.dart';
import 'package:circalog/domain/ids.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/exchange_fixture.dart';
import '../support/fixtures.dart';

void main() {
  test('CSV definitions precede records, quoted text stays in one field, local settings are absent', () async {
    final db = await diary();
    final night = await richNight(db);
    await annotate(db, night, '=1+1,"a"\nété');
    db.settings.write('setting', 'Private');
    final csv = utf8.decode(
      analysisCsv(db.exports.exportSnapshot(ExportScope.household)),
    );
    expect(
      csv,
      startsWith(
        'record,id,name,person_id,type_id,start_utc,start_offset_minutes,start_zone,end_utc,',
      ),
    );
    expect(csv, contains('event_types,t-sleep,Sleep,'));
    expect(
      csv.indexOf('questions,q-mood,Mood?,'),
      lessThan(csv.indexOf('events,${night.id.value},')),
    );
    expect(
      csv,
      contains(
        'events,${night.id.value},Sleep,p-inez,t-sleep,${bedtime.utc.toIso8601String()},120,Europe/Paris,',
      ),
    );
    expect(csv, contains('"\'=1+1,""a""\nété"'));
    expect(csv, contains('Calm'));
    expect(csv, contains('light_observations'));
    expect(csv, isNot(contains('Private')));
    final defs = utf8.decode(
      analysisCsv(db.exports.exportSnapshot(ExportScope.definitions)),
    );
    expect(defs, contains('tags,'));
    expect(defs, isNot(contains('p-inez')));
  });

  test('review converts relative endpoints, keeps unmatched fields and does not apply on cancel', () async {
    final db = await diary();
    final owner = await db.createPerson(inezPerson());
    final tag = await db.ensureTag('Quiet');
    final rows = [
      LegacyEntry(
        id: 'entry1',
        start: bedtime,
        end: atUtc(2026, 10, 25, 2, 30, 120, 'Europe/Paris'),
        tagIds: [tag.id, const TagId('Quiet')],
        gaps: const [(10, 40), (null, 4)],
        additionalData: const {
          'unexpected': {'score': 7},
        },
      ),
      const LegacyEntry(id: 'missingStart'),
    ];
    LegacyReview preview() => db.legacy.preview(owner.id, rows);
    final cancelled = preview();
    expect(cancelled.matched, 2);
    expect(cancelled.uncertain, 2);
    expect(cancelled.lost, 1);
    expect(cancelled.issues.join(' '), contains('missingStart'));
    expect(cancelled.importPlan!.counts.newEvents, 1);
    expect(await db.history(owner.id), isEmpty);
    cancelled.importPlan!.cancel();
    expect(
      () => cancelled.importPlan!.importApply(),
      throwsA(isA<ReviewRequired>()),
    );
    expect(await db.history(owner.id), isEmpty);
    preview().importPlan!.importApply();
    expect(preview().importPlan!.counts.hasChanges, isFalse);
    final saved = (await db.history(owner.id)).single;
    expect(saved.id.value, 'entry1');
    expect((await db.detailsFor(saved)).tags.single.id, tag.id);
    final gap = (await db.interruptionsFor(saved.id)).single;
    expect(gap.start!.utc, bedtime.utc.add(const Duration(minutes: 10)));
    expect(gap.knownDuration, const Duration(minutes: 30));
    final file = db.exports.exportSnapshot(
      ExportScope.person,
      personId: owner.id,
    );
    final dst = await diary();
    dst.imports.stage(file.bytes).importPreview({owner.id: null}).importApply();
    dst.exports.exportSnapshot(ExportScope.household).read((data) {
      final extras = jsonDecode(
        data
                .select('SELECT additional_data FROM events')
                .single['additional_data']
            as String,
      );
      expect(extras['unexpected']['score'], 7);
      expect(extras['legacy']['unmatched_tags'], ['Quiet']);
      expect(extras['legacy']['uncertain_gaps'], [
        [null, 4],
      ]);
    });
  });

  test(
    'no guess at a zone transition, negative offset or invalid endpoint',
    () async {
      final db = await diary();
      final person = await db.createPerson(inezPerson());
      final report = db.legacy.preview(person.id, [
        LegacyEntry(
          id: 'dst',
          start: bedtime,
          end: morning,
          gaps: const [(10, 35), (-5, 9)],
        ),
        LegacyEntry(id: 'backwards', start: morning, end: bedtime),
      ]);
      expect(report.uncertain, 2);
      expect(report.lost, 1);
      report.importPlan!.importApply();
      expect(await db.interruptionsFor(const EventId('dst')), isEmpty);
    },
  );
}
