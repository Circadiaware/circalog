import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';

/// One precomputed segment of a mark. The painter reads only these rectangles
/// and the hit tester reads the same objects, so what is drawn is exactly what
/// can be selected.
final class GraphGeometrySegment {
  const GraphGeometrySegment({
    required this.mark,
    required this.rect,
    required this.hitRect,
    required this.fillRects,
    required this.cutRects,
    this.outlineRect,
    required this.labelAnchor,
    required this.isPoint,
    required this.isSleep,
  });

  final GraphMark mark;
  final Rect rect;

  /// The touch target. It is never smaller than the painted mark; dense point
  /// marks may share a hit area so the chooser can offer both records.
  final Rect hitRect;
  final List<Rect> fillRects;
  final List<Rect> cutRects;
  final Rect? outlineRect;
  final Offset labelAnchor;
  final bool isPoint;
  final bool isSleep;
}

/// The single source of truth for drawing and hit testing. Every rectangle is
/// computed once from the UTC model, the viewport size, the zoom, the pan and
/// the saved personal view.
final class GraphGeometry {
  GraphGeometry._({
    required this.model,
    required this.size,
    required this.plotRect,
    required this.zoom,
    required this.pan,
    required this.view,
    required this.selectedId,
    required this.columnRects,
    required this.segments,
    required this.rects,
  });

  static GraphGeometry build({
    required GraphModel model,
    required Size size,
    double zoom = 1,
    double pan = 0,
    GraphView view = const GraphView(),
    EventId? selectedId,
  }) {
    const leftGutter = 64.0;
    const topAxis = 32.0;
    const rightPad = 8.0;
    const bottomPad = 8.0;
    final width = size.width.isFinite && size.width > 0 ? size.width : 320.0;
    final height = size.height.isFinite && size.height > 0 ? size.height : 240.0;
    final plotRect = Rect.fromLTRB(
      leftGutter,
      topAxis,
      (width - rightPad).clamp(leftGutter + 1, width),
      (height - bottomPad).clamp(topAxis + 1, height),
    );
    final rowCount = model.rows.isEmpty ? 1 : model.rows.length;
    final baseColumnWidth = plotRect.width / rowCount;
    final safeZoom = zoom < 1 ? 1.0 : zoom;
    final columnWidth = baseColumnWidth * safeZoom;
    final contentWidth = columnWidth * rowCount;
    final maxScroll = contentWidth - plotRect.width;
    final clampedPan = pan.clamp(0.0, 1.0);
    final scrollOffset = maxScroll <= 0 ? 0.0 : maxScroll * clampedPan;

    final columnRects = <Rect>[];
    final segments = <GraphGeometrySegment>[];
    final rects = <EventId, Rect>{};
    final rectsById = <EventId, List<Rect>>{};

    for (final row in model.rows) {
      final left = plotRect.left + row.index * columnWidth - scrollOffset;
      final columnRect = Rect.fromLTWH(
        left,
        plotRect.top,
        columnWidth,
        plotRect.height,
      );
      columnRects.add(columnRect);
      final inner = Rect.fromLTWH(
        columnRect.left + 2,
        columnRect.top,
        (columnRect.width - 4).clamp(1.0, columnRect.width),
        columnRect.height,
      );
      final intervals = <GraphMark>[
        for (final mark in row.marks)
          if (mark.kind == GraphMarkKind.interval) mark,
      ];
      var laneCount = 1;
      for (final mark in intervals) {
        if (mark.lane + 1 > laneCount) {
          laneCount = mark.lane + 1;
        }
      }
      final laneWidth = inner.width / laneCount;
      final rowDurationMs = row.endUtc.difference(row.startUtc).inMilliseconds;
      double yFor(DateTime utc) {
        if (rowDurationMs <= 0) {
          return plotRect.top;
        }
        final elapsed = utc.difference(row.startUtc).inMilliseconds;
        final fraction = (elapsed / rowDurationMs).clamp(0.0, 1.0);
        return plotRect.top + fraction * plotRect.height;
      }

      for (final mark in row.marks) {
        if (mark.kind == GraphMarkKind.point) {
          final centerY = yFor(mark.segmentStartUtc);
          final center = Offset(inner.center.dx, centerY);
          final pointSize = view.points ? 20.0 : 10.0;
          final rect = Rect.fromCenter(
            center: center,
            width: pointSize,
            height: pointSize,
          );
          final hitRect = Rect.fromCenter(
            center: center,
            width: 32,
            height: 32,
          );
          final segment = GraphGeometrySegment(
            mark: mark,
            rect: rect,
            hitRect: hitRect,
            fillRects: <Rect>[rect],
            cutRects: const <Rect>[],
            labelAnchor: Offset(rect.center.dx, rect.top - 2),
            isPoint: true,
            isSleep: false,
          );
          segments.add(segment);
          rectsById.putIfAbsent(mark.eventId, () => <Rect>[]).add(rect);
          rects.putIfAbsent(mark.eventId, () => rect);
          continue;
        }
        final yStart = yFor(mark.segmentStartUtc);
        final yEnd = yFor(mark.segmentEndUtc);
        final top = yStart < yEnd ? yStart : yEnd;
        final bottom = yStart < yEnd ? yEnd : yStart;
        final left = inner.left + mark.lane * laneWidth + 2;
        final right = inner.left + (mark.lane + 1) * laneWidth - 2;
        final clampedLeft = left.clamp(inner.left, inner.right);
        final clampedRight = right.clamp(clampedLeft, inner.right);
        final rect = Rect.fromLTRB(
          clampedLeft,
          top,
          clampedRight < clampedLeft + 1 ? clampedLeft + 1 : clampedRight,
          bottom < top + 2 ? top + 2 : bottom,
        );
        final fillRects = <Rect>[
          for (final span in mark.visibleFillSpans)
            Rect.fromLTRB(
              rect.left,
              yFor(span.start),
              rect.right,
              yFor(span.end).clamp(yFor(span.start) + 2, double.infinity),
            ),
        ];
        Rect? outlineRect;
        if (mark.inBedStartUtc != null && mark.inBedEndUtc != null) {
          final oyStart = yFor(mark.inBedStartUtc!);
          final oyEnd = yFor(mark.inBedEndUtc!);
          outlineRect = Rect.fromLTRB(
            rect.left - 2,
            oyStart < oyEnd ? oyStart : oyEnd,
            rect.right + 2,
            (oyStart < oyEnd ? oyEnd : oyStart) <
                    (oyStart < oyEnd ? oyStart : oyEnd) + 2
                ? (oyStart < oyEnd ? oyStart : oyEnd) + 2
                : (oyStart < oyEnd ? oyEnd : oyStart),
          );
        }
        final segment = GraphGeometrySegment(
          mark: mark,
          rect: rect,
          hitRect: rect,
          fillRects: fillRects,
          cutRects: <Rect>[
            for (final cut in mark.cuts)
              Rect.fromLTRB(
                rect.left,
                yFor(cut.startUtc),
                rect.right,
                yFor(cut.endUtc),
              ),
          ],
          outlineRect: outlineRect,
          labelAnchor: Offset(rect.center.dx, rect.top + 10),
          isPoint: false,
          isSleep: mark.isSleep,
        );
        segments.add(segment);
        rectsById.putIfAbsent(mark.eventId, () => <Rect>[]).add(rect);
        rects.putIfAbsent(mark.eventId, () => rect);
      }
    }

    return GraphGeometry._(
      model: model,
      size: Size(width, height),
      plotRect: plotRect,
      zoom: safeZoom,
      pan: clampedPan,
      view: view,
      selectedId: selectedId,
      columnRects: List<Rect>.unmodifiable(columnRects),
      segments: List<GraphGeometrySegment>.unmodifiable(segments),
      rects: Map<EventId, Rect>.unmodifiable(rects),
    );
  }

