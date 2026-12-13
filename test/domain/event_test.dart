import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/person.dart';

import '../support/fixtures.dart';

void main() {
  test('rejects an end before the start without moving either endpoint', () {
    final start = atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris');
    final end = atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris');
    final event = night(start, end);
    final issue = event.validate(sleepType());
    expect(issue, isNotNull);
    expect(issue!.message, contains('end'));
    expect(event.start, start);
    expect(event.end, end);
  });

  test('an open interval is valid and an instant event has no end', () {
    final open = openSleep(atUtc(2026, 12, 11, 23, 10, 60));
    expect(open.end, isNull);
    expect(open.isOpenFor(sleepType()), isTrue);
    expect(open.validate(sleepType()), isNull);

    final coffee = EventRecord(
      id: EventId('e-coffee'),
      personId: PersonId('p-me'),
      typeId: EventTypeId('t-coffee'),
      start: atUtc(2026, 12, 11, 16, 5, 60),
      createdAtUtc: DateTime.utc(2026, 12, 11, 15, 5),
      modifiedAtUtc: DateTime.utc(2026, 12, 11, 15, 5),
      revisionId: RevisionId('r-coffee'),
    );
    expect(coffee.isOpenFor(coffeeType()), isFalse);
    expect(coffee.validate(coffeeType()), isNull);
  });

  test('an instant event never carries an end', () {
    final start = atUtc(2026, 12, 11, 16, 5, 60);
    final event = EventRecord(
      id: EventId('e-coffee'),
      personId: PersonId('p-me'),
      typeId: EventTypeId('t-coffee'),
      start: start,
      end: atUtc(2026, 12, 11, 16, 6, 60),
      createdAtUtc: start.utc,
      modifiedAtUtc: start.utc,
      revisionId: RevisionId('r-coffee'),
    );
    final issue = event.validate(coffeeType());
    expect(issue, isNotNull);
    expect(issue!.message, contains('instant'));
    expect(event.end, isNotNull);
  });

  test('duration uses UTC instants across midnight', () {
    final event = night(
      atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
    );
    expect(event.duration, const Duration(hours: 8));
  });

  test('round-trips an event through JSON', () {
    final original = night(
      atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'),
      atUtc(2026, 12, 12, 7, 10, 60, 'Europe/Paris'),
    );
    final restored = EventRecord.fromJson(original.toJson());
    expect(restored.id, original.id);
    expect(restored.personId, original.personId);
    expect(restored.typeId, original.typeId);
    expect(restored.start, original.start);
    expect(restored.end, original.end);
    expect(restored.revisionId, original.revisionId);
    expect(restored.parentRevisionId, original.parentRevisionId);
  });

  test('requires non-empty person and type display names', () {
    const person = Person(id: PersonId('p-me'), displayName: '  ');
    expect(person.validate(), isNotNull);
    final type = EventType(
      id: const EventTypeId('t-empty'),
      name: '',
      kind: EventTypeKind.instant,
    );
    expect(type.validate(), isNotNull);
  });
}
