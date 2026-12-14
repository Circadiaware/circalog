import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/stats.dart';
import 'package:circalog/domain/wake_series.dart';

import '../support/fixtures.dart';
import '../support/stats_fixtures.dart';
import '../support/wake_fixtures.dart';

/// Task 6.2: exact counts, exclusions, mean, median and IQR by type and tag,
/// open intervals and disputed nights excluded, and hours kept separate from
/// clock changes.
void main() {
  final person = mePerson().id;
  final sleep = sleepType();
  final coffee = coffeeType();
  final open = statsOpenSleep();
  final disputed = statsDisputedNight();

  test('known values give exact counts, exclusions and spread by type and tag', () {
    final events = <EventRecord>[...statsIncludedEvents(), open, disputed];
    final wakeSeries = dailySeries(
      person: person,
      events: statsIncludedEvents(),
      zone: wakeZone(),
    );
    final result = computeStats(
      person: person,
      events: events,
      types: <EventType>[sleep, coffee],
      tagsByEvent: statsTagsByEvent(),
      disputedEventIds: <EventId>{disputed.id},
      wakeSeries: wakeSeries,
    );

    // Counts by type and tag exclude the open interval and the disputed night.
    expect(result.countsByType[sleep.id], 5);
    expect(result.countsByType[coffee.id], 1);
    expect(result.countsByTag['Study'], 2);
    expect(result.countsByTag['Home'], 1);
    expect(result.countsByTag['Morning'], 1);

    // Duration summaries are in hours: [3, 5, 7, 9, 11].
    final sleepStats = result.durationByType[sleep.id]!;
    expect(sleepStats.count, 5);
    expect(sleepStats.meanHours, 7.0);
    expect(sleepStats.medianHours, 7.0);
    expect(sleepStats.q1Hours, 5.0);
    expect(sleepStats.q3Hours, 9.0);
    expect(sleepStats.iqrHours, 4.0);
    expect(
      sleepStats.contributions.map((contribution) => contribution.eventId),
      <EventId>[
        statsSleep3h().id,
        statsSleep5h().id,
        statsSleep7h().id,
        statsSleep9h().id,
        statsSleep11h().id,
      ],
    );
    expect(result.durationByType.containsKey(coffee.id), isFalse);

    // Tag summaries use the same hours unit: Study is [5, 7].
    final study = result.durationByTag['Study']!;
    expect(study.count, 2);
    expect(study.meanHours, 6.0);
    expect(study.medianHours, 6.0);
    expect(study.q1Hours, 5.0);
    expect(study.q3Hours, 7.0);
    expect(study.iqrHours, 2.0);
    expect(
      study.contributions.map((contribution) => contribution.eventId),
      <EventId>[statsSleep5h().id, statsSleep7h().id],
    );
    final home = result.durationByTag['Home']!;
    expect(home.count, 1);
    expect(home.meanHours, 11.0);
    expect(home.medianHours, 11.0);
    expect(home.iqrHours, 0.0);
    expect(result.durationByTag.containsKey('Morning'), isFalse);

    // Local clock changes are a separate field and unit: [0, 20, 40, 60].
    final clock = result.clockChange!;
    expect(clock.count, 4);
    expect(clock.meanMinutes, 30.0);
    expect(clock.medianMinutes, 30.0);
    expect(clock.q1Minutes, 10.0);
    expect(clock.q3Minutes, 50.0);
    expect(clock.iqrMinutes, 40.0);
    expect(
      clock.contributions.map((contribution) => contribution.eventId),
      <EventId>[
        statsSleep5h().id,
        statsSleep7h().id,
        statsSleep9h().id,
        statsSleep11h().id,
      ],
    );
    expect(
      clock.contributions.every(
        (contribution) =>
            contribution.localClockDelta != null &&
            contribution.duration == null,
      ),
      isTrue,
    );

    // Exclusions are counted and listed with reasons and IDs.
    expect(result.excludedCount, 2);
    expect(result.excludedIds, <EventId>[open.id, disputed.id]);
    expect(result.excludedOpenIds, <EventId>[open.id]);
    expect(result.excludedDisputedIds, <EventId>[disputed.id]);
    expect(result.exclusions, hasLength(2));
    expect(result.exclusions[0].eventId, open.id);
    expect(result.exclusions[0].reason, StatsExclusionReason.openInterval);
    expect(result.exclusions[1].eventId, disputed.id);
    expect(result.exclusions[1].reason, StatsExclusionReason.disputedNight);

    // No excluded event contributes to any included list.
    final includedIds = <EventId>{
      for (final contribution in result.contributions) contribution.eventId,
    };
    expect(includedIds.contains(open.id), isFalse);
    expect(includedIds.contains(disputed.id), isFalse);
    expect(includedIds.contains(statsSleep5h().id), isTrue);
    expect(result.contributionsForType(sleep.id), hasLength(5));
    expect(result.contributionsForTag('Study'), hasLength(2));
  });

  test('an open interval alone is excluded and never counted as complete', () {
    final result = computeStats(
      person: person,
      events: <EventRecord>[open],
      types: <EventType>[sleep],
    );

    expect(result.countsByType.isEmpty, isTrue);
    expect(result.durationByType, isEmpty);
    expect(result.durationByTag, isEmpty);
    expect(result.contributions, isEmpty);
    expect(result.clockChange, isNull);
    expect(result.excludedCount, 1);
    expect(result.excludedIds, <EventId>[open.id]);
    expect(result.excludedOpenIds, <EventId>[open.id]);
    expect(result.exclusions.single.reason, StatsExclusionReason.openInterval);
  });
}