  final GraphModel model;
  final Size size;
  final Rect plotRect;
  final double zoom;
  final double pan;
  final GraphView view;
  final EventId? selectedId;
  final List<Rect> columnRects;
  final List<GraphGeometrySegment> segments;

  /// One representative rectangle per event ID, for the first segment. Use
  /// [rectsFor] when a record crosses a day boundary and has two segments.
  final Map<EventId, Rect> rects;

  /// Every painted rectangle belonging to an event, keyed by EventId.
  Map<EventId, List<Rect>> get rectsByEvent {
    final result = <EventId, List<Rect>>{};
    for (final segment in segments) {
      result
          .putIfAbsent(segment.mark.eventId, () => <Rect>[])
          .add(segment.rect);
    }
    return result;
  }

  List<Rect> rectsFor(EventId eventId) =>
      rectsByEvent[eventId] ?? const <Rect>[];

  List<GraphGeometrySegment> segmentsFor(EventId eventId) => <
    GraphGeometrySegment
  >[
    for (final segment in segments)
      if (segment.mark.eventId == eventId) segment,
  ];

  /// Every event ID whose painted shape contains [point], front-most first and
  /// de-duplicated. A split event returns one ID even at the day boundary.
  List<EventId> hitTestAll(Offset point) {
    final ordered = <({GraphGeometrySegment segment, double distance})>[];
    for (final segment in segments) {
      if (!segment.hitRect.contains(point)) {
        continue;
      }
      final center = segment.rect.center;
      final dx = point.dx - center.dx;
      final dy = point.dy - center.dy;
      ordered.add((segment: segment, distance: dx * dx + dy * dy));
    }
    ordered.sort((a, b) {
      // Points are preferred over large interval bodies when both overlap.
      final aPoint = a.segment.isPoint ? 0 : 1;
      final bPoint = b.segment.isPoint ? 0 : 1;
      if (aPoint != bPoint) {
        return aPoint.compareTo(bPoint);
      }
      return a.distance.compareTo(b.distance);
    });
    final ids = <EventId>[];
    for (final entry in ordered) {
      if (!ids.contains(entry.segment.mark.eventId)) {
        ids.add(entry.segment.mark.eventId);
      }
    }
    return ids;
  }

