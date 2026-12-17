import 'dart:convert';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/sleep_import/reader.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';
import 'package:circalog/domain/stage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/exchange_fixture.dart';
import '../support/fixtures.dart';
import '../support/sleep_import_files.dart';

void main() {
  for (final format in ['Sleepmeter', 'Sleep as Android']) {
    test(
      '$format preserves multiple interruptions through preview and import',
      () async {
        final source = format == 'Sleepmeter'
            ? sleepText(
                'wake,sleep,bedtime,holes,type,dreams,aid,hindrances,tags,quality,notes\n'
                '"2024-10-27T00:00:00+0200","2024-10-26T00:00:00+0200","2024-10-26T00:00:00+0200",'
                '30-40|60-75,night,,,,,8,Synthetic\n',
              )
            : sleepText(
                '$androidSleepHeader,"Event","Event","Event","Event"\r\n'
                '"1729985400000","UTC","26. 10. 2024 23:30","27. 10. 2024 02:30","",'
                '"3.000","4","Synthetic","","","","","","","",'
                '"AWAKE_START-1729987200000","AWAKE_END-1729987800000",'
                '"AWAKE_START-1729989000000","AWAKE_END-1729989900000"\r\n',
              );
        final db = await diary();
        final person = await db.createPerson(inezPerson());
        final parsed = readSleepDiary(source);
        expect(parsed.records.single.gaps, hasLength(2));
        final review = db.sleepImport.preview(parsed, person);
        expect(review.plan.counts.newEvents, 1);
        review.plan.importApply();
        final entry = (await db.history(person.id)).single;
        final interruptions = await db.interruptionsFor(entry.id);
        expect(interruptions, hasLength(2));
        expect(interruptions.map((gap) => gap.labelledDuration), [
          const Duration(minutes: 10),
          const Duration(minutes: 15),
        ]);
        expect(interruptions.map((gap) => gap.start), everyElement(isNotNull));
        expect(interruptions.map((gap) => gap.end), everyElement(isNotNull));
      },
    );
  }

  test('large UTF-8 notes just below the budget reject bounded interruptions before staging', () async {
    const budget = 8 * 1024 * 1024;
    final db = await diary();
    final person = await db.createPerson(inezPerson());
    final fullNote = '€' * 65536; // 196,608 UTF-8 bytes, the field maximum.
    final partialNote = '€' * 21845; // 65,535 UTF-8 bytes.
    String stamp(int day) {
      final value = DateTime.utc(2024, 1, 1).add(Duration(days: day));
      String two(int number) => number.toString().padLeft(2, '0');
      return '${value.year}-${two(value.month)}-${two(value.day)}'
          'T00:00:00+0200';
    }

    String source(String firstHoles) {
      final lines = <String>[
        'wake,sleep,bedtime,holes,type,dreams,aid,hindrances,tags,quality,notes',
        for (var record = 0; record < 43; record++)
          [
            stamp(record + 1),
            stamp(record),
            stamp(record),
            record == 0 ? firstHoles : '',
            '',
            '',
            '',
            '',
            '',
            '8',
            record < 42 ? fullNote : partialNote,
          ].join(','),
      ];
      return lines.join('\n');
    }

    final baseline = readSleepDiary(sleepText(source('')));
    expect(baseline.records, hasLength(43));
    final noteBytes = baseline.records.fold<int>(
      0,
      (sum, record) => sum + utf8.encode(record.note).length,
    );
    expect(noteBytes, 42 * 65536 * 3 + 21845 * 3);
    expect(noteBytes, inInclusiveRange(budget - 66 * 1024, budget));
    final withoutGaps = db.sleepImport.preview(baseline, person);
    expect(withoutGaps.plan.counts.newEvents, 43);
    expect(await db.history(person.id), isEmpty);
    expect(db.imports.hasRecovery, isFalse);

    final holes = [for (var i = 0; i < 500; i++) '${i * 2}-${i * 2 + 1}']
        .join('|');
    expect(
      utf8.encode(source(holes)).length,
      lessThanOrEqualTo(16 * 1024 * 1024),
    );
    final withGaps = readSleepDiary(sleepText(source(holes)));
    expect(withGaps.records.first.gaps, hasLength(500));
    expect(
      () => db.sleepImport.preview(withGaps, person),
      throwsA(
        isA<ReviewRequired>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('source details and interruptions'),
            contains('8 MiB budget'),
            contains('shorter date range'),
          ),
        ),
      ),
    );
    expect(await db.history(person.id), isEmpty);
    expect(db.imports.hasRecovery, isFalse);
    expect(db.imports.recovery, isNull);
  });

  test('import stays scoped, survives correction, and previews source edits as conflicts', () async {
    final db = await diary();
    final first = await db.createPerson(inezPerson());
    final second = await db.createPerson(leoPerson());
    final source = readSleepDiary(sleepText(androidSleepFixture));
    final review = db.sleepImport.preview(source, first);
    expect(await db.history(first.id), isEmpty);
    expect(review.plan.counts.newEvents, 1);
    review.plan.importApply();
    final entry = (await db.history(first.id)).single;
    expect(entry.typeId.value, isNot('t-sleep'));
    expect(
      (await db.interruptionsFor(entry.id)).single.source,
      StageSource.import,
    );
    expect(
      (await db.detailsFor(entry)).importedSource?['format'],
      'Sleep as Android',
    );
    expect(await db.tags(), isEmpty);
    expect(await db.history(second.id), isEmpty);
    expect(db.imports.recovery!.counts['events'], 0);

    final edited = await annotate(db, entry, 'My correction');
    expect((await db.detailsFor(edited)).importedSource, isNotNull);
    expect(
      db.sleepImport.preview(source, first).plan.counts.hasChanges,
      isFalse,
    );
    final changed = readSleepDiary(
      sleepText(androidSleepFixture.replaceFirst('Quiet', 'Changed upstream')),
    );
    final competing = db.sleepImport.preview(changed, first).plan;
    expect(competing.counts.conflicts, 1);
    competing.importApply();
    expect((await db.history(first.id)).single.note, 'My correction');
    expect(db.imports.conflicts.single.incoming, contains('Changed upstream'));
    expect(
      db.exports
          .exportSnapshot(ExportScope.person, personId: second.id)
          .counts['events'],
      0,
    );
  });

  test('failed confirmation, replay after deletion and absent owners leave no partial writes', () async {
    final db = await diary();
    final person = await db.createPerson(inezPerson());
    final source = readSleepDiary(
      sleepText('sid,start,stop,rating\n1,1717452000000,1717480800000,4\n'),
    );
    final failed = db.sleepImport.preview(source, person).plan;
    expect(
      () => failed.importApply(
        beforeCommit: () => throw StateError('synthetic fault'),
      ),
      throwsStateError,
    );
    expect(await db.history(person.id), isEmpty);
    expect(db.imports.hasRecovery, isFalse);
    final plan = db.sleepImport.preview(source, person).plan;
    plan.importApply();
    final entry = (await db.history(person.id)).single;
    await db.apply(
      DeleteEvent(
        operationId: const OperationId('delete-import'),
        personId: person.id,
        eventId: entry.id,
        requestedAt: DateTime.utc(2024, 6, 5),
        expectedRevision: entry.revisionId,
      ),
    );
    expect(await db.history(person.id), isEmpty);
    expect(
      db.sleepImport.preview(source, person).plan.counts.hasChanges,
      isFalse,
    );
    expect(
      () => db.sleepImport.preview(
        source,
        const Person(id: PersonId('unknown'), displayName: 'Another diary'),
      ),
      throwsA(isA<ReviewRequired>()),
    );
  });

  test('a separate profile and the rows arrive together; an incomplete record is not an active timer', () async {
    final db = await diary();
    final existing = await db.createPerson(inezPerson());
    const newPerson = Person(
      id: PersonId('import-target'),
      displayName: 'Inez',
    );
    final source = readSleepDiary(
      sleepText(
        '{"file_format":"Standard","records":[{"status":"asleep","start":1717452000000}]}',
      ),
    );
    final preview = db.sleepImport.preview(source, newPerson, newPerson: true);
    expect(await db.people(), hasLength(1));
    expect(preview.warnings.join(' '), contains('end'));
    preview.plan.importApply();
    final event = (await db.history(newPerson.id)).single;
    expect(await db.history(existing.id), isEmpty);
    expect(
      (await db.types())
          .singleWhere((type) => type.id == event.typeId)
          .isInterval,
      isFalse,
    );
  });
}
