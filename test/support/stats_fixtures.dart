import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';

import 'fixtures.dart';

/// Named fixtures for statistics: five closed Sleep nights with exact
/// durations 3, 5, 7, 9 and 11 hours, one instant Coffee entry, one open Sleep,
/// one disputed closed Sleep night and explicit tags. All instants use the
/// Europe/Paris +01:00 offset on 7-14 December 2026.
EventRecord statsSleep3h() {
  return _statsNight(
    id: 'e-stats-sleep-3h',
    start: atUtc(2026, 12, 7, 4, 10, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 7, 7, 10, 60, 'Europe/Paris'),
  );
}

EventRecord statsSleep5h() {
  return _statsNight(
    id: 'e-stats-sleep-5h',
    start: atUtc(2026, 12, 8, 2, 10, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 8, 7, 10, 60, 'Europe/Paris'),
  );
}

EventRecord statsSleep7h() {
  return _statsNight(
    id: 'e-stats-sleep-7h',
    start: atUtc(2026, 12, 9, 0, 30, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 9, 7, 30, 60, 'Europe/Paris'),
  );
}

EventRecord statsSleep9h() {
  return _statsNight(
    id: 'e-stats-sleep-9h',
    start: atUtc(2026, 12, 9, 23, 10, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 10, 8, 10, 60, 'Europe/Paris'),
  );
}

EventRecord statsSleep11h() {
  return _statsNight(
    id: 'e-stats-sleep-11h',
    start: atUtc(2026, 12, 10, 22, 10, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 11, 9, 10, 60, 'Europe/Paris'),
  );
}

EventRecord _statsNight({
  required String id,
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
    revisionId: RevisionId('r-$id'),
  );
}

EventRecord statsCoffee() {
  final start = atUtc(2026, 12, 11, 16, 5, 60, 'Europe/Paris');
  return EventRecord(
    id: const EventId('e-stats-coffee'),
    personId: mePerson().id,
    typeId: coffeeType().id,
    start: start,
    createdAtUtc: start.utc,
    modifiedAtUtc: start.utc,
    revisionId: const RevisionId('r-stats-coffee'),
  );
}

EventRecord statsOpenSleep() {
  final start = atUtc(2026, 12, 12, 23, 0, 60, 'Europe/Paris');
  return EventRecord(
    id: const EventId('e-stats-open-sleep'),
    personId: mePerson().id,
    typeId: sleepType().id,
    start: start,
    createdAtUtc: start.utc,
    modifiedAtUtc: start.utc,
    revisionId: const RevisionId('r-stats-open-sleep'),
  );
}

EventRecord statsDisputedNight() {
  return _statsNight(
    id: 'e-stats-disputed-night',
    start: atUtc(2026, 12, 13, 23, 0, 60, 'Europe/Paris'),
    end: atUtc(2026, 12, 14, 7, 0, 60, 'Europe/Paris'),
  );
}

/// The five closed Sleep nights plus the instant Coffee entry.
List<EventRecord> statsIncludedEvents() {
  return <EventRecord>[
    statsSleep3h(),
    statsSleep5h(),
    statsSleep7h(),
    statsSleep9h(),
    statsSleep11h(),
    statsCoffee(),
  ];
}

Map<EventId, List<String>> statsTagsByEvent() {
  return <EventId, List<String>>{
    statsSleep5h().id: <String>['Study'],
    statsSleep7h().id: <String>['Study'],
    statsSleep11h().id: <String>['Home'],
    statsCoffee().id: <String>['Morning'],
    statsDisputedNight().id: <String>['Study'],
  };
}
