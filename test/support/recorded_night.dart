import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/stage.dart';

import 'fixtures.dart';

/// A night with distinct bed and sleep boundaries, including a dated interruption.
Future<EventRecord> recordedNight(
  SqliteStore store,
  PersonId person, {
  bool uncertain = false,
  bool bedOnly = false,
}) async {
  Instant at(int day, int hour, [int minute = 0]) =>
      atUtc(2026, 12, day, hour, minute, 60, 'Europe/Paris');
  final start = at(10, 23);
  final end = at(11, 8);
  Future<EventRecord> save(DiaryOperation operation) async =>
      (await store.apply(operation) as Committed).event;
  var event = await save(
    CreateEvent(
      operationId: const OperationId('bed'),
      personId: person,
      requestedAt: end.utc,
      typeId: sleepType().id,
      start: start,
      end: end,
    ),
  );
  for (final (kind, time) in [
    (StageKind.inBed, start),
    if (!bedOnly) (StageKind.sleepStart, at(10, 23, 30)),
    if (!bedOnly) (StageKind.wake, at(11, 7)),
    (StageKind.outOfBed, end),
  ]) {
    event = await save(
      SetStage(
        operationId: OperationId('stage-${kind.name}'),
        personId: person,
        requestedAt: end.utc,
        eventId: event.id,
        kind: kind,
        at: time,
        expectedRevision: event.revisionId,
      ),
    );
  }
  if (bedOnly) return event;
  event = await save(
    AddInterruption.known(
      operationId: const OperationId('awake'),
      personId: person,
      requestedAt: end.utc,
      eventId: event.id,
      start: at(11, 2),
      end: at(11, 2, 20),
      expectedRevision: event.revisionId,
    ),
  );
  if (uncertain) {
    event = await save(
      AddInterruption.unknown(
        operationId: const OperationId('unknown'),
        personId: person,
        requestedAt: end.utc,
        eventId: event.id,
        durationMinutes: 15,
        expectedRevision: event.revisionId,
      ),
    );
  }
  return event;
}
