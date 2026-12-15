import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/sleep_report.dart';
import '../../domain/wake_series.dart';

/// Formats the local clock reading at [utc] in the graph zone as HH:MM.
String clockTextAt(GraphZone zone, DateTime utc) {
  final local = zone.localAt(utc);
  final time = '${_two(local.hour)}:${_two(local.minute)}';
  final fraction = local.millisecond * 1000 + local.microsecond;
  if (fraction == 0 && local.second == 0) return time;
  final suffix = fraction == 0
      ? ''
      : '.${fraction.toString().padLeft(6, '0').replaceFirst(RegExp(r'0+$'), '')}';
  return '$time:${_two(local.second)}$suffix';
}

String analysisDuration(Duration value) {
  final remainder = value.inMicroseconds % Duration.microsecondsPerMinute;
  if (remainder == 0) return durationLabel(value);
  final prefix = value.inMinutes == 0 ? '' : '${durationLabel(value)} ';
  return '$prefix${CircalogStrings.formatSeconds(remainder / Duration.microsecondsPerSecond)} s';
}

String shortDateAt(GraphZone zone, DateTime utc) {
  final local = zone.localAt(utc);
  return shortDateLabel(DateTime.utc(local.year, local.month, local.day));
}

String _weekdayShort(DateTime day) {
  const names = <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${names[day.weekday - 1]} ${shortDateLabel(day)}';
}

String _two(int value) => value.toString().padLeft(2, '0');

double _minuteOfDay(DateTime local) =>
    local
        .difference(DateTime.utc(local.year, local.month, local.day))
        .inMicroseconds /
    Duration.microsecondsPerMinute;

String _hoursTick(double value) =>
    '${CircalogStrings.formatHours(value).replaceAll(' h', '')} h';

String _signedMinutesTick(double value) {
  if (value == 0) {
    return '0 min';
  }
  return CircalogStrings.formatSignedMinutes(value);
}

/// One completed sleep span plotted on the 24-hour dial.
final class SleepClockSpan {
  const SleepClockSpan({
    required this.eventId,
    required this.startMinutes,
    required this.durationMinutes,
    this.repeated = false,
    this.wakeMinutes,
    this.wakeRepeated = false,
  });

  final EventId eventId;

  /// Local start time of day in minutes, 0 <= startMinutes < 1440.
  final double startMinutes;

  /// UTC elapsed duration of the closed sleep session.
  final double durationMinutes;
  final bool repeated;
  final double? wakeMinutes;
  final bool wakeRepeated;
}

List<SleepClockSpan> buildSleepClockSpans({
  required List<EventRecord> events,
  Map<EventId, SleepReport> sleepReports = const {},
  required List<EventType> types,
  required Set<EventId> disputedIds,
  required GraphZone zone,
  EventTypeId sleepTypeId = const EventTypeId('t-sleep'),
}) {
  final typeById = <EventTypeId, EventType>{
    for (final type in types) type.id: type,
  };
  final spans = <SleepClockSpan>[];
  final transitions = zone.transitions.toList()
    ..sort((a, b) => a.utc.compareTo(b.utc));
  // The second pass is a half-open UTC range belonging to the zone, even when the sleeper was awake at the transition. Its length is the actual offset decrease.
  final boundaries = <DateTime>{};
  final repeats = <SleepRange>[];
  var offset = zone.offsetMinutes;
  for (final change in transitions) {
    final start = change.utc.toUtc();
    boundaries.add(start);
    final rollback = offset - change.offsetMinutesAfter;
    if (rollback > 0) {
      final end = start.add(Duration(minutes: rollback));
      repeats.add((start: start, end: end));
      boundaries.add(end);
    }
    offset = change.offsetMinutesAfter;
  }
  final cuts = boundaries.toList()..sort();
  bool repeatedAt(DateTime utc) => repeats.any(
    (range) => !utc.isBefore(range.start) && utc.isBefore(range.end),
  );

  final ordered = events.toList()
    ..sort((a, b) {
      final byStart = a.start.utc.compareTo(b.start.utc);
      if (byStart != 0) {
        return byStart;
      }
      return a.id.value.compareTo(b.id.value);
    });
  for (final event in ordered) {
    if (event.isDeleted ||
        disputedIds.contains(event.id) ||
        event.typeId != sleepTypeId ||
        typeById[event.typeId]?.kind != EventTypeKind.interval ||
        event.end == null) {
      continue;
    }
    final report = sleepReports[event.id] ?? SleepReport.from(event);
    for (final span in report.spans) {
      // UTC and dial minutes advance together only within a constant-offset segment. Restart at the new wall reading, leaving skipped hours blank and moving a repeated pass inward.
      var start = span.start;
      for (final end in [
        for (final cut in cuts)
          if (cut.isAfter(span.start) && cut.isBefore(span.end)) cut,
        span.end,
      ]) {
        final atWake = end == report.wake?.utc;
        spans.add(
          SleepClockSpan(
            eventId: event.id,
            startMinutes: _minuteOfDay(zone.localAt(start)),
            durationMinutes:
                end.difference(start).inMicroseconds /
                Duration.microsecondsPerMinute,
            repeated: repeatedAt(start),
            wakeMinutes: atWake ? _minuteOfDay(zone.localAt(end)) : null,
            wakeRepeated: atWake && repeatedAt(end),
          ),
        );
        start = end;
      }
    }
  }
  return spans;
}

