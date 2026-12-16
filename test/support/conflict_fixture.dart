import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';

import 'fixtures.dart';

final fridayOriginal = atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris');
final laptopStart = atUtc(2026, 12, 11, 23, 0, 60, 'Europe/Paris');
final phoneStart = atUtc(2026, 12, 11, 23, 15, 60, 'Europe/Paris');
final fixedEnd = atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris');
final gapStart = atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris');
final gapEnd = atUtc(2026, 12, 12, 2, 20, 60, 'Europe/Paris');
final saturdayStart = atUtc(2026, 12, 12, 0, 5, 60, 'Europe/Paris');

PortableSnapshot personFile(SqliteStore db) =>
    db.exports.exportSnapshot(ExportScope.person, personId: inezPerson().id);

ImportPreview previewFile(
  SqliteStore db,
  PortableSnapshot file, {
  bool first = false,
}) {
  final id = inezPerson().id;
  return db.imports.stage(file.bytes).importPreview({id: first ? null : id});
}

Future<EventRecord> fridayNight(SqliteStore diary) async {
  final owner = await diary.createPerson(inezPerson());
  final night = (await diary.apply(
    CreateEvent(
      operationId: const OperationId('friday-night'),
      personId: owner.id,
      requestedAt: fixedEnd.utc,
      typeId: sleepType().id,
      start: fridayOriginal,
      end: fixedEnd,
    ),
  ) as Committed).event;
  return (await diary.apply(
    AddInterruption.known(
      operationId: const OperationId('saturday-gap'),
      personId: owner.id,
      requestedAt: fixedEnd.utc,
      eventId: night.id,
      start: gapStart,
      end: gapEnd,
      expectedRevision: night.revisionId,
    ),
  ) as Committed).event;
}

Future<EventRecord> reviseStart(
  SqliteStore db,
  EventRecord event,
  Instant value,
) async => (await db.apply(
  CorrectStart(
    operationId: OperationId(newId()),
    personId: event.personId,
    requestedAt: fixedEnd.utc,
    eventId: event.id,
    start: value,
    expectedRevision: event.revisionId,
    anchorDatedGaps: true,
  ),
) as Committed).event;

Future<EventRecord> deleteNight(SqliteStore db, EventRecord event) async =>
    (await db.apply(
      DeleteEvent(
        operationId: OperationId(newId()),
        personId: event.personId,
        requestedAt: fixedEnd.utc,
        eventId: event.id,
        expectedRevision: event.revisionId,
      ),
    ) as Committed).event;

Future<EventRecord> forkFriday(SqliteStore laptop, SqliteStore phone) async {
  final original = await fridayNight(laptop);
  previewFile(phone, personFile(laptop), first: true).importApply();
  await reviseStart(laptop, original, laptopStart);
  await reviseStart(phone, original, phoneStart);
  return original;
}
