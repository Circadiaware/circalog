import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/correction.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/interruption.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';

import '../support/fixtures.dart';
import '../support/temp_database.dart';

/// Task 3.3: a correction moves only the start; dated gaps keep their own
/// instants; a gap that no longer fits is flagged; a relative import needs its
/// zone; linked sessions stay two sessions with the gap between them.
void main() {
  test('a ten-minute earlier start keeps the end and the dated gap', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _nightWithGap(store);

    final preview = planStartCorrection(
      event: fixture.event,
      newStart: atUtc(2026, 12, 11, 23, 0, 60, 'Europe/Paris'),
      interruptions: fixture.gaps,
    );
    expect(preview.outsideGaps, isEmpty);
    expect(preview.invalidGaps, isEmpty);
    expect(preview.anchoredGaps, hasLength(1));
    expect(preview.end!.utc, fixture.event.end!.utc);
    expect(preview.duration, const Duration(hours: 8, minutes: 10));

    final result = await store.apply(
      CorrectStart(
        operationId: OperationId('op-correction-earlier'),
        personId: fixture.person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: fixture.event.id,
        start: atUtc(2026, 12, 11, 23, 0, 60, 'Europe/Paris'),
        expectedRevision: fixture.event.revisionId,
        anchorDatedGaps: true,
      ),
    );
    expect(result, isA<Committed>());
    expect((result as Committed).issues, isEmpty);
    final stored = await store.eventById(fixture.event.id);
    expect(stored!.start.local.hour, 23);
    expect(stored.start.local.minute, 0);
    expect(stored.end!.utc, fixture.event.end!.utc);
    final gaps = await store.interruptionsFor(fixture.event.id);
    expect(gaps.single.start!.local.hour, 2);
    expect(gaps.single.start!.local.minute, 0);
    expect(gaps.single.end!.local.minute, 20);
  });

  test('a gap outside the corrected interval is flagged, not guessed', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _nightWithGap(store);
    final movedStart = atUtc(2026, 12, 12, 2, 30, 60, 'Europe/Paris');

    final preview = planStartCorrection(
      event: fixture.event,
      newStart: movedStart,
      interruptions: fixture.gaps,
    );
    expect(preview.outsideGaps, hasLength(1));
    expect(preview.flags, isNotEmpty);
    expect(preview.flags.first.field, 'gap');

    final result = await store.apply(
      CorrectStart(
        operationId: OperationId('op-correction-outside'),
        personId: fixture.person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 5),
        eventId: fixture.event.id,
        start: movedStart,
        expectedRevision: fixture.event.revisionId,
        anchorDatedGaps: true,
      ),
    );
    expect(result, isA<Committed>());
    final committed = result as Committed;
    expect(committed.issues, hasLength(1));
    expect(committed.issues.single.field, 'gap');
    final gaps = await store.interruptionsFor(fixture.event.id);
    expect(gaps.single.start!.local.hour, 2);
    expect(gaps.single.end!.local.minute, 20);
    expect((await store.eventById(fixture.event.id))!.start.local.hour, 2);
  });

  test('a correction with dated gaps needs the explicit anchor flag', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final fixture = await _nightWithGap(store);

    final result = await store.apply(
      CorrectStart(
        operationId: OperationId('op-correction-unanchored'),
        personId: fixture.person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        eventId: fixture.event.id,
        start: atUtc(2026, 12, 11, 23, 0, 60, 'Europe/Paris'),
        expectedRevision: fixture.event.revisionId,
      ),
    );
    expect(result, isA<Rejected>());
    expect((result as Rejected).issue.field, 'interruption');
    final stored = await store.eventById(fixture.event.id);
    expect(stored!.start.utc, fixture.event.start.utc);
  });

  test('a relative import converts with its zone and flags a missing zone', () async {
    final eventStart = atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris');
    final withZone = interruptionFromInterchange(
      <String, Object?>{
        'id': 'gap-import-1',
        'eventId': 'e-import-1',
        'kind': 'awake',
        'startOffsetMinutes': 150,
        'endOffsetMinutes': 170,
        'offsetMinutes': 60,
        'zoneName': 'Europe/Paris',
      },
      eventStart: eventStart,
    );
    expect(withZone.issue, isNull);
    expect(withZone.interruption, isNotNull);
    final converted = withZone.interruption!;
    expect(converted.start!.utc, DateTime.utc(2026, 12, 12, 0, 40));
    expect(converted.end!.utc, DateTime.utc(2026, 12, 12, 1, 0));
    expect(converted.start!.local.hour, 1);
    expect(converted.start!.local.minute, 40);
    expect(converted.start!.zoneName, 'Europe/Paris');

    final missingZone = interruptionFromInterchange(
      <String, Object?>{
        'id': 'gap-import-2',
        'eventId': 'e-import-2',
        'kind': 'awake',
        'startOffsetMinutes': 150,
        'endOffsetMinutes': 170,
        'offsetMinutes': 60,
      },
      eventStart: eventStart,
    );
    expect(missingZone.interruption, isNull);
    expect(missingZone.issue, isNotNull);
    expect(missingZone.issue!.field, 'zone');
  });

  test('two linked sessions remain two sessions with their gap', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final first = await _closedNight(
      store,
      person.id,
      operationPrefix: 'op-link-first',
      start: atUtc(2026, 12, 10, 23, 10, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 11, 7, 10, 60, 'Europe/Paris'),
    );
    final second = await _closedNight(
      store,
      person.id,
      operationPrefix: 'op-link-second',
      start: atUtc(2026, 12, 11, 7, 40, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 11, 12, 0, 60, 'Europe/Paris'),
    );

    final link = await store.apply(
      LinkSessions(
        operationId: OperationId('op-link-sessions'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 13, 0),
        earlierId: first.id,
        laterId: second.id,
        expectedEarlierRevision: first.revisionId,
        expectedLaterRevision: second.revisionId,
      ),
    );
    expect(link, isA<Committed>());
    final links = await store.sessionLinksFor(first.id);
    expect(links, hasLength(1));
    expect(links.single.earlierId, first.id);
    expect(links.single.laterId, second.id);

    final events = await store.history(person.id);
    expect(events, hasLength(2));
    final storedFirst = await store.eventById(first.id);
    final storedSecond = await store.eventById(second.id);
    expect(
      storedSecond!.start.utc.difference(storedFirst!.end!.utc),
      const Duration(minutes: 30),
    );
    expect(
      events.where((event) => event.start.utc.isAfter(storedFirst.end!.utc) &&
          event.start.utc.isBefore(storedSecond.start.utc)),
      isEmpty,
    );
  });
}

