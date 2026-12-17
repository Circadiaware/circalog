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
