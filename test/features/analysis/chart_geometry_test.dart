import 'dart:math' as math;

import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:circalog/features/analysis/wake_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';
import '../../support/wake_fixtures.dart';

EventRecord _interval(int day, int hour, int minutes, {bool light = false}) {
  final start = atUtc(2026, 12, day, hour, 0, 0);
  return EventRecord(
    id: EventId('$day-$hour'),
    typeId: light ? lightTherapyType().id : sleepType().id,
    personId: mePerson().id,
    start: start,
    end: atUtc(2026, 12, day, hour, minutes, 0),
    createdAtUtc: start.utc,
    modifiedAtUtc: start.utc,
    revisionId: RevisionId('r-$day-$hour'),
  );
}

void main() {
  const zone = GraphZone(offsetMinutes: 0);
  final duration = DurationTrendChart(
    events: [
      _interval(7, 0, 120),
      _interval(7, 12, 240),
      _interval(11, 0, 360),
    ],
    types: [sleepType()],
    disputedIds: const {},
    zone: zone,
  );
  final light = LightSessionsChart(
    events: [_interval(9, 12, 30, light: true)],
    types: [lightTherapyType()],
    disputedIds: const {},
    zone: zone,
  );
  final wake = WakeChangeChart(
    series: dailySeries(
      person: mePerson().id,
      events: [
        _interval(7, 6, 60),
        _interval(8, 6, 90),
        _interval(9, 6, 60),
        _interval(12, 6, 60),
        _interval(13, 6, 90),
      ],
    ),
  );
  Future<void> render(WidgetTester tester, Widget chart) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: chart)),
      ),
    );
  }

  for (final (name, chart, top, mid, bottom) in [
    ('duration', duration, '6.0 h', '3.0 h', '0.0 h'),
    ('light', light, '1.0 h', '0.5 h', '0.0 h'),
    ('wake', wake, '+30 min', '0 min', '-30 min'),
  ]) {
    testWidgets(
      '$name labels line up with the actual top, middle and baseline',
      (tester) async {
        await render(tester, chart);
        final box = tester.getRect(find.byKey(Key('$name-chart-paint')));
        expect(tester.getCenter(find.text(top)).dy, closeTo(box.top, 1));
        expect(tester.getCenter(find.text(mid)).dy, closeTo(box.center.dy, 1));
        expect(tester.getCenter(find.text(bottom)).dy, closeTo(box.bottom, 1));
      },
    );
  }

  testWidgets(
    'Daily changes use calendar distance including missing days and both signed extremes',
    (tester) async {
      await render(tester, wake);
      final plot = find.byKey(const Key('wake-chart-paint'));
      final box = tester.getRect(plot);
      expect(wake.points.map((p) => p.segment), [0, 0, 1]);
      expect(wake.points.map((p) => p.x), [0, 0.2, 1]);
      expect(tester.getCenter(find.text('8 Dec')).dx, closeTo(box.left, 1));
      expect(tester.getCenter(find.text('13 Dec')).dx, closeTo(box.right, 1));
      expect(
        tester.renderObject(plot),
        paints
          ..circle(x: 0, y: 0)
          ..circle()
          ..circle(x: box.width * 0.2, y: box.height)
          ..circle()
          ..circle(x: box.width, y: 0),
      );
    },
  );

  test('Episodes separates wakes on the same day by actual time', () {
    final chart = WakeChangeChart(
      series: episodesSeries(
        person: mePerson().id,
        events: [
          _interval(7, 3, 60),
          _interval(7, 5, 60),
          _interval(7, 6, 60),
          _interval(7, 9, 60),
        ],
      ),
    );
    expect(chart.points.map((p) => p.x), [0, 0.25, 1]);
  });

  testWidgets(
    'two starts on the same date are twelve hours apart on a four-day trend',
    (tester) async {
      await render(tester, duration);
      final plot = find.byKey(const Key('duration-chart-paint'));
      final box = tester.getRect(plot);
      expect(
        tester.renderObject(plot),
        paints
          ..circle(x: 0)
          ..circle()
          ..circle(x: box.width / 8)
          ..circle()
          ..circle(x: box.width, y: 0),
      );
      expect(
        tester.getCenter(find.textContaining('7 Dec').first).dx,
        closeTo(box.left, 1),
      );
      expect(
        tester.getCenter(find.textContaining('11 Dec')).dx,
        closeTo(box.right, 1),
      );
    },
  );

  testWidgets(
    'noon light session lines up with physical clock ticks and half-hour mark',
    (tester) async {
      await render(tester, light);
      final plot = find.byKey(const Key('light-chart-paint'));
      final box = tester.getRect(plot);
      for (final (label, fraction) in [
        ('00:00', 0.0),
        ('06:00', 0.25),
        ('12:00', 0.5),
        ('24:00', 1.0),
      ]) {
        expect(
          tester.getCenter(find.text(label)).dx,
          closeTo(box.left + box.width * fraction, 1),
        );
      }
      expect(
        tester.renderObject(plot),
        paints..circle(x: box.width / 2, y: box.height / 2),
      );
    },
  );

  testWidgets('sleep dial quarter labels sit on the corresponding tick rays', (
    tester,
  ) async {
    await render(
      tester,
      SleepClockChart(
        events: [_interval(8, 0, 360)],
        types: [sleepType()],
        disputedIds: const {},
        zone: zone,
      ),
    );
    final center = tester.getCenter(find.byKey(const Key('sleep-clock-paint')));
    final midnight = tester.getCenter(find.text('00:00'));
    final morning = tester.getCenter(find.text('06:00'));
    final noon = tester.getCenter(find.text('12:00'));
    final evening = tester.getCenter(find.text('18:00'));
    expect(midnight.dx, closeTo(center.dx, 1));
    expect(midnight.dy, lessThan(center.dy));
    expect(noon.dx, closeTo(center.dx, 1));
    expect(noon.dy, greaterThan(center.dy));
    expect(morning.dy, closeTo(center.dy, 1));
    expect(morning.dx, greaterThan(center.dx));
    expect(evening.dy, closeTo(center.dy, 1));
    expect(evening.dx, lessThan(center.dx));
  });

  testWidgets(
    'the repeated hour is painted twice and ends at the second 02:30',
    (tester) async {
      final night = EventRecord(
        id: const EventId('fall'),
        typeId: sleepType().id,
        personId: mePerson().id,
        start: dstEarlyWake().end!,
        end: dstLateWake().end,
        createdAtUtc: dstEarlyWake().end!.utc,
        modifiedAtUtc: dstLateWake().end!.utc,
        revisionId: const RevisionId('r-fall'),
      );
      await render(
        tester,
        SleepClockChart(
          events: [night],
          types: [sleepType()],
          disputedIds: const {},
          zone: dstZone(),
        ),
      );
      expect(
        tester.renderObject(find.byKey(const Key('sleep-clock-paint'))),
        paints
          ..arc(startAngle: -3 * math.pi / 8, sweepAngle: math.pi / 8)
          ..something(
            (method, args) =>
                method == #drawArc &&
                ((args[1] as double) + math.pi / 3).abs() < 1e-10 &&
                ((args[2] as double) - math.pi / 24).abs() < 1e-10,
          ),
      );
    },
  );
}