/// A sleep clock view: a circular 24-hour dial with explicit quarter labels,
/// the graph zone, completed sleep arcs and visibly excluded open sleeps.
class SleepClockChart extends StatelessWidget {
  const SleepClockChart({
    super.key,
    required this.events,
    required this.types,
    required this.disputedIds,
    required this.zone,
    this.sleepReports = const {},
    this.sleepTypeId = const EventTypeId('t-sleep'),
    this.onOpenEntry,
  });

  final List<EventRecord> events;
  final List<EventType> types;
  final Set<EventId> disputedIds;
  final GraphZone zone;
  final Map<EventId, SleepReport> sleepReports;
  final EventTypeId sleepTypeId;
  final ValueChanged<EventRecord>? onOpenEntry;

  List<SleepClockSpan> get spans => buildSleepClockSpans(
    events: events,
    sleepReports: sleepReports,
    types: types,
    disputedIds: disputedIds,
    zone: zone,
    sleepTypeId: sleepTypeId,
  );

  String _description(EventRecord event, SleepReport report) {
    final onset = report.onset;
    final wake = report.wake;
    final asleep = report.asleep;
    final bed = report.inBed;
    final details = <String>[
      shortDateAt(zone, event.start.utc),
      if (onset != null && wake != null)
        '${clockTextAt(zone, onset.utc)} → ${clockTextAt(zone, wake.utc)}',
      if (asleep != null)
        'Asleep ${analysisDuration(asleep)}'
      else
        'Asleep unknown',
      if (bed != null) 'In bed ${analysisDuration(bed)}',
      for (final gap in report.gaps)
        'Awake ${clockTextAt(zone, gap.start)} → ${clockTextAt(zone, gap.end)}',
      if (report.unplaced > Duration.zero)
        CircalogStrings.uncertainGapLabel(report.unplaced.inMinutes),
      for (final change in zone.transitions)
        if (change.utc.isAfter(event.start.utc) &&
            !change.utc.isAfter(event.end!.utc))
          change.offsetMinutesAfter <
                  zone.offsetAt(
                    change.utc.subtract(const Duration(microseconds: 1)),
                  )
              ? 'Clock moves back · repeated time on inner arc'
              : 'Clock moves forward · skipped time',
    ];
    return details.join(' · ');
  }

