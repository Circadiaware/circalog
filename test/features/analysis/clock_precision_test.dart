import 'package:circalog/app/strings.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/stats.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/wake_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';

EventRecord _ending(
  int day,
  int hour, [
  int minute = 0,
  int second = 0,
  int us = 0,
]) {
  final time = DateTime.utc(2026, 12, day, hour, minute, second, 0, us);
  return EventRecord(
    id: EventId('sleep-$time'),
    personId: mePerson().id,
    typeId: sleepType().id,
    start: Instant(
      utc: time.subtract(const Duration(minutes: 5)),
      offsetMinutes: 0,
    ),
    end: Instant(utc: time, offsetMinutes: 0),
    createdAtUtc: time,
    modifiedAtUtc: time,
    revisionId: RevisionId('revision-$time'),
  );
}

void main() {
  final person = mePerson().id;
  test(
    'Daily keeps direction for later and earlier wakes beyond half a day',
    () {
      final series = dailySeries(
        person: person,
        events: [_ending(7, 7), _ending(8, 20), _ending(9, 7)],
      );
      expect(series.clearSamples.map((s) => s.localClockDelta?.inMinutes), [
        null,
        780,
        -780,
      ]);
      expect(series.clearSamples.last.elapsedDelta, const Duration(hours: 11));
    },
  );

  test(
    'Episodes separates same-day direction and midnight from UTC elapsed',
    () {
      final series = episodesSeries(
        person: person,
        events: [
          _ending(7, 7),
          _ending(7, 20),
          _ending(7, 23, 30),
          _ending(8, 0, 30),
        ],
      );
      expect(series.clearSamples.map((s) => s.localClockDelta?.inMinutes), [
        null,
        780,
        210,
        -1380,
      ]);
      expect(series.clearSamples.last.elapsedDelta, const Duration(hours: 1));
    },
  );

  test('a change within one minute survives collection and summary', () {
    final events = [_ending(7, 7), _ending(8, 7, 0, 40, 125)];
    final series = dailySeries(person: person, events: events);
    final stats = computeStats(
      person: person,
      events: events,
      types: [sleepType()],
      wakeSeries: series,
    );
    expect(
      series.clearSamples.last.localClockDelta,
      const Duration(seconds: 40, microseconds: 125),
    );
    expect(stats.clockChange!.meanMinutes, closeTo(40.000125 / 60, 1e-12));
    expect(
      CircalogStrings.clockChangeSummary(40 / 60, -0.001 / 60, 0),
      contains('Mean +40 s'),
    );
    expect(CircalogStrings.formatSignedMinutes(-0.001 / 60), '-0.001 s');
  });

  testWidgets(
    'wake rows show seconds in the recorded clock and both differences',
    (tester) async {
      final series = dailySeries(
        person: person,
        events: [_ending(7, 7), _ending(8, 7, 0, 40)],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: WakeChangeChart(series: series)),
          ),
        ),
      );
      expect(find.textContaining('07:00:40'), findsWidgets);
      expect(find.textContaining('+40 s local'), findsOneWidget);
      expect(find.textContaining('elapsed 24 h 40 s'), findsOneWidget);
      expect(find.textContaining('midnight'), findsOneWidget);
    },
  );
}
