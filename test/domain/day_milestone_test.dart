import 'dart:ui' as ui;

import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/graph_model.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/features/graph/graph_painter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fixtures.dart';

EventType _milestoneType() => const EventType(
  id: EventTypeId('t-vacation'),
  name: 'Vacation',
  kind: EventTypeKind.interval,
  isDayMilestone: true,
);

EventRecord _record({
  required String id,
  required EventTypeId typeId,
  required Instant start,
  Instant? end,
}) {
  return EventRecord(
    id: EventId(id),
    personId: mePerson().id,
    typeId: typeId,
    start: start,
    end: end,
    createdAtUtc: start.utc,
    modifiedAtUtc: start.utc,
    revisionId: RevisionId('r-$id'),
  );
}

void main() {
  test('a day-milestone type paints a whole-day band with start/end lines and keeps normal hit testing', () {
    final milestoneType = _milestoneType();
    final milestone = _record(
      id: 'e-milestone',
      typeId: milestoneType.id,
      start: atUtc(2026, 12, 10, 14, 0, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 11, 10, 0, 60, 'Europe/Paris'),
    );
    final coffee = _record(
      id: 'e-coffee',
      typeId: coffeeType().id,
      start: atUtc(2026, 12, 10, 16, 0, 60, 'Europe/Paris'),
    );
    final window = GraphWindow.noon(
      startDate: DateTime.utc(2026, 12, 10),
      dayCount: 2,
      zone: const GraphZone(offsetMinutes: 60, zoneName: 'Europe/Paris'),
    );
    final model = buildGraph(
      <EventRecord>[milestone, coffee],
      window,
      const GraphFilters(),
      typeNames: <EventTypeId, String>{
        milestoneType.id: milestoneType.name,
        coffeeType().id: coffeeType().name,
      },
      typeKinds: <EventTypeId, EventTypeKind>{
        milestoneType.id: milestoneType.kind,
        coffeeType().id: coffeeType().kind,
      },
      dayMilestoneTypes: <EventTypeId>{milestoneType.id},
    );
    final milestoneMarks = model.marksFor(milestone.id);
    final coffeeMark = model.marksFor(coffee.id).single;
    expect(milestoneMarks, isNotEmpty);
    expect(milestoneMarks.every((mark) => mark.isDayMilestone), isTrue);
    expect(coffeeMark.isDayMilestone, isFalse);

    final geometry = GraphGeometry.build(
      model: model,
      size: const Size(640, 480),
    );
    final milestoneSegments = geometry.segmentsFor(milestone.id);
    expect(milestoneSegments, isNotEmpty);
    for (final segment in milestoneSegments) {
      final band = segment.milestoneBandRect;
      expect(band, isNotNull);
      expect(band!.top, geometry.plotRect.top);
      expect(band.bottom, geometry.plotRect.bottom);
      expect(band.left, greaterThanOrEqualTo(geometry.plotRect.left));
      expect(band.right, lessThanOrEqualTo(geometry.plotRect.right));
      expect(segment.milestoneStartY, isNotNull);
      expect(segment.milestoneEndY, isNotNull);
    }
    final coffeeSegment = geometry.segmentsFor(coffee.id).single;
    expect(coffeeSegment.milestoneBandRect, isNull);
    expect(
      geometry.hitTest(geometry.rects[coffee.id]!.center),
      coffee.id,
    );
    expect(
      geometry.hitTest(milestoneSegments.first.rect.center),
      milestone.id,
    );
    final band = milestoneSegments.first.milestoneBandRect!;
    final bandOnly = Offset(band.left + 2, band.top + 2);
    expect(milestoneSegments.first.rect.contains(bandOnly), isFalse);
    expect(geometry.hitTest(bandOnly), milestone.id);

    final palette = GraphPalette.fromThemeData(ThemeData.light());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    GraphPainter(geometry: geometry, palette: palette).paint(
      canvas,
      const Size(640, 480),
    );
    recorder.endRecording().dispose();
  });

  test('milestone intervals keep ordinary lanes, stack labels/lines and expose point flags', () {
    const pointMilestoneType = EventType(
      id: EventTypeId('t-flag'),
      name: 'Flag day',
      kind: EventTypeKind.instant,
      isDayMilestone: true,
    );
    final sleepType = _recordType();
    final sleep = _record(
      id: 'e-sleep',
      typeId: sleepType.id,
      start: atUtc(2026, 12, 10, 22, 0, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 11, 6, 0, 60, 'Europe/Paris'),
    );
    final firstMilestone = _record(
      id: 'e-vacation-one',
      typeId: _milestoneType().id,
      start: atUtc(2026, 12, 10, 13, 0, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 10, 18, 0, 60, 'Europe/Paris'),
    );
    final secondMilestone = _record(
      id: 'e-vacation-two',
      typeId: _milestoneType().id,
      start: atUtc(2026, 12, 10, 15, 0, 60, 'Europe/Paris'),
      end: atUtc(2026, 12, 10, 20, 0, 60, 'Europe/Paris'),
    );
    final point = _record(
      id: 'e-point-milestone',
      typeId: pointMilestoneType.id,
      start: atUtc(2026, 12, 10, 16, 0, 60, 'Europe/Paris'),
    );
    final model = buildGraph(
      <EventRecord>[sleep, firstMilestone, secondMilestone, point],
      GraphWindow.noon(
        startDate: DateTime.utc(2026, 12, 10),
        dayCount: 1,
        zone: const GraphZone(offsetMinutes: 60, zoneName: 'Europe/Paris'),
      ),
      const GraphFilters(),
      typeNames: <EventTypeId, String>{
        sleepType.id: sleepType.name,
        _milestoneType().id: _milestoneType().name,
        pointMilestoneType.id: pointMilestoneType.name,
      },
      typeKinds: <EventTypeId, EventTypeKind>{
        sleepType.id: sleepType.kind,
        _milestoneType().id: _milestoneType().kind,
        pointMilestoneType.id: pointMilestoneType.kind,
      },
      dayMilestoneTypes: <EventTypeId>{
        _milestoneType().id,
        pointMilestoneType.id,
      },
    );
    final geometry = GraphGeometry.build(
      model: model,
      size: const Size(640, 480),
    );
    final sleepSegment = geometry.segmentsFor(sleep.id).single;
    final band = sleepSegment.milestoneBandRect;
    expect(band, isNull);
    final milestoneBand = geometry.segmentsFor(firstMilestone.id).single.milestoneBandRect!;
    expect(sleepSegment.rect.width, greaterThan(milestoneBand.width * 0.9));
    final firstSegment = geometry.segmentsFor(firstMilestone.id).single;
    final secondSegment = geometry.segmentsFor(secondMilestone.id).single;
    expect(firstSegment.milestoneLane, 0);
    expect(secondSegment.milestoneLane, 1);
    final pointSegment = geometry.segmentsFor(point.id).single;
    expect(pointSegment.milestoneFlagRect, isNotNull);
    expect(pointSegment.milestoneStartY, isNull);
    final bandPoint = Offset(
      milestoneBand.left + 2,
      milestoneBand.bottom - 3,
    );
    final hits = geometry.hitTestAll(bandPoint);
    expect(
      hits,
      containsAll(<EventId>[firstMilestone.id, secondMilestone.id, point.id]),
    );
  });
}

EventType _recordType() => const EventType(
  id: EventTypeId('t-sleep'),
  name: 'Sleep',
  kind: EventTypeKind.interval,
);
