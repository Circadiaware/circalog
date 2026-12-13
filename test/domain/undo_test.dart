import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/undo.dart';

import '../support/fixtures.dart';

void main() {
  test('undo is available inside the window and expired outside it', () {
    final start = atUtc(2026, 12, 11, 23, 10, 60);
    final end = atUtc(2026, 12, 12, 7, 10, 60);
    final saved = _closedSleep(start, end, 'r-1');

    final inside = evaluateUndo(
      savedEvent: saved,
      currentEvent: saved,
      kind: UndoActionKind.end,
      actionAtUtc: DateTime.utc(2026, 12, 12, 7, 10),
      nowUtc: DateTime.utc(2026, 12, 12, 7, 20),
      windowMinutes: 15,
    );
    expect(inside, isA<UndoAvailable>());
    expect((inside as UndoAvailable).requiresConfirmation, isFalse);

    final outside = evaluateUndo(
      savedEvent: saved,
      currentEvent: saved,
      kind: UndoActionKind.end,
      actionAtUtc: DateTime.utc(2026, 12, 12, 7, 10),
      nowUtc: DateTime.utc(2026, 12, 12, 7, 26),
      windowMinutes: 15,
    );
    expect(outside, isA<UndoExpired>());
  });

  test('a changed entry requires the difference before undo', () {
    final saved = _closedSleep(
      atUtc(2026, 12, 11, 23, 10, 60),
      atUtc(2026, 12, 12, 7, 10, 60),
      'r-1',
    );
    final changed = saved.withStart(
      atUtc(2026, 12, 11, 23, 0, 60),
      modifiedAtUtc: DateTime.utc(2026, 12, 12, 7, 15),
      revisionId: const RevisionId('r-2'),
      parentRevisionId: saved.revisionId,
    );

    final decision = evaluateUndo(
      savedEvent: saved,
      currentEvent: changed,
      kind: UndoActionKind.start,
      actionAtUtc: DateTime.utc(2026, 12, 11, 23, 10),
      nowUtc: DateTime.utc(2026, 12, 11, 23, 15),
      windowMinutes: 15,
    );
    expect(decision, isA<UndoAvailable>());
    final available = decision as UndoAvailable;
    expect(available.requiresConfirmation, isTrue);
    expect(available.difference, contains('Start changed'));
  });

  test('a deleted entry cannot be undone and window bounds stay usable', () {
    final saved = _closedSleep(
      atUtc(2026, 12, 11, 23, 10, 60),
      atUtc(2026, 12, 12, 7, 10, 60),
      'r-1',
    );
    final deleted = saved.withDeletion(
      DateTime.utc(2026, 12, 12, 7, 20),
      deletionKind: 'delete',
      modifiedAtUtc: DateTime.utc(2026, 12, 12, 7, 20),
      revisionId: const RevisionId('r-2'),
      parentRevisionId: saved.revisionId,
    );
    final decision = evaluateUndo(
      savedEvent: saved,
      currentEvent: deleted,
      kind: UndoActionKind.end,
      actionAtUtc: DateTime.utc(2026, 12, 12, 7, 10),
      nowUtc: DateTime.utc(2026, 12, 12, 7, 20),
      windowMinutes: 15,
    );
    expect(decision, isA<UndoBlocked>());
    expect(normalizeUndoWindowMinutes(0), 1);
    expect(normalizeUndoWindowMinutes(15), 15);
    expect(normalizeUndoWindowMinutes(9999), 1440);
  });
}

EventRecord _closedSleep(Instant start, Instant end, String revision) {
  return EventRecord(
    id: const EventId('e-undo'),
    personId: mePerson().id,
    typeId: sleepType().id,
    start: start,
    end: end,
    createdAtUtc: start.utc,
    modifiedAtUtc: end.utc,
    revisionId: RevisionId(revision),
  );
}
