import 'dart:io';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/domain/stage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'temp_database.dart';

final bedtime = atUtc(2026, 10, 25, 1, 30, 120, 'Europe/Paris');
final morning = atUtc(2026, 10, 25, 2, 30, 60, 'Europe/Paris');
const mood = Question(
  id: QuestionId('q-mood'),
  prompt: 'Mood?',
  kind: QuestionKind.text,
  askTiming: AskTiming.onEdit,
);

Future<SqliteStore> diary({String? path}) async {
  final file = path ?? await tempDatabasePath();
  final store = await SqliteStore.open(file);
  addTearDown(() async {
    await store.close();
    if (path == null) {
      await removeDatabaseFiles(file);
      expect(File(file).parent.existsSync(), isFalse);
    }
  });
  await store.ensureDefaultTypes();
  return store;
}

Future<EventRecord> startNight(SqliteStore store) async {
  final owner = await store.createPerson(inezPerson());
  return (await store.apply(
    StartEvent(
      operationId: const OperationId('bedtime'),
      personId: owner.id,
      requestedAt: bedtime.utc,
      typeId: sleepType().id,
      start: bedtime,
    ),
  ) as Committed).event;
}

Future<EventRecord> closedSleep(
  SqliteStore store,
  PersonId person,
  String operation, {
  int hour = 3,
}) async {
  final start = atUtc(2026, 10, 25, hour, 0, 60, 'Europe/Paris');
  return (await store.apply(
    CreateEvent(
      operationId: OperationId(operation),
      personId: person,
      requestedAt: start.utc,
      typeId: sleepType().id,
      start: start,
      end: atUtc(2026, 10, 25, hour + 1, 0, 60, 'Europe/Paris'),
    ),
  ) as Committed).event;
}

Future<EventRecord> annotate(
  SqliteStore store,
  EventRecord event,
  String note,
) async => (await store.apply(
  SetEventNote(
    operationId: OperationId(newId()),
    personId: event.personId,
    requestedAt: morning.utc,
    eventId: event.id,
    note: note,
    expectedRevision: event.revisionId,
  ),
) as Committed).event;

Future<EventRecord> richNight(SqliteStore store) async {
  var e = await startNight(store);
  await store.saveObservation(
    Observation(
      id: const ObservationId('ambient'),
      personId: e.personId,
      eventId: e.id,
      operationId: const OperationId('bedtime'),
      reading: LightReading.measured(
        source: 'room',
        lux: 0,
        sampled: bedtime,
        received: morning,
      ),
    ),
  );
  e = (await store.apply(
    SetStage(
      operationId: const OperationId('bed'),
      personId: e.personId,
      requestedAt: bedtime.utc,
      eventId: e.id,
      kind: StageKind.inBed,
      at: bedtime,
      source: StageSource.tap,
      expectedRevision: e.revisionId,
    ),
  ) as Committed).event;
  e = (await store.apply(
    AddInterruption.unknown(
      operationId: const OperationId('gap'),
      personId: e.personId,
      requestedAt: morning.utc,
      eventId: e.id,
      durationMinutes: 20,
      expectedRevision: e.revisionId,
    ),
  ) as Committed).event;
  e = (await store.apply(
    SetEventTags(
      operationId: const OperationId('tag'),
      personId: e.personId,
      requestedAt: morning.utc,
      eventId: e.id,
      tagNames: const ['Rest'],
      expectedRevision: e.revisionId,
    ),
  ) as Committed).event;
  e = (await store.apply(
    SetEventLinks(
      operationId: const OperationId('link'),
      personId: e.personId,
      requestedAt: morning.utc,
      eventId: e.id,
      links: const [
        EventLinkDraft(label: 'Study', url: 'https://example.invalid/diary'),
      ],
      expectedRevision: e.revisionId,
    ),
  ) as Committed).event;
  await store.saveQuestion(mood);
  e = (await store.apply(
    AnswerQuestion(
      operationId: const OperationId('answer'),
      personId: e.personId,
      requestedAt: morning.utc,
      eventId: e.id,
      questionId: mood.id,
      value: 'Calm',
    ),
  ) as Committed).event;
  return annotate(store, e, 'First night');
}