  EventId? hitTest(Offset point) {
    final hits = hitTestAll(point);
    return hits.isEmpty ? null : hits.first;
  }

  /// The date column and selected hour for a tap on empty plot space, or null
  /// outside the plot or on a column that is scrolled out of view.
  ({int rowIndex, int hour, int minute})? emptySlotAt(Offset point) {
    if (!plotRect.contains(point)) {
      return null;
    }
    for (var index = 0; index < columnRects.length; index++) {
      final rect = columnRects[index];
      if (point.dx >= rect.left && point.dx <= rect.right) {
        final fraction = ((point.dy - plotRect.top) / plotRect.height).clamp(
          0.0,
          0.9999,
        );
        final row = model.rows[index];
        final rowMillis = row.endUtc.difference(row.startUtc).inMilliseconds;
        final elapsed = (rowMillis * fraction).round();
        final utc = row.startUtc.add(Duration(milliseconds: elapsed));
        final local = model.window.zone.localAt(utc);
        return (
          rowIndex: index,
          hour: local.hour.clamp(0, 23),
          minute: local.minute,
        );
      }
    }
    return null;
  }
}

/// Paints only from [geometry]. The screen never computes a second position and
/// the hit tester never maintains another copy of the rectangles.
class GraphPainter extends CustomPainter {
  const GraphPainter({required this.geometry});

  final GraphGeometry geometry;

