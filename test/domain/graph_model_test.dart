import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/interruption.dart';

import '../support/fixtures.dart';

/// Task 5.1: the graph model is pure, truthful and never invents an endpoint,
/// day shift or interruption placement.
void main() {
  GraphZone paris() => const GraphZone(
    offsetMinutes: 60,
    zoneName: 'Europe/Paris',
  );

  EventRecord eventWith({
    required EventId id,
    required EventTypeId typeId,
    required DateTime start,
    DateTime? end,
    String? zoneName,
    int offsetMinutes = 60,
  }) {
    return EventRecord(
      id: id,
      personId: mePerson().id,
      typeId: typeId,
      start: atUtc(
        start.year,
        start.month,
        start.day,
        start.hour,
        start.minute,
        offsetMinutes,
        zoneName,
      ),
      end: end == null
          ? null
          : atUtc(
              end.year,
              end.month,
              end.day,
              end.hour,
              end.minute,
              offsetMinutes,
              zoneName,
            ),
      createdAtUtc: start.toUtc(),
      modifiedAtUtc: start.toUtc(),
      revisionId: RevisionId('r-${id.value}'),
    );
  }

  test('a 23:10 to 07:10 sleep sits in the 11 December noon-to-noon column', () {
    final sleep = eventWith(
      id: const EventId('e-graph-night'),
      typeId: const EventTypeId('t-sleep'),
      start: DateTime.utc(2026, 12, 11, 23, 10),
      end: DateTime.utc(2026, 12, 12, 7, 10),
      zoneName: 'Europe/Paris',
    );
    final window = GraphWindow.noon(
      startDate: DateTime.utc(2026, 12, 11),
      dayCount: 1,
      zone: paris(),
    );
    final model = buildGraph(
      <EventRecord>[sleep],
      window,
      const GraphFilters(),
    );

    expect(model.rows, hasLength(1));
    final row = model.rows.single;
    expect(row.label, '11 Dec');
    expect(row.startUtc, DateTime.utc(2026, 12, 11, 11, 0));
    expect(row.endUtc, DateTime.utc(2026, 12, 12, 11, 0));
    final mark = row.marks.single;
    expect(mark.eventId, sleep.id);
    expect(mark.kind, GraphMarkKind.interval);
    expect(mark.open, isFalse);
    expect(mark.segmentStartUtc, DateTime.utc(2026, 12, 11, 22, 10));
    expect(mark.segmentEndUtc, DateTime.utc(2026, 12, 12, 6, 10));
    expect(mark.label, 'Sl');
    expect(mark.lane, 0);
  });

  test('an interval crossing the day boundary stays one record in two columns', () {
    final lunch = eventWith(
      id: const EventId('e-graph-boundary'),
      typeId: const EventTypeId('t-meal'),
      start: DateTime.utc(2026, 12, 11, 11, 0),
      end: DateTime.utc(2026, 12, 11, 13, 0),
    );
    final window = GraphWindow.noon(
      startDate: DateTime.utc(2026, 12, 10),
      dayCount: 2,
      zone: paris(),
    );
    final model = buildGraph(
      <EventRecord>[lunch],
      window,
      const GraphFilters(),
    );

    expect(model.records, hasLength(1));
    expect(model.records.single.id, lunch.id);
    expect(model.eventIds, <EventId>{lunch.id});
    expect(model.rows[0].marks.single.eventId, lunch.id);
    expect(model.rows[1].marks.single.eventId, lunch.id);
    expect(model.marksFor(lunch.id), hasLength(2));
    // The two drawn segments clip at noon but keep the original event record.
    expect(
      model.rows[0].marks.single.segmentEndUtc,
      model.rows[0].endUtc,
    );
    expect(
      model.rows[1].marks.single.segmentStartUtc,
      model.rows[1].startUtc,
    );
  });

  test('skipped and repeated local hours carry the graph zone label', () {
    final springZone = GraphZone(
      offsetMinutes: 60,
      zoneName: 'Europe/Paris',
      transitions: <ZoneTransition>[
        ZoneTransition(
          utc: DateTime.utc(2026, 3, 29, 1, 0),
          offsetMinutesAfter: 120,
        ),
      ],
    );
    final spring = buildGraph(
      const <EventRecord>[],
      GraphWindow.noon(
        startDate: DateTime.utc(2026, 3, 28),
        dayCount: 2,
        zone: springZone,
      ),
      const GraphFilters(),
    );
    expect(spring.rows[0].label, '28 Mar');
    expect(spring.rows[0].zoneLabel, 'Europe/Paris');
    expect(spring.rows[0].skippedHours, contains('02:00'));
    expect(spring.rows[0].repeatedHours, isEmpty);

    final autumnZone = GraphZone(
      offsetMinutes: 120,
      zoneName: 'Europe/Paris',
      transitions: <ZoneTransition>[
        ZoneTransition(
          utc: DateTime.utc(2026, 10, 25, 1, 0),
          offsetMinutesAfter: 60,
        ),
      ],
    );
    final autumn = buildGraph(
      const <EventRecord>[],
      GraphWindow.noon(
        startDate: DateTime.utc(2026, 10, 24),
        dayCount: 2,
        zone: autumnZone,
      ),
      const GraphFilters(),
    );
    expect(autumn.rows[0].label, '24 Oct');
    expect(autumn.rows[0].zoneLabel, 'Europe/Paris');
    expect(autumn.rows[0].repeatedHours, contains('02:00'));
    expect(autumn.rows[0].skippedHours, isEmpty);
  });

  test('a repeated local time needs an explicit occurrence before saving', () {
    final zone = GraphZone(
      offsetMinutes: 120,
      zoneName: 'Europe/Paris',
      transitions: <ZoneTransition>[
        ZoneTransition(
          utc: DateTime.utc(2026, 10, 25, 1, 0),
          offsetMinutesAfter: 60,
        ),
      ],
    );
    final resolved = resolveLocalWallClock(
      DateTime.utc(2026, 10, 25, 2, 30),
      zone,
    );
    expect(resolved.ambiguous, isTrue);
    expect(resolved.nonexistent, isFalse);
    expect(resolved.occurrences, hasLength(2));
    // Without an occurrence choice no instant is produced.
    expect(resolved.resolve(), isNull);
    final first = resolved.resolve(occurrence: 0)!;
    final second = resolved.resolve(occurrence: 1)!;
    expect(first.utc, DateTime.utc(2026, 10, 25, 0, 30));
    expect(first.offsetMinutes, 120);
    expect(second.utc, DateTime.utc(2026, 10, 25, 1, 30));
    expect(second.offsetMinutes, 60);
    expect(second.utc.difference(first.utc), const Duration(hours: 1));

    final springZone = GraphZone(
      offsetMinutes: 60,
      zoneName: 'Europe/Paris',
      transitions: <ZoneTransition>[
        ZoneTransition(
          utc: DateTime.utc(2026, 3, 29, 1, 0),
          offsetMinutesAfter: 120,
        ),
      ],
    );
    final missing = resolveLocalWallClock(
      DateTime.utc(2026, 3, 29, 2, 30),
      springZone,
    );
    expect(missing.nonexistent, isTrue);
    expect(missing.resolve(occurrence: 0), isNull);
  });

  test('an open end stays open without an invented end instant', () {
    final open = openSleep(atUtc(2026, 12, 11, 23, 10, 60, 'Europe/Paris'));
    final window = GraphWindow.noon(
      startDate: DateTime.utc(2026, 12, 11),
      dayCount: 1,
      zone: paris(),
    );
    final model = buildGraph(
      <EventRecord>[open],
      window,
      const GraphFilters(),
    );
    final mark = model.rows.single.marks.single;
    expect(mark.open, isTrue);
    expect(mark.end, isNull);
    expect(mark.segmentEndUtc, window.rowEndUtc(0));
  });

  test('a known interruption cuts the sleep fill and unknown placement stays labelled', () {
    final nightEvent = eventWith(
      id: const EventId('e-graph-gap'),
      typeId: const EventTypeId('t-sleep'),
      start: DateTime.utc(2026, 12, 11, 23, 10),
      end: DateTime.utc(2026, 12, 12, 7, 10),
      zoneName: 'Europe/Paris',
    );
    final known = Interruption(
      id: const InterruptionId('i-graph-known'),
      eventId: nightEvent.id,
      kind: InterruptionKind.awake,
      placementUnknown: false,
      start: atUtc(2026, 12, 12, 2, 0, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 12, 2, 20, 60, 'Europe/Paris'),
    );
    final unknown = Interruption(
      id: const InterruptionId('i-graph-unknown'),
      eventId: nightEvent.id,
      kind: InterruptionKind.awake,
      placementUnknown: true,
      durationMinutes: 15,
    );
    final window = GraphWindow.noon(
      startDate: DateTime.utc(2026, 12, 11),
      dayCount: 1,
      zone: paris(),
    );
    final model = buildGraph(
      <EventRecord>[nightEvent],
      window,
      const GraphFilters(),
      interruptionsByEvent: <EventId, List<Interruption>>{
        nightEvent.id: <Interruption>[known, unknown],
      },
    );
    final mark = model.rows.single.marks.single;
    expect(mark.cuts, hasLength(1));
    expect(mark.cuts.single.startUtc, DateTime.utc(2026, 12, 12, 1, 0));
    expect(mark.cuts.single.endUtc, DateTime.utc(2026, 12, 12, 1, 20));
    expect(mark.uncertainGapMinutes, 15);
    final visible = mark.visibleFillSpans;
    expect(visible, hasLength(2));
    final total = visible.fold<Duration>(
      Duration.zero,
      (sum, span) => sum + span.end.difference(span.start),
    );
    expect(total, const Duration(hours: 7, minutes: 40));
  });

  test('two overlapping intervals occupy separate lanes', () {
    final first = eventWith(
      id: const EventId('e-graph-a'),
      typeId: const EventTypeId('t-meal'),
      start: DateTime.utc(2026, 12, 11, 12, 0),
      end: DateTime.utc(2026, 12, 11, 13, 0),
    );
    final second = eventWith(
      id: const EventId('e-graph-b'),
      typeId: const EventTypeId('t-light-therapy'),
      start: DateTime.utc(2026, 12, 11, 12, 30),
      end: DateTime.utc(2026, 12, 11, 13, 30),
    );
    final window = GraphWindow.noon(
      startDate: DateTime.utc(2026, 12, 11),
      dayCount: 1,
      zone: paris(),
    );
    final model = buildGraph(
      <EventRecord>[first, second],
      window,
      const GraphFilters(),
    );
    final marks = model.rows.single.marks;
    expect(marks, hasLength(2));
    expect(marks.map((mark) => mark.lane).toSet(), <int>{0, 1});
  });

  test('midnight and custom windows move row boundaries without shifting dates', () {
    final midnight = GraphWindow.midnight(
      startDate: DateTime.utc(2026, 12, 11),
      dayCount: 1,
      zone: paris(),
    );
    expect(midnight.mode, GraphWindowMode.midnight);
    expect(midnight.rowStartUtc(0), DateTime.utc(2026, 12, 10, 23, 0));
    expect(midnight.rowEndUtc(0), DateTime.utc(2026, 12, 11, 23, 0));
    final custom = GraphWindow.custom(
      startDate: DateTime.utc(2026, 12, 11),
      dayCount: 1,
      boundaryHour: 21,
      boundaryMinute: 30,
      zone: paris(),
    );
    expect(custom.mode, GraphWindowMode.custom);
    expect(custom.rowStartUtc(0), DateTime.utc(2026, 12, 11, 20, 30));
    expect(custom.zone.label, 'Europe/Paris');
  });
}
