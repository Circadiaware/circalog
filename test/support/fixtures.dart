import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/person.dart';

/// Named fixtures shared by every test. No test invents an unnamed identifier
/// or timestamp; later milestones extend this file for their own fixtures.

Person mePerson() => const Person(id: PersonId('p-me'), displayName: 'Me');

Person inezPerson() =>
    const Person(id: PersonId('p-inez'), displayName: 'Inez');

Person leoPerson() => const Person(id: PersonId('p-leo'), displayName: 'Leo');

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

/// A named closed Sleep night for Me with deterministic identity. Night
/// fixtures keep a single declared zone and offset so tests never depend on
/// the host time zone.
EventRecord _namedWakeNight({
  required String id,
  required String revision,
  required Instant start,
  required Instant end,
}) {
  return EventRecord(
    id: EventId(id),
    personId: mePerson().id,
    typeId: sleepType().id,
    start: start,
    end: end,
    createdAtUtc: end.utc,
    modifiedAtUtc: end.utc,
    revisionId: RevisionId(revision),
  );
}

/// Named wake fixture: Monday 7 December 2026, waking at 07:10 local time.
EventRecord wakeMonday() {
  return _namedWakeNight(
    id: 'e-wake-monday',
    revision: 'r-wake-monday',
    start: atUtc(2026, 12, 6, 23, 0, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 7, 7, 10, 60, 'Europe/Paris'),
  );
}

/// Named wake fixture: Tuesday 8 December 2026, waking at 07:30 local time.
EventRecord wakeTuesday() {
  return _namedWakeNight(
    id: 'e-wake-tuesday',
    revision: 'r-wake-tuesday',
    start: atUtc(2026, 12, 7, 23, 0, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 8, 7, 30, 60, 'Europe/Paris'),
  );
}

/// Named wake fixture: Wednesday 9 December 2026, first unlinked wake at
/// 05:00 local time.
EventRecord wakeWednesdayEarly() {
  return _namedWakeNight(
    id: 'e-wake-wednesday-early',
    revision: 'r-wake-wednesday-early',
    start: atUtc(2026, 12, 8, 23, 0, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 9, 5, 0, 60, 'Europe/Paris'),
  );
}

/// Named wake fixture: Wednesday 9 December 2026, second unlinked wake at
/// 09:00 local time.
EventRecord wakeWednesdayLate() {
  return _namedWakeNight(
    id: 'e-wake-wednesday-late',
    revision: 'r-wake-wednesday-late',
    start: atUtc(2026, 12, 9, 5, 30, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 9, 9, 0, 60, 'Europe/Paris'),
  );
}

/// Named wake fixture: Friday 11 December 2026, waking at 07:00 local time.
/// Thursday 10 December deliberately has no wake fixture so the missing day
/// can be proved.
EventRecord wakeFriday() {
  return _namedWakeNight(
    id: 'e-wake-friday',
    revision: 'r-wake-friday',
    start: atUtc(2026, 12, 10, 23, 0, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 11, 7, 0, 60, 'Europe/Paris'),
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