Future<({Person person, EventRecord event, List<Interruption> gaps})>
_nightWithGap(SqliteStore store) async {
  final person = await store.ensureDefaultPerson();
  await store.ensureDefaultTypes();
  final event = await _closedNight(
    store,
    person.id,
    operationPrefix: 'op-correction-night',
    start: atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
  );
  final added = await store.apply(
    AddInterruption.known(
      operationId: OperationId('op-correction-gap'),
      personId: person.id,
      requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
      eventId: event.id,
      start: atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 12, 2, 20, 60, 'Europe/Paris'),
      expectedRevision: event.revisionId,
    ),
  );
  final refreshed = (added as Committed).event;
  return (
    person: person,
    event: refreshed,
    gaps: await store.interruptionsFor(refreshed.id),
  );
}

Future<EventRecord> _closedNight(
  SqliteStore store,
  PersonId personId, {
  required String operationPrefix,
  required Instant start,
  required Instant end,
}) async {
  final opened = (await store.apply(
    StartEvent(
      operationId: OperationId('$operationPrefix-start'),
      personId: personId,
      requestedAt: start.utc,
      typeId: const EventTypeId('t-sleep'),
      start: start,
    ),
  ) as Committed).event;
  return (await store.apply(
    EndEvent(
      operationId: OperationId('$operationPrefix-end'),
      personId: personId,
      requestedAt: end.utc,
      eventId: opened.id,
      end: end,
      expectedRevision: opened.revisionId,
    ),
  ) as Committed).event;
}