  List<EventRecord> get openSleeps {
    final typeById = <EventTypeId, EventType>{
      for (final type in types) type.id: type,
    };
    return <EventRecord>[
      for (final event in events)
        if (!event.isDeleted &&
            !disputedIds.contains(event.id) &&
            event.typeId == sleepTypeId &&
            typeById[event.typeId]?.kind == EventTypeKind.interval &&
            event.end == null)
          event,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final computedSpans = spans;
    final open = openSleeps;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              CircalogStrings.sleepClockTitle,
              key: const Key('sleep-clock-title'),
              style: theme.textTheme.titleMedium,
            ),
            Text(
              zone.label,
              key: const Key('sleep-clock-zone'),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (computedSpans.isEmpty)
          Text(
            CircalogStrings.sleepClockEmpty,
            key: const Key('sleep-clock-empty'),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final diameter = math.min(260.0, constraints.maxWidth);
              return Center(
                child: Semantics(
                  label: CircalogStrings.sleepClockSemantics(
                    computedSpans.map((span) => span.eventId).toSet().length,
                  ),
                  child: SizedBox.square(
                    dimension: diameter,
                    child: CustomPaint(
                      key: const Key('sleep-clock-paint'),
                      painter: _SleepClockPainter(
                        spans: computedSpans,
                        primary: theme.colorScheme.primary,
                        grid: theme.colorScheme.outlineVariant,
                        surface: theme.colorScheme.surface,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          for (final (label, position) in const [
                            ('00:00', Alignment(0, -0.4)),
                            ('06:00', Alignment(0.44, 0)),
                            ('12:00', Alignment(0, 0.4)),
                            ('18:00', Alignment(-0.44, 0)),
                          ])
                            Align(
                              alignment: position,
                              child: SizedBox(
                                width: diameter * 0.20,
                                height: diameter * 0.11,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    label,
                                    style: theme.textTheme.labelLarge,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            CircalogStrings.sleepClockLocalTime,
            key: const Key('sleep-clock-axis'),
            style: theme.textTheme.labelMedium,
          ),
        ),
        for (final event in events)
          if (event.end != null &&
              !disputedIds.contains(event.id) &&
              sleepReports[event.id] != null)
            TextButton(
              key: Key('sleep-report-${event.id.value}'),
              onPressed: onOpenEntry == null ? null : () => onOpenEntry!(event),
              child: Text(_description(event, sleepReports[event.id]!)),
            ),
        if (open.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          for (final event in open)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: OutlinedButton(
                key: Key('sleep-clock-open-${event.id.value}'),
                onPressed: onOpenEntry == null
                    ? null
                    : () => onOpenEntry!(event),
                child: Text(
                  '${CircalogStrings.statsExclusionOpen} · '
                  '${shortDateAt(zone, event.start.utc)} '
                  '${clockTextAt(zone, event.start.utc)}',
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _SleepClockPainter extends CustomPainter {
  const _SleepClockPainter({
    required this.spans,
    required this.primary,
    required this.grid,
    required this.surface,
  });

  final List<SleepClockSpan> spans;
  final Color primary;
  final Color grid;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 12;
    if (radius <= 0) {
      return;
    }
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = grid;
    canvas.drawCircle(center, radius, ring);
    canvas.drawCircle(center, radius * 0.62, ring);
    final tick = Paint()
      ..strokeWidth = 1.5
      ..color = grid;
    for (var hour = 0; hour < 24; hour++) {
      final angle = (hour / 24 * 2 * math.pi) - math.pi / 2;
      final inner = hour % 6 == 0 ? radius - 12 : radius - 7;
      final start = center + Offset(math.cos(angle), math.sin(angle)) * inner;
      final end = center + Offset(math.cos(angle), math.sin(angle)) * radius;
      canvas.drawLine(start, end, tick);
    }
    final sleepPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.butt
      ..color = primary;
    double lane(bool repeated) => radius * (repeated ? 0.70 : 0.82);
    for (final span in spans) {
      final rect = Rect.fromCircle(center: center, radius: lane(span.repeated));
      final startAngle = (span.startMinutes / 1440 * 2 * math.pi) - math.pi / 2;
      final sweep =
          (span.durationMinutes.clamp(0.0, 1440.0) / 1440 * 2 * math.pi)
              .toDouble();
      if (sweep <= 0) {
        continue;
      }
      canvas.drawArc(rect, startAngle, sweep, false, sleepPaint);
      final wake = span.wakeMinutes;
      if (wake == null) continue;
      final endAngle = wake / 1440 * 2 * math.pi - math.pi / 2;
      final endPoint =
          center +
          Offset(math.cos(endAngle), math.sin(endAngle)) *
              lane(span.wakeRepeated);
      canvas.drawCircle(endPoint, 4, Paint()..color = surface);
      canvas.drawCircle(endPoint, 3, Paint()..color = primary);
    }
    canvas.drawCircle(center, 4, Paint()..color = primary);
  }

  @override
  bool shouldRepaint(covariant _SleepClockPainter oldDelegate) {
    return oldDelegate.spans != spans ||
        oldDelegate.primary != primary ||
        oldDelegate.grid != grid ||
        oldDelegate.surface != surface;
  }
}

typedef _Tick = ({double x, String text});

double _timeFraction(DateTime time, DateTime first, DateTime last) {
  final span = last.difference(first).inMicroseconds;
  return span == 0 ? 0.5 : time.difference(first).inMicroseconds / span;
}

/// One plotted wake-change point with its local clock change in minutes.
final class WakeChangePoint {
  const WakeChangePoint({
    required this.eventId,
    required this.x,
    required this.minutes,
    required this.segment,
  });

  final EventId eventId;
  final double x;
  final double minutes;
  final int segment;
}

/// Wake-time change view. It plots local clock changes in minutes, separate
/// from elapsed time, keeps ambiguous unlinked wakes visible with candidate
/// choices, and shows missing-day breaks. Daily is the default series mode;
/// Episodes shows every successive wake without nap labels.
class WakeChangeChart extends StatelessWidget {
  const WakeChangeChart({super.key, required this.series, this.onChooseWake});

  final WakeSeries series;
  final ValueChanged<WakeSample>? onChooseWake;

  List<WakeChangePoint> get points {
    final plotted = series.clearSamples
        .where(
          (sample) => sample.wake != null && sample.localClockDelta != null,
        )
        .toList();
    final segmentByEvent = <EventId, int>{};
    DateTime axisTime(WakeSample sample) => series.mode == WakeSeriesMode.daily
        ? sample.diaryDay
        : sample.wake!.utc;
    for (var index = 0; index < series.segments.length; index++) {
      for (final sample in series.segments[index]) {
        segmentByEvent[sample.eventId] = index;
      }
    }
    return <WakeChangePoint>[
      for (var index = 0; index < plotted.length; index++)
        WakeChangePoint(
          eventId: plotted[index].eventId,
          x: _timeFraction(
            axisTime(plotted[index]),
            axisTime(plotted.first),
            axisTime(plotted.last),
          ),
          minutes:
              plotted[index].localClockDelta!.inMicroseconds /
              Duration.microsecondsPerMinute,
          segment: segmentByEvent[plotted[index].eventId] ?? 0,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final zone = series.zone;
    final closed = <WakeSample>[
      for (final sample in series.samples)
        if (sample.wake != null) sample,
    ];
    final changePoints = points;
    final hasAny = closed.isNotEmpty || series.excludedOpenSamples.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              CircalogStrings.wakeChangeTitle,
              key: const Key('wake-change-title'),
              style: theme.textTheme.titleMedium,
            ),
            Text(
              series.mode == WakeSeriesMode.daily
                  ? CircalogStrings.wakeSeriesDaily
                  : CircalogStrings.wakeSeriesEpisodes,
              key: const Key('wake-chart-mode'),
              style: theme.textTheme.labelLarge,
            ),
            Text(
              zone.label,
              key: const Key('wake-chart-zone'),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (!hasAny)
          Text(CircalogStrings.wakeChangeNoData, key: const Key('wake-empty'))
        else ...<Widget>[
          const Text(
            'Local clock change compares times since midnight, ignoring dates. Elapsed time follows UTC.',
          ),
          if (changePoints.isEmpty)
            Text(
              CircalogStrings.wakeChangeNoComparison,
              key: const Key('wake-no-comparison'),
            )
          else
            _ChartCanvas(
              chartKey: 'wake-chart',
              yAxisLabel: CircalogStrings.statsUnitClockChange,
              xAxisLabel: series.mode == WakeSeriesMode.daily
                  ? CircalogStrings.chartAxisDiaryDay
                  : CircalogStrings.chartAxisWakeEpisode,
              yTicks: _wakeYAxisTicks(changePoints),
              xTicks: _wakeXAxisTicks(series, changePoints),
              painter: _WakeChangePainter(
                points: changePoints,
                topMinutes: _wakeTopMinutes(changePoints),
                grid: theme.colorScheme.outlineVariant,
                line: theme.colorScheme.primary,
                point: theme.colorScheme.secondary,
                surface: theme.colorScheme.surface,
              ),
            ),
          if (series.gaps.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            for (final gap in series.gaps)
              _WakeGapNotice(gap: gap, zone: zone, onChooseWake: onChooseWake),
          ],
          if (series.excludedOpenSamples.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              CircalogStrings.wakeChangeOpenExcluded(series.excludedOpenCount),
              key: const Key('wake-open-excluded'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          for (final sample in closed)
            _WakeSampleRow(sample: sample, zone: zone),
        ],
      ],
    );
  }

  double _wakeTopMinutes(List<WakeChangePoint> plotted) {
    var maximum = 30.0;
    for (final point in plotted) {
      maximum = math.max(maximum, point.minutes.abs());
    }
    return (maximum / 30).ceil() * 30.0;
  }

  List<String> _wakeYAxisTicks(List<WakeChangePoint> plotted) {
    final top = _wakeTopMinutes(plotted);
    return <String>[
      _signedMinutesTick(-top),
      _signedMinutesTick(0),
      _signedMinutesTick(top),
    ];
  }

  List<_Tick> _wakeXAxisTicks(
    WakeSeries series,
    List<WakeChangePoint> plotted,
  ) {
    final labels = <String>[
      for (final sample in series.clearSamples)
        if (sample.wake != null && sample.localClockDelta != null)
          series.mode == WakeSeriesMode.daily
              ? shortDateLabel(sample.diaryDay)
              : '${shortDateLabel(sample.diaryDay)}\n'
                    '${clockTextAt(series.zone, sample.wake!.utc)}',
    ];
    return [
      for (var i = 0; i < plotted.length; i++)
        (x: plotted[i].x, text: labels[i]),
    ];
  }
}

class _WakeGapNotice extends StatelessWidget {
  const _WakeGapNotice({
    required this.gap,
    required this.zone,
    required this.onChooseWake,
  });

  final WakeGap gap;
  final GraphZone zone;
  final ValueChanged<WakeSample>? onChooseWake;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = _weekdayShort(gap.diaryDay);
    final dateKey =
        '${gap.diaryDay.year}-${_two(gap.diaryDay.month)}-'
        '${_two(gap.diaryDay.day)}';
    if (gap.kind == WakeGapKind.missing) {
      return Padding(
        key: Key('wake-gap-missing-$dateKey'),
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          CircalogStrings.wakeChangeGapMissing(day),
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    return Padding(
      key: Key('wake-gap-ambiguous-$dateKey'),
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            CircalogStrings.wakeChangeGapAmbiguous(day),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final candidate in gap.candidates)
                OutlinedButton(
                  key: Key('wake-choice-${candidate.eventId.value}'),
                  onPressed: onChooseWake == null
                      ? null
                      : () => onChooseWake!(candidate),
                  child: Text(
                    CircalogStrings.wakeChangeChoose(
                      candidate.wake == null
                          ? ''
                          : clockTextAt(zone, candidate.wake!.utc),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WakeSampleRow extends StatelessWidget {
  const _WakeSampleRow({required this.sample, required this.zone});

  final WakeSample sample;
  final GraphZone zone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wake = sample.wake!;
    final time = clockTextAt(zone, wake.utc);
    final date = shortDateLabel(sample.diaryDay);
    final local = sample.localClockDelta;
    final elapsed = sample.elapsedDelta;
    final String detail;
    if (local != null && elapsed != null) {
      detail =
          '${CircalogStrings.formatSignedMinutes(local.inMicroseconds / Duration.microsecondsPerMinute)} '
          'local · elapsed ${analysisDuration(elapsed)}';
    } else if (sample.ambiguous && !sample.clear) {
      detail = CircalogStrings.wakeChangeAwaitingChoice;
    } else {
      detail = CircalogStrings.wakeChangeNoComparisonLabel;
    }
    return Container(
      key: Key('wake-sample-${sample.eventId.value}'),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Wrap(
        spacing: 8,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Text('$date $time', style: theme.textTheme.bodyMedium),
          Text(
            detail,
            key: Key('wake-delta-${sample.eventId.value}'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _WakeChangePainter extends CustomPainter {
  const _WakeChangePainter({
    required this.points,
    required this.topMinutes,
    required this.grid,
    required this.line,
    required this.point,
    required this.surface,
  });

  final List<WakeChangePoint> points;
  final double topMinutes;
  final Color grid;
  final Color line;
  final Color point;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) {
      return;
    }
    double yFor(double minutes) {
      final normalized = (minutes + topMinutes) / (2 * topMinutes);
      return size.height * (1 - normalized);
    }

    double xFor(double normalizedX) => size.width * normalizedX;

    final gridPaint = Paint()
      ..strokeWidth = 1
      ..color = grid;
    for (final fraction in <double>[0, 0.5, 1]) {
      final y = size.height * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final zeroY = yFor(0);
    canvas.drawLine(
      Offset(0, zeroY),
      Offset(size.width, zeroY),
      Paint()
        ..strokeWidth = 1.5
        ..color = grid,
    );
    final bySegment = <int, List<WakeChangePoint>>{};
    for (final item in points) {
      bySegment.putIfAbsent(item.segment, () => <WakeChangePoint>[]).add(item);
    }
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round
      ..color = line;
    for (final segment in bySegment.values) {
      if (segment.length > 1) {
        final path = Path();
        final first = segment.first;
        path.moveTo(xFor(first.x), yFor(first.minutes));
        for (final item in segment.skip(1)) {
          path.lineTo(xFor(item.x), yFor(item.minutes));
        }
        canvas.drawPath(path, linePaint);
      }
    }
    for (final item in points) {
      final center = Offset(xFor(item.x), yFor(item.minutes));
      canvas.drawCircle(center, 5.5, Paint()..color = surface);
      canvas.drawCircle(center, 4, Paint()..color = point);
    }
  }

  @override
  bool shouldRepaint(covariant _WakeChangePainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.topMinutes != topMinutes ||
        oldDelegate.grid != grid ||
        oldDelegate.line != line ||
        oldDelegate.point != point ||
        oldDelegate.surface != surface;
  }
}

/// One completed interval duration point in hours.
final class DurationPoint {
  const DurationPoint({
    required this.eventId,
    required this.typeId,
    required this.typeName,
    required this.startUtc,
    required this.day,
    required this.hours,
  });

  final EventId eventId;
  final EventTypeId typeId;
  final String typeName;
  final DateTime startUtc;
  final DateTime day;
  final double hours;
}

List<DurationPoint> buildDurationPoints({
  required List<EventRecord> events,
  Map<EventId, SleepReport> sleepReports = const {},
  required List<EventType> types,
  required Set<EventId> disputedIds,
  required GraphZone zone,
}) {
  final typeById = <EventTypeId, EventType>{
    for (final type in types) type.id: type,
  };
  final points = <DurationPoint>[];
  final ordered = events.toList()
    ..sort((a, b) {
      final byStart = a.start.utc.compareTo(b.start.utc);
      if (byStart != 0) {
        return byStart;
      }
      return a.id.value.compareTo(b.id.value);
    });
  for (final event in ordered) {
    if (event.isDeleted ||
        disputedIds.contains(event.id) ||
        event.end == null) {
      continue;
    }
    final type = typeById[event.typeId];
    if (type == null || type.kind != EventTypeKind.interval) {
      continue;
    }
    final report = sleepReports[event.id];
    final duration = report == null ? event.duration : report.asleep;
    if (duration == null) continue;
    final start = report?.onset ?? event.start;
    final localStart = zone.localAt(start.utc);
    points.add(
      DurationPoint(
        eventId: event.id,
        typeId: event.typeId,
        typeName: type.name,
        startUtc: start.utc,
        day: DateTime.utc(localStart.year, localStart.month, localStart.day),
        hours: duration.inMicroseconds / Duration.microsecondsPerHour,
      ),
    );
  }
  return points..sort((a, b) => a.startUtc.compareTo(b.startUtc));
}

/// Duration trend view: completed interval durations over time with the Hours
/// axis kept distinct from wake clock changes.
class DurationTrendChart extends StatelessWidget {
  const DurationTrendChart({
    super.key,
    required this.events,
    required this.types,
    required this.disputedIds,
    required this.zone,
    this.sleepReports = const {},
  });

  final List<EventRecord> events;
  final List<EventType> types;
  final Set<EventId> disputedIds;
  final GraphZone zone;
  final Map<EventId, SleepReport> sleepReports;

  List<DurationPoint> get points => buildDurationPoints(
    events: events,
    sleepReports: sleepReports,
    types: types,
    disputedIds: disputedIds,
    zone: zone,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final computed = points;
    final typeById = <EventTypeId, EventType>{
      for (final type in types) type.id: type,
    };
    final openCount = events.where((event) {
      return !event.isDeleted &&
          !disputedIds.contains(event.id) &&
          event.end == null &&
          typeById[event.typeId]?.kind == EventTypeKind.interval;
    }).length;
    final typeOrder = <EventTypeId>[];
    for (final point in computed) {
      if (!typeOrder.contains(point.typeId)) {
        typeOrder.add(point.typeId);
      }
    }
    final palette = <Color>[
      theme.colorScheme.primary,
      theme.colorScheme.secondary,
      theme.colorScheme.tertiary,
      theme.colorScheme.error,
    ];
    final colorByType = <EventTypeId, Color>{
      for (var index = 0; index < typeOrder.length; index++)
        typeOrder[index]: palette[index % palette.length],
    };
    final maxHours = computed.isEmpty
        ? 0.0
        : computed.map((point) => point.hours).reduce((a, b) => a > b ? a : b);
    final yTop = math.max(1.0, (maxHours / 2).ceil() * 2.0);
    final ticks = [
      for (final point in computed)
        (
          x: _timeFraction(
            point.startUtc,
            computed.first.startUtc,
            computed.last.startUtc,
          ),
          text:
              '${shortDateLabel(point.day)}\n${clockTextAt(zone, point.startUtc)}',
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          CircalogStrings.durationTrendTitle,
          key: const Key('duration-trend-title'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (computed.isEmpty)
          Text(
            CircalogStrings.durationTrendEmpty,
            key: const Key('duration-empty'),
          )
        else
          _ChartCanvas(
            chartKey: 'duration-chart',
            yAxisLabel: CircalogStrings.statsUnitHours,
            xAxisLabel: CircalogStrings.chartAxisDate,
            yTicks: <String>[
              _hoursTick(0),
              _hoursTick(yTop / 2),
              _hoursTick(yTop),
            ],
            xTicks: ticks,
            painter: _DurationTrendPainter(
              points: computed,
              ticks: ticks,
              topHours: yTop,
              colors: colorByType,
              grid: theme.colorScheme.outlineVariant,
              surface: theme.colorScheme.surface,
            ),
          ),
        if (computed.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: <Widget>[
              for (final typeId in typeOrder)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 10,
                      height: 10,
                      color: colorByType[typeId],
                    ),
                    const SizedBox(width: 4),
                    Text(
                      typeById[typeId]?.name ?? CircalogStrings.entry,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
            ],
          ),
        ],
        if (events.any(
          (e) =>
              e.end != null &&
              sleepReports.containsKey(e.id) &&
              sleepReports[e.id]!.asleep == null,
        ))
          const Text(
            'Sleep with unknown timing is omitted from duration totals.',
          ),
        if (openCount > 0) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            CircalogStrings.durationTrendOpenExcluded(openCount),
            key: const Key('duration-open-excluded'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class _DurationTrendPainter extends CustomPainter {
  const _DurationTrendPainter({
    required this.points,
    required this.ticks,
    required this.topHours,
    required this.colors,
    required this.grid,
    required this.surface,
  });

  final List<DurationPoint> points;
  final List<_Tick> ticks;
  final double topHours;
  final Map<EventTypeId, Color> colors;
  final Color grid;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty || size.width <= 0 || size.height <= 0) {
      return;
    }
    final gridPaint = Paint()
      ..strokeWidth = 1
      ..color = grid;
    for (final fraction in <double>[0, 0.5, 1]) {
      final y = size.height * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    double yFor(double hours) => size.height * (1 - hours / topHours);

    final paths = <EventTypeId, Path>{};
    for (var index = 0; index < points.length; index++) {
      final point = points[index];
      final color = colors[point.typeId] ?? colors.values.first;
      final center = Offset(size.width * ticks[index].x, yFor(point.hours));
      final path = paths[point.typeId];
      if (path == null) {
        final fresh = Path()..moveTo(center.dx, center.dy);
        paths[point.typeId] = fresh;
      } else {
        path.lineTo(center.dx, center.dy);
      }
      canvas.drawLine(
        Offset(center.dx, yFor(0)),
        center,
        Paint()
          ..strokeWidth = 2
          ..color = color.withValues(alpha: 0.55),
      );
      canvas.drawCircle(center, 5, Paint()..color = surface);
      canvas.drawCircle(center, 4, Paint()..color = color);
    }
    for (final entry in paths.entries) {
      canvas.drawPath(
        entry.value,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = colors[entry.key] ?? grid,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DurationTrendPainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.topHours != topHours ||
        oldDelegate.colors != colors ||
        oldDelegate.grid != grid ||
        oldDelegate.surface != surface;
  }
}

/// One light-therapy session plotted against its start clock time.
final class LightPoint {
  const LightPoint({
    required this.event,
    required this.startMinutes,
    required this.hours,
  });

  final EventRecord event;
  final double startMinutes;
  final double hours;
}

List<LightPoint> buildLightPoints({
  required List<EventRecord> events,
  required List<EventType> types,
  required Set<EventId> disputedIds,
  required GraphZone zone,
}) {
  final typeById = <EventTypeId, EventType>{
    for (final type in types) type.id: type,
  };
  bool isLight(EventRecord event) {
    final type = typeById[event.typeId];
    return event.typeId == const EventTypeId('t-light-therapy') ||
        type?.name.toLowerCase() == 'light therapy';
  }

  final points = <LightPoint>[];
  final ordered = events.toList()
    ..sort((a, b) {
      final byStart = a.start.utc.compareTo(b.start.utc);
      if (byStart != 0) {
        return byStart;
      }
      return a.id.value.compareTo(b.id.value);
    });
  for (final event in ordered) {
    if (event.isDeleted ||
        disputedIds.contains(event.id) ||
        !isLight(event) ||
        event.end == null) {
      continue;
    }
    final localStart = zone.localAt(event.start.utc);
    final duration = event.end!.utc.difference(event.start.utc);
    points.add(
      LightPoint(
        event: event,
        startMinutes: _minuteOfDay(localStart),
        hours: duration.inMicroseconds / Duration.microsecondsPerHour,
      ),
    );
  }
  return points;
}

/// The axes describe manual sessions only. Check for measurements before asserting that none exist; an unavailable check must not hide the duration chart.
class LightSessionsChart extends StatelessWidget {
  const LightSessionsChart({
    super.key,
    this.hasReading,
    required this.events,
    required this.types,
    required this.disputedIds,
    required this.zone,
    this.onOpenEntry,
  });

  final Future<bool>? hasReading;
  final List<EventRecord> events;
  final List<EventType> types;
  final Set<EventId> disputedIds;
  final GraphZone zone;
  final ValueChanged<EventRecord>? onOpenEntry;

  List<LightPoint> get points => buildLightPoints(
    events: events,
    types: types,
    disputedIds: disputedIds,
    zone: zone,
  );

  List<EventRecord> get openLightSessions {
    final typeById = <EventTypeId, EventType>{
      for (final type in types) type.id: type,
    };
    bool isLight(EventRecord event) {
      final type = typeById[event.typeId];
      return event.typeId == const EventTypeId('t-light-therapy') ||
          type?.name.toLowerCase() == 'light therapy';
    }

    return <EventRecord>[
      for (final event in events)
        if (!event.isDeleted &&
            !disputedIds.contains(event.id) &&
            isLight(event) &&
            event.end == null)
          event,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final computed = points;
    final open = openLightSessions;
    final maxHours = computed.isEmpty
        ? 0.0
        : computed.map((point) => point.hours).reduce((a, b) => a > b ? a : b);
    final yTop = math.max(1.0, (maxHours * 2).ceil() / 2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          CircalogStrings.lightSessionsTitle,
          key: const Key('light-title'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (computed.isEmpty)
          Text(
            CircalogStrings.lightSessionsEmpty,
            key: const Key('light-empty'),
          )
        else ...<Widget>[
          _ChartCanvas(
            chartKey: 'light-chart',
            yAxisLabel: CircalogStrings.statsUnitHours,
            xAxisLabel: CircalogStrings.chartAxisStartTime,
            yTicks: <String>[
              _hoursTick(0),
              _hoursTick(yTop / 2),
              _hoursTick(yTop),
            ],
            xTicks: [
              for (final hour in [0, 6, 12, 18, 24])
                (x: hour / 24, text: '${_two(hour)}:00'),
            ],
            painter: _LightSessionsPainter(
              points: computed,
              topHours: yTop,
              grid: theme.colorScheme.outlineVariant,
              point: theme.colorScheme.secondary,
              surface: theme.colorScheme.surface,
            ),
          ),
          const SizedBox(height: 8),
          for (final point in computed)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: OutlinedButton(
                key: Key('light-session-${point.event.id.value}'),
                onPressed: onOpenEntry == null
                    ? null
                    : () => onOpenEntry!(point.event),
                child: Text(
                  '${shortDateAt(zone, point.event.start.utc)} '
                  '${clockTextAt(zone, point.event.start.utc)} · '
                  '${durationLabel(point.event.duration!)}',
                ),
              ),
            ),
        ],
        if (open.isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            CircalogStrings.lightSessionsOpenExcluded,
            key: const Key('light-open-excluded'),
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 6),
        FutureBuilder<bool>(
          future: hasReading,
          builder: (context, snapshot) {
            final empty = snapshot.connectionState == ConnectionState.done &&
                snapshot.data == false;
            return Text(
              empty ? CircalogStrings.lightReadingEmpty : CircalogStrings.lightReadingHint,
              key: Key(empty ? 'light-reading-empty' : 'light-reading-hint'),
              style: theme.textTheme.bodySmall,
            );
          },
        ),
      ],
    );
  }
}

class _LightSessionsPainter extends CustomPainter {
  const _LightSessionsPainter({
    required this.points,
    required this.topHours,
    required this.grid,
    required this.point,
    required this.surface,
  });

  final List<LightPoint> points;
  final double topHours;
  final Color grid;
  final Color point;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) {
      return;
    }
    final gridPaint = Paint()
      ..strokeWidth = 1
      ..color = grid;
    for (final fraction in <double>[0, 0.5, 1]) {
      final y = size.height * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    for (final entry in points) {
      final x =
          size.width * (entry.startMinutes / 1440).clamp(0.0, 1.0).toDouble();
      final y =
          size.height *
          (1 - (entry.hours / topHours).clamp(0.0, 1.0)).toDouble();
      final center = Offset(x, y);
      canvas.drawLine(
        Offset(x, size.height),
        center,
        Paint()
          ..strokeWidth = 2
          ..color = point.withValues(alpha: 0.55),
      );
      canvas.drawCircle(center, 5.5, Paint()..color = surface);
      canvas.drawCircle(center, 4, Paint()..color = point);
    }
  }

  @override
  bool shouldRepaint(covariant _LightSessionsPainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.topHours != topHours ||
        oldDelegate.grid != grid ||
        oldDelegate.point != point ||
        oldDelegate.surface != surface;
  }
}

class _ChartCanvas extends StatelessWidget {
  const _ChartCanvas({
    required this.chartKey,
    required this.painter,
    required this.yAxisLabel,
    required this.xAxisLabel,
    required this.yTicks,
    required this.xTicks,
  });

  final String chartKey;
  final CustomPainter painter;
  final String yAxisLabel;
  final String xAxisLabel;
  final List<String> yTicks;
  final List<_Tick> xTicks;

  /// Always keep both ends. Thin only labels that would collide; never redistribute dates into equal-width slots.
  Iterable<_Tick> _visibleTicks(double width, double labelWidth) sync* {
    final first = xTicks.first;
    final last = xTicks.last;
    yield first;
    if (first.x == last.x) return;
    var previous = first.x;
    for (final tick in xTicks.skip(1)) {
      if ((tick.x - previous) * width >= labelWidth &&
          (last.x - tick.x) * width >= labelWidth) {
        yield tick;
        previous = tick.x;
      }
    }
    yield last;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          yAxisLabel,
          key: Key('$chartKey-axis-y'),
          style: theme.textTheme.labelMedium,
        ),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, constraints) {
            const height = 180.0;
            const top = 20.0;
            final scaled = MediaQuery.textScalerOf(context).scale(12);
            final left = math.min(constraints.maxWidth * 0.34, scaled * 7 + 12);
            final labelWidth = math.min(
              constraints.maxWidth * 0.30,
              scaled * 5 + 12,
            );
            final width = constraints.maxWidth - left - labelWidth / 2;
            final labelHeight = math.min(72.0, scaled * 3);
            return SizedBox(
              height: top + height + 20 + labelHeight,
              child: Stack(
                children: [
                  Positioned(
                    left: left,
                    top: top,
                    width: width,
                    height: height,
                    child: CustomPaint(
                      key: Key('$chartKey-paint'),
                      painter: painter,
                    ),
                  ),
                  // Ticks are supplied in increasing order; both painters and labels use a bottom-left origin.
                  for (var i = 0; i < yTicks.length; i++)
                    Positioned(
                      top: height * (1 - i / (yTicks.length - 1)),
                      left: 0,
                      width: math.max(0, left - 10),
                      height: top * 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          yTicks[i],
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ),
                  for (final tick in _visibleTicks(width, labelWidth))
                    Positioned(
                      left: left + width * tick.x - labelWidth / 2,
                      top: top + height + 20,
                      width: labelWidth,
                      height: labelHeight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          tick.text,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        Center(
          child: Text(
            xAxisLabel,
            key: Key('$chartKey-axis-x'),
            style: theme.textTheme.labelMedium,
          ),
        ),
      ],
    );
  }
}
