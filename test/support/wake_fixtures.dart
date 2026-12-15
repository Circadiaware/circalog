import 'package:circalog/domain/correction.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';

import 'fixtures.dart';

/// The graph zone used by the named wake fixtures: fixed UTC+01:00 in the
/// named zone Europe/Paris for December 2026 outside a transition.
GraphZone wakeZone() =>
    const GraphZone(offsetMinutes: 60, zoneName: 'Europe/Paris');

/// The complete named week: Monday and Tuesday clear, two unlinked Wednesday
/// wakes, Thursday missing and Friday present.
List<EventRecord> wakeWeekEvents() {
  return <EventRecord>[
    wakeMonday(),
    wakeTuesday(),
    wakeWednesdayEarly(),
    wakeWednesdayLate(),
    wakeFriday(),
  ];
}

/// The explicitly linked Wednesday pair: one night split into two sessions.
EventSessionLink wednesdayLink() {
  return EventSessionLink(
    id: const SessionLinkId('link-wednesday'),
    earlierId: wakeWednesdayEarly().id,
    laterId: wakeWednesdayLate().id,
  );
}

/// A named wake fixture for the repeated/skipped-hour invariant. The two
/// wakes are 01:30 at +02:00 and 02:30 at +01:00 on 11 December 2026: the
/// local clock reads one hour later while two full hours elapsed.
EventRecord dstEarlyWake() {
  return EventRecord(
    id: const EventId('e-wake-dst-early'),
    personId: mePerson().id,
    typeId: sleepType().id,
    start: atUtc(2026, 12, 10, 20, 0, 120, 'Europe/Paris'),
    end: atUtc(2026, 12, 11, 1, 30, 120, 'Europe/Paris'),
    createdAtUtc: atUtc(2026, 12, 11, 1, 30, 120, 'Europe/Paris').utc,
    modifiedAtUtc: atUtc(2026, 12, 11, 1, 30, 120, 'Europe/Paris').utc,
    revisionId: const RevisionId('r-wake-dst-early'),
  );
}

EventRecord dstLateWake() {
  return EventRecord(
    id: const EventId('e-wake-dst-late'),
    personId: mePerson().id,
    typeId: sleepType().id,
    start: atUtc(2026, 12, 11, 2, 0, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 11, 2, 30, 60, 'Europe/Paris'),
    createdAtUtc: atUtc(2026, 12, 11, 2, 30, 60, 'Europe/Paris').utc,
    modifiedAtUtc: atUtc(2026, 12, 11, 2, 30, 60, 'Europe/Paris').utc,
    revisionId: const RevisionId('r-wake-dst-late'),
  );
}

/// A named zone with the real autumn transition at 01:00 UTC (03:00 +02:00
/// becomes 02:00 +01:00).
GraphZone dstZone() {
  return GraphZone(
    offsetMinutes: 120,
    zoneName: 'Europe/Paris',
    transitions: <ZoneTransition>[
      ZoneTransition(
        utc: DateTime.utc(2026, 12, 11, 1, 0),
        offsetMinutesAfter: 60,
      ),
    ],
  );
}

DateTime diaryDay(int year, int month, int day) =>
    DateTime.utc(year, month, day);