  @override
  void paint(Canvas canvas, Size size) {
    final model = geometry.model;
    final plot = geometry.plotRect;
    final scheme = ThemeData(
      brightness: Brightness.light,
    ).colorScheme;
    final textColor = CircalogColors.ink;
    final gridPaint = Paint()
      ..color = textColor.withValues(alpha: 0.12)
      ..strokeWidth = 1;

    // Time grid and left axis labels from the first row's zone.
    final firstRow = model.rows.isEmpty ? null : model.rows.first;
    if (firstRow != null) {
      for (var hour = 0; hour <= 24; hour += 3) {
        final y = plot.top + (hour / 24) * plot.height;
        canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
        final localHour = hour == 24
            ? firstRow.hourTicks.isEmpty
                ? '00:00'
                : firstRow.hourTicks.first.label
            : firstRow.hourTicks.length > hour
            ? firstRow.hourTicks[hour].label
            : '${hour.toString().padLeft(2, '0')}:00';
        _paintText(
          canvas,
          hour == 24 ? '24:00' : localHour,
          Offset(4, y - 7),
          fontSize: 11,
          color: textColor,
        );
      }
    }

    // Date headers and column cards.
    for (var index = 0; index < model.rows.length; index++) {
      final row = model.rows[index];
      final rect = geometry.columnRects[index];
      final visible = rect.right > plot.left && rect.left < plot.right;
      if (!visible) {
        continue;
      }
      final columnPaint = Paint()
        ..color = CircalogColors.paper == scheme.surface
            ? textColor.withValues(alpha: 0.03)
            : Colors.white.withValues(alpha: 0.03);
      canvas.drawRect(rect, columnPaint);
      canvas.drawLine(
        Offset(rect.left, plot.top),
        Offset(rect.left, plot.bottom),
        gridPaint,
      );
      _paintText(
        canvas,
        row.label,
        Offset(rect.left + 4, 8),
        fontSize: 12,
        color: textColor,
        bold: true,
      );
      if (row.skippedHours.isNotEmpty) {
        _paintText(
          canvas,
          '${row.skippedHours.first} skipped',
          Offset(rect.left + 4, 20),
          fontSize: 9,
          color: scheme.error,
        );
      } else if (row.repeatedHours.isNotEmpty) {
        _paintText(
          canvas,
          '${row.repeatedHours.first} repeated',
          Offset(rect.left + 4, 20),
          fontSize: 9,
          color: CircalogColors.amber,
        );
      }
    }

    canvas.save();
    canvas.clipRect(plot);
    final selected = geometry.selectedId;
    for (final segment in geometry.segments) {
      final mark = segment.mark;
      final isSelected = mark.eventId == selected;
      final baseColour = _markColour(mark, geometry.view);
      if (segment.isPoint) {
        final fill = Paint()
          ..color = baseColour
          ..style = PaintingStyle.fill;
        final stroke = Paint()
          ..color = isSelected ? CircalogColors.amber : CircalogColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 3 : 1.5;
        canvas.drawRect(segment.rect, fill);
        canvas.drawRect(segment.rect, stroke);
        if (geometry.view.labels) {
          _paintText(
            canvas,
            mark.label,
            Offset(segment.rect.right + 2, segment.rect.top - 2),
            fontSize: 10,
            color: textColor,
            bold: true,
          );
        }
      } else {
        if (segment.outlineRect != null) {
          final outline = Paint()
            ..color = baseColour.withValues(alpha: 0.8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5;
          canvas.drawRect(segment.outlineRect!, outline);
        }
        final fill = Paint()
          ..color = baseColour.withValues(
            alpha: geometry.view.points || mark.highlighted ? 0.92 : 0.72,
          )
          ..style = PaintingStyle.fill;
        for (final fillRect in segment.fillRects) {
          final radius = Radius.circular(fillRect.width >= 14 ? 4 : 2);
          canvas.drawRRect(RRect.fromRectAndRadius(fillRect, radius), fill);
        }
        // Known interruptions are explicit blanks, outlined with words later in
        // the List; they are never bridged by the fill.
        for (final cut in segment.cutRects) {
          final cutPaint = Paint()
            ..color = ThemeData(brightness: Brightness.light)
                .colorScheme
                .surface
            ..style = PaintingStyle.fill;
          canvas.drawRect(cut, cutPaint);
          canvas.drawLine(
            Offset(cut.left, cut.center.dy),
            Offset(cut.right, cut.center.dy),
            gridPaint,
          );
        }
        if (mark.open) {
          final open = Paint()
            ..color = baseColour
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2;
          final y = segment.rect.bottom - 1;
          canvas.drawLine(
            Offset(segment.rect.left, y),
            Offset(segment.rect.right, y),
            open,
          );
        }
        if (mark.highlighted) {
          final highlight = Paint()
            ..color = CircalogColors.amber
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3;
          canvas.drawRect(segment.rect.inflate(1), highlight);
        }
        if (isSelected) {
          final selectedPaint = Paint()
            ..color = CircalogColors.amber
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3;
          canvas.drawRect(segment.rect.inflate(2), selectedPaint);
        }
        if (geometry.view.endpointMarkers) {
          final dot = Paint()..color = baseColour;
          canvas.drawCircle(Offset(segment.rect.center.dx, segment.rect.top), 3, dot);
          canvas.drawCircle(
            Offset(segment.rect.center.dx, segment.rect.bottom),
            3,
            dot,
          );
        }
        if (geometry.view.labels && segment.rect.width >= 14) {
          _paintText(
            canvas,
            mark.label,
            SegmentLabel(segment).anchor,
            fontSize: 10,
            color: Colors.white,
            bold: true,
            center: true,
          );
        }
        if (geometry.view.durations && segment.rect.height >= 28) {
          _paintText(
            canvas,
            _compactDuration(mark),
            Offset(segment.rect.center.dx, segment.rect.bottom - 12),
            fontSize: 9,
            color: Colors.white,
            center: true,
          );
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant GraphPainter oldDelegate) {
    return !identical(oldDelegate.geometry, geometry);
  }
}

/// Avoids recalculating the label anchor in the painter.
extension type SegmentLabel(GraphGeometrySegment segment) {
  Offset get anchor => Offset(segment.rect.center.dx, segment.rect.top + 2);
}

String _compactDuration(GraphMark mark) {
  final duration = mark.segmentEndUtc.difference(mark.segmentStartUtc);
  final minutes = duration.inMinutes;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '${hours}h' : '${hours}h${rest.toString().padLeft(2, '0')}';
}

Color _markColour(GraphMark mark, GraphView view) {
  switch (view.colour) {
    case 'amber':
      return CircalogColors.amber;
    case 'teal':
      return const Color(0xFF2F6F6A);
    case 'ink':
      return CircalogColors.ink;
    default:
      return mark.isSleep
          ? CircalogColors.indigo
          : mark.typeId.value == 't-light-therapy'
          ? CircalogColors.amber
          : const Color(0xFF5C6BC0);
  }
}

void _paintText(
  Canvas canvas,
  String text,
  Offset offset, {
  required double fontSize,
  required Color color,
  bool bold = false,
  bool center = false,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  var dx = offset.dx;
  if (center) {
    dx -= painter.width / 2;
  }
  painter.paint(canvas, Offset(dx, offset.dy));
}
