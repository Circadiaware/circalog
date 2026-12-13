import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/type_order.dart';

import '../support/fixtures.dart';

void main() {
  test('changing coffee use never moves a pinned type', () {
    final ranked = rankTypes(
      <EventType>[mealType(), coffeeType(), sleepType()],
      <EventTypeId, int>{const EventTypeId('t-coffee'): 100},
    );

    expect(ranked.map((type) => type.id.value), <String>[
      't-sleep',
      't-coffee',
      't-meal',
    ]);
  });

  test('unpinned types tied at zero use are alphabetical', () {
    final ranked = rankTypes(
      <EventType>[mealType(), lightTherapyType()],
      const <EventTypeId, int>{},
    );

    expect(ranked.map((type) => type.name), <String>[
      'Light therapy',
      'Meal',
    ]);
  });

  test('the usage window changes which unpinned type ranks first', () {
    final now = atUtc(2026, 12, 13, 12, 0, 60);
    final events = <EventRecord>[
      _event(mealType(), now.utc.subtract(const Duration(days: 2))),
      _event(mealType(), now.utc.subtract(const Duration(days: 4))),
      _event(mealType(), now.utc.subtract(const Duration(days: 6))),
      _event(lightTherapyType(), now.utc.subtract(const Duration(days: 40))),
    ];

    final thirtyDays = usageCountsFor(
      events,
      now.utc.subtract(const Duration(days: 30)),
    );
    expect(thirtyDays[const EventTypeId('t-meal')], 3);
    expect(thirtyDays[const EventTypeId('t-light-therapy')], isNull);
    expect(
      rankTypes(
        <EventType>[lightTherapyType(), mealType()],
        thirtyDays,
      ).first.id.value,
      't-meal',
    );

    final sevenDays = usageCountsFor(
      events,
      now.utc.subtract(const Duration(days: 7)),
    );
    expect(sevenDays[const EventTypeId('t-meal')], 3);
    final expired = usageCountsFor(
      events,
      now.utc.subtract(const Duration(days: 1)),
    );
    expect(expired, isEmpty);
    expect(
      rankTypes(
        <EventType>[mealType(), lightTherapyType()],
        expired,
      ).first.id.value,
      't-light-therapy',
    );
  });

  test('usage window bounds stay usable', () {
    expect(normalizeUsageWindowDays(0), 1);
    expect(normalizeUsageWindowDays(30), 30);
    expect(normalizeUsageWindowDays(9999), 365);
  });
}

EventRecord _event(EventType type, DateTime startUtc) {
  return EventRecord(
    id: EventId(newId()),
    personId: mePerson().id,
    typeId: type.id,
    start: Instant(
      utc: startUtc,
      offsetMinutes: 0,
    ),
    createdAtUtc: startUtc,
    modifiedAtUtc: startUtc,
    revisionId: RevisionId(newId()),
  );
}
