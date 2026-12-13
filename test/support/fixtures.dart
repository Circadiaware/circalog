import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/person.dart';

/// Named fixtures shared by every test. No test invents an unnamed identifier
/// or timestamp; later milestones extend this file for their own fixtures.

Person mePerson() => const Person(
  id: PersonId('p-me'),
  displayName: 'Me',
);

Person inezPerson() => const Person(
  id: PersonId('p-inez'),
  displayName: 'Inez',
);

Person leoPerson() => const Person(
  id: PersonId('p-leo'),
  displayName: 'Leo',
);

EventType coffeeType() => const EventType(
  id: EventTypeId('t-coffee'),
  name: 'Coffee',
  kind: EventTypeKind.instant,
  pinned: true,
  pinnedPosition: 1,
);

EventType sleepType() => const EventType(
  id: EventTypeId('t-sleep'),
  name: 'Sleep',
  kind: EventTypeKind.interval,
  pinned: true,
  pinnedPosition: 0,
);

EventType mealType() => const EventType(
  id: EventTypeId('t-meal'),
  name: 'Meal',
  kind: EventTypeKind.interval,
);

EventType lightTherapyType() => const EventType(
  id: EventTypeId('t-light-therapy'),
  name: 'Light therapy',
  kind: EventTypeKind.interval,
);

/// Builds an instant from the stated local clock and offset. The UTC value is
/// converted, never guessed from the host time zone.
Instant atUtc(
  int year,
  int month,
  int day,
  int hour,
  int minute,
  int offsetMinutes, [
  String? zoneName,
]) {
  final localAsUtc = DateTime.utc(year, month, day, hour, minute);
  return Instant(
    utc: localAsUtc.subtract(Duration(minutes: offsetMinutes)),
    offsetMinutes: offsetMinutes,
    zoneName: zoneName,
  );
}

/// A closed Sleep event for Me.
EventRecord night(Instant start, Instant end) {
  return EventRecord(
    id: EventId(newId()),
    personId: mePerson().id,
    typeId: sleepType().id,
    start: start,
    end: end,
    createdAtUtc: end.utc,
    modifiedAtUtc: end.utc,
    revisionId: RevisionId(newId()),
  );
}

/// An open Sleep event for Me.
EventRecord openSleep(Instant start) {
  return EventRecord(
    id: EventId(newId()),
    personId: mePerson().id,
    typeId: sleepType().id,
    start: start,
    createdAtUtc: start.utc,
    modifiedAtUtc: start.utc,
    revisionId: RevisionId(newId()),
  );
}

/// A deterministic clock fixed at one instant.
final class FakeClock implements Clock {
  FakeClock(this.instant);

  final Instant instant;

  @override
  Instant now() => instant;
}

FakeClock fakeClockAt(Instant instant) => FakeClock(instant);
