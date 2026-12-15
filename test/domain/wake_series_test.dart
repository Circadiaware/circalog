import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/domain/correction.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/wake_series.dart';

import '../support/fixtures.dart';
import '../support/wake_fixtures.dart';

/// Task 6.1: Daily and Episodes wake series with explicit links, ambiguous and
/// missing days, open sleeps excluded and both local-clock and elapsed deltas.
void main() {
  final person = mePerson().id;
  final zone = wakeZone();

  test('Monday 07:10 to Tuesday 07:30 is plus 20 minutes local and 24 h 20 elapsed', () {
    final monday = wakeMonday();
    final tuesday = wakeTuesday();
    final series = dailySeries(
      person: person,
      events: <EventRecord>[monday, tuesday],
      zone: zone,
    );

    expect(series.mode, WakeSeriesMode.daily);
    expect(series.zoneLabel, 'Europe/Paris');
    expect(series.samples, hasLength(2));
    final first = series.samples[0];
    final second = series.samples[1];
    expect(first.eventId, monday.id);
    expect(first.kind, WakeKind.independent);
    expect(first.localClockDelta, isNull);
    expect(first.elapsedDelta, isNull);
    expect(second.eventId, tuesday.id);
    expect(second.diaryDay, diaryDay(2026, 12, 8));
    expect(second.localClockDelta, const Duration(minutes: 20));
    expect(second.elapsedDelta, const Duration(hours: 24, minutes: 20));
    expect(second.previousEventId, monday.id);
    expect(series.clearSamples.map((sample) => sample.eventId), <EventId>[
      monday.id,
      tuesday.id,
    ]);
    expect(series.segments, hasLength(1));
    expect(series.segments.single, hasLength(2));
    expect(series.gaps, isEmpty);
    expect(series.excludedOpenCount, 0);
  });

  test('01:30 at +02:00 to 02:30 at +01:00 is two elapsed hours', () {
    final series = episodesSeries(
      person: person,
      events: <EventRecord>[dstEarlyWake(), dstLateWake()],
      zone: dstZone(),
    );

    expect(series.samples, hasLength(2));
    final late = series.samples[1];
    expect(late.eventId, dstLateWake().id);
    expect(late.elapsedDelta, const Duration(hours: 2));
    expect(late.localClockDelta, const Duration(minutes: 60));
  });

  test('Wednesday unlinked 05:00 and 09:00 both appear with a gap until one is chosen', () {
    final events = <EventRecord>[
      wakeMonday(),
      wakeTuesday(),
      wakeWednesdayEarly(),
      wakeWednesdayLate(),
    ];
    final series = dailySeries(person: person, events: events, zone: zone);

    final wednesdaySamples = series.samples
        .where((sample) => sample.diaryDay == diaryDay(2026, 12, 9))
        .toList();
    expect(wednesdaySamples, hasLength(2));
    expect(
      wednesdaySamples.map((sample) => sample.eventId),
      containsAll(<EventId>[wakeWednesdayEarly().id, wakeWednesdayLate().id]),
    );
    for (final sample in wednesdaySamples) {
      expect(sample.ambiguous, isTrue);
      expect(sample.clear, isFalse);
      expect(sample.localClockDelta, isNull);
      expect(sample.elapsedDelta, isNull);
      expect(sample.kind, WakeKind.independent);
    }
    final gap = series.gaps.singleWhere(
      (gap) => gap.diaryDay == diaryDay(2026, 12, 9),
    );
    expect(gap.kind, WakeGapKind.ambiguous);
    expect(gap.candidates, hasLength(2));
    expect(series.clearSamples.map((sample) => sample.eventId), <EventId>[
      wakeMonday().id,
      wakeTuesday().id,
    ]);

    final chosen = dailySeries(
      person: person,
      events: events,
      zone: zone,
      chosenByDay: <DateTime, EventId>{
        diaryDay(2026, 12, 9): wakeWednesdayLate().id,
      },
    );
    final chosenSample = chosen.samples.singleWhere(
      (sample) => sample.eventId == wakeWednesdayLate().id,
    );
    expect(chosenSample.clear, isTrue);
    expect(chosenSample.ambiguous, isTrue);
    expect(chosenSample.localClockDelta, const Duration(minutes: 90));
    expect(chosenSample.elapsedDelta, const Duration(hours: 25, minutes: 30));
    final unchosen = chosen.samples.singleWhere(
      (sample) => sample.eventId == wakeWednesdayEarly().id,
    );
    expect(unchosen.clear, isFalse);
    expect(unchosen.localClockDelta, isNull);
    expect(
      chosen.gaps.where((gap) => gap.kind == WakeGapKind.ambiguous),
      isEmpty,
    );
    expect(chosen.clearSamples, hasLength(3));
  });

  test(
    'missing Thursday breaks the line so Friday is not compared with Wednesday',
    () {
      final wednesday = wakeWednesdayEarly();
      final friday = wakeFriday();
      final series = dailySeries(
        person: person,
        events: <EventRecord>[wakeMonday(), wakeTuesday(), wednesday, friday],
        zone: zone,
      );

      expect(
        series.samples.any(
          (sample) => sample.diaryDay == diaryDay(2026, 12, 10),
        ),
        isFalse,
      );
      final gap = series.gaps.singleWhere(
        (gap) => gap.diaryDay == diaryDay(2026, 12, 10),
      );
      expect(gap.kind, WakeGapKind.missing);
      expect(gap.candidates, isEmpty);
      final fridaySample = series.samples.singleWhere(
        (sample) => sample.eventId == friday.id,
      );
      expect(fridaySample.clear, isTrue);
      expect(fridaySample.localClockDelta, isNull);
      expect(fridaySample.elapsedDelta, isNull);
      expect(fridaySample.previousEventId, isNull);
      expect(series.segments, hasLength(2));
      expect(series.segments[0].map((sample) => sample.eventId), <EventId>[
        wakeMonday().id,
        wakeTuesday().id,
        wednesday.id,
      ]);
      expect(series.segments[1].map((sample) => sample.eventId), <EventId>[
        friday.id,
      ]);
    },
  );

  test('open sleep is excluded with a count and no invented wake', () {
    final open = openSleep(atUtc(2026, 12, 10, 23, 0, 60, 'Europe/Paris'));
    final series = dailySeries(
      person: person,
      events: <EventRecord>[wakeMonday(), wakeTuesday(), open],
      zone: zone,
    );

    expect(series.samples, hasLength(2));
    expect(series.samples.any((sample) => sample.eventId == open.id), isFalse);
    expect(series.excludedOpenCount, 1);
    expect(series.excludedOpenIds, <EventId>[open.id]);
    expect(series.excludedOpenSamples, hasLength(1));
    final excluded = series.excludedOpenSamples.single;
    expect(excluded.kind, WakeKind.open);
    expect(excluded.eventId, open.id);
    expect(excluded.wake, isNull);
    expect(excluded.clear, isFalse);
    expect(excluded.localClockDelta, isNull);
    expect(excluded.elapsedDelta, isNull);
    expect(series.clearSamples, hasLength(2));
  });

  test('Episodes includes both Wednesday times without nap labels', () {
    final series = episodesSeries(
      person: person,
      events: wakeWeekEvents(),
      zone: zone,
    );

    expect(series.mode, WakeSeriesMode.episodes);
    final wednesdaySamples = series.samples
        .where((sample) => sample.diaryDay == diaryDay(2026, 12, 9))
        .toList();
    expect(wednesdaySamples, hasLength(2));
    expect(wednesdaySamples.map((sample) => sample.wake!.local.hour), <int>[
      5,
      9,
    ]);
    expect(
      wednesdaySamples.every((sample) => sample.kind == WakeKind.independent),
      isTrue,
    );
    expect(
      wednesdaySamples.every((sample) => sample.ambiguous == false),
      isTrue,
    );
    final late = wednesdaySamples[1];
    expect(late.eventId, wakeWednesdayLate().id);
    expect(late.previousEventId, wakeWednesdayEarly().id);
    expect(late.localClockDelta, const Duration(hours: 4));
    expect(late.elapsedDelta, const Duration(hours: 4));
    expect(series.gaps, isEmpty);
    expect(series.samples, hasLength(5));
    expect(series.segments, hasLength(1));
    expect(series.samples.every((sample) => sample.clear), isTrue);
  });

  test('linked sleep sessions yield one clear final wake', () {
    final early = wakeWednesdayEarly();
    final late = wakeWednesdayLate();
    final link = wednesdayLink();
    final daily = dailySeries(
      person: person,
      events: <EventRecord>[wakeTuesday(), early, late],
      links: <EventSessionLink>[link],
      zone: zone,
    );

    final wednesdaySamples = daily.samples
        .where((sample) => sample.diaryDay == diaryDay(2026, 12, 9))
        .toList();
    expect(wednesdaySamples, hasLength(1));
    final sample = wednesdaySamples.single;
    expect(sample.kind, WakeKind.linked);
    expect(sample.eventId, late.id);
    expect(sample.wake!.utc, late.end!.utc);
    expect(sample.linkedEventIds, <EventId>[early.id, late.id]);
    expect(sample.ambiguous, isFalse);
    expect(sample.clear, isTrue);
    expect(sample.localClockDelta, const Duration(minutes: 90));
    expect(
      daily.gaps.where((gap) => gap.kind == WakeGapKind.ambiguous),
      isEmpty,
    );

    final episodes = episodesSeries(
      person: person,
      events: <EventRecord>[wakeTuesday(), early, late],
      links: <EventSessionLink>[link],
      zone: zone,
    );
    expect(episodes.samples, hasLength(2));
    expect(episodes.samples.last.kind, WakeKind.linked);
    expect(episodes.samples.last.eventId, late.id);
    expect(episodes.samples.last.linkedEventIds, <EventId>[early.id, late.id]);
  });

  test('switching between Daily and Episodes leaves records untouched', () {
    final events = wakeWeekEvents();
    final links = <EventSessionLink>[wednesdayLink()];
    final beforeEvents = events.map((event) => event.toJson()).toList();
    final beforeLinks = links.map((link) => link.toJson()).toList();
    final beforeOrder = events.toList();

    final daily = dailySeries(
      person: person,
      events: events,
      links: links,
      zone: zone,
    );
    final episodes = episodesSeries(
      person: person,
      events: events,
      links: links,
      zone: zone,
    );
    final backToDaily = dailySeries(
      person: person,
      events: events,
      links: links,
      zone: zone,
    );

    expect(daily.mode, WakeSeriesMode.daily);
    expect(episodes.mode, WakeSeriesMode.episodes);
    expect(backToDaily.mode, WakeSeriesMode.daily);
    expect(events.map((event) => event.toJson()).toList(), beforeEvents);
    expect(links.map((link) => link.toJson()).toList(), beforeLinks);
    for (var index = 0; index < events.length; index++) {
      expect(identical(events[index], beforeOrder[index]), isTrue);
    }
    expect(daily.gaps, isNotEmpty);
    expect(episodes.gaps, isEmpty);
    expect(daily.zoneLabel, episodes.zoneLabel);
  });
}
