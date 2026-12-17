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

    final palette = GraphPalette.fromThemeData(ThemeData.light());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    GraphPainter(geometry: geometry, palette: palette).paint(
      canvas,
      const Size(640, 480),
    );
    recorder.endRecording().dispose();
  });
}
