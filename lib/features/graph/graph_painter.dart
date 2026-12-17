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
    this.milestoneBandRect,
    this.milestoneStartY,
    this.milestoneEndY,
    this.milestoneLane = 0,
    this.milestoneFlagRect,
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

  /// Whole-day band and endpoint lines for a day-milestone mark. Null on
  /// ordinary events, so their geometry and rendering do not change.
  final Rect? milestoneBandRect;
  final double? milestoneStartY;
  final double? milestoneEndY;
  final int milestoneLane;
  final Rect? milestoneFlagRect;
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
        if (mark.isDayMilestone) continue;
        if (mark.lane + 1 > laneCount) {
          laneCount = mark.lane + 1;
        }
      }
      final milestoneLanes = <EventId, int>{};
      for (final mark in row.marks) {
        if (mark.isDayMilestone) {
          milestoneLanes.putIfAbsent(mark.eventId, () => milestoneLanes.length);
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
        // A day milestone occupies the whole date column as a band, while its
        // own start/end lines mark the recorded instant or interval inside it.
        final milestoneLane = mark.isDayMilestone
            ? milestoneLanes[mark.eventId] ?? 0
            : 0;
        final milestoneBand = mark.isDayMilestone
            ? Rect.fromLTRB(
                inner.left,
                plotRect.top,
                inner.right,
                plotRect.bottom,
              )
            : null;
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
          final flagRect = milestoneBand == null
              ? null
              : Rect.fromLTWH(
                  inner.left + 4,
                  (inner.bottom - 16 - milestoneLane * 14).clamp(
                    plotRect.top + 2,
                    inner.bottom - 14,
                  ),
                  (inner.width - 8).clamp(18.0, 28.0),
                  12,
                );
          final segment = GraphGeometrySegment(
            mark: mark,
            rect: rect,
            hitRect: hitRect,
            fillRects: <Rect>[rect],
            cutRects: const <Rect>[],
            milestoneBandRect: milestoneBand,
            milestoneLane: milestoneLane,
            milestoneFlagRect: flagRect,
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
          milestoneBandRect: milestoneBand,
          milestoneStartY: milestoneBand == null ? null : yStart,
          milestoneEndY: milestoneBand == null ? null : yEnd,
          milestoneLane: milestoneLane,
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
  /// de-duplicated. Ordinary marks keep their hit priority; a tap on the
  /// visible milestone band away from ordinary marks returns the milestone
  /// record (all milestones in a column when several share the band) so it
  /// selects or opens the chooser instead of starting an empty draft.
  List<EventId> hitTestAll(Offset point) {
    final ordinary = <({GraphGeometrySegment segment, double distance})>[];
    for (final segment in segments) {
      if (segment.mark.isDayMilestone || !segment.hitRect.contains(point)) {
        continue;
      }
      final center = segment.rect.center;
      final dx = point.dx - center.dx;
      final dy = point.dy - center.dy;
      ordinary.add((segment: segment, distance: dx * dx + dy * dy));
    }
    ordinary.sort((a, b) {
      final aPoint = a.segment.isPoint ? 0 : 1;
      final bPoint = b.segment.isPoint ? 0 : 1;
      if (aPoint != bPoint) {
        return aPoint.compareTo(bPoint);
      }
      return a.distance.compareTo(b.distance);
    });
    final ordinaryIds = <EventId>[];
    for (final entry in ordinary) {
      if (!ordinaryIds.contains(entry.segment.mark.eventId)) {
        ordinaryIds.add(entry.segment.mark.eventId);
      }
    }
    if (ordinaryIds.isNotEmpty) {
      return ordinaryIds;
    }
    final milestones = <({GraphGeometrySegment segment, EventId id})>[];
    for (final segment in segments) {
      if (!segment.mark.isDayMilestone) continue;
      final band = segment.milestoneBandRect;
      if (band == null || !band.contains(point)) continue;
      if (milestones.any((entry) => entry.id == segment.mark.eventId)) continue;
      milestones.add((segment: segment, id: segment.mark.eventId));
    }
    milestones.sort((a, b) {
      final aMark = a.segment.mark;
      final bMark = b.segment.mark;
      final byRow = aMark.rowIndex.compareTo(bMark.rowIndex);
      if (byRow != 0) return byRow;
      final byStart = aMark.segmentStartUtc.compareTo(bMark.segmentStartUtc);
      if (byStart != 0) return byStart;
      return a.id.value.compareTo(b.id.value);
    });
    return <EventId>[for (final entry in milestones) entry.id];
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

/// Colours derived from the active Material theme so the plot stays readable
/// in day paper and Night ink modes without a second hard-coded palette.
final class GraphPalette {
  const GraphPalette({
    required this.background,
    required this.text,
    required this.grid,
    required this.card,
    required this.cutFill,
    required this.sleepFill,
    required this.intervalFill,
    required this.lightFill,
    required this.accent,
    required this.error,
    required this.night,
  });

  factory GraphPalette.fromThemeData(ThemeData theme) {
    final scheme = theme.colorScheme;
    final night = theme.brightness == Brightness.dark;
    return GraphPalette(
      background: scheme.surface,
      text: scheme.onSurface,
      grid: scheme.onSurface.withValues(alpha: night ? 0.24 : 0.14),
      card: scheme.onSurface.withValues(alpha: night ? 0.08 : 0.04),
      cutFill: scheme.surface,
      sleepFill: night
          ? const Color(0xFF8B87E6)
          : CircalogColors.indigo,
      intervalFill: night
          ? const Color(0xFF9AA7FF)
          : const Color(0xFF5C6BC0),
      lightFill: night
          ? const Color(0xFFE6A84A)
          : CircalogColors.amber,
      accent: night ? const Color(0xFFE6A84A) : CircalogColors.amber,
      error: scheme.error,
      night: night,
    );
  }

  factory GraphPalette.fromContext(BuildContext context) =>
      GraphPalette.fromThemeData(Theme.of(context));

  final Color background;
  final Color text;
  final Color grid;
  final Color card;
  final Color cutFill;
  final Color sleepFill;
  final Color intervalFill;
  final Color lightFill;
  final Color accent;
  final Color error;
  final bool night;

  Color labelOn(Color fill) {
    return fill.computeLuminance() > 0.28 ? CircalogColors.ink : Colors.white;
  }
}

final class GraphAxisTick {
  const GraphAxisTick({
    required this.fraction,
    required this.label,
    required this.isBoundary,
    required this.repeated,
  });

  final double fraction;
  final String label;
  final bool isBoundary;
  final bool repeated;
}

/// Axis ticks and boundary labels from the row's actual duration and local
/// labels. A 23/25-hour DST row is scaled by its own duration, not a fixed 24.
List<GraphAxisTick> graphAxisTicks(GraphRow row) {
  final duration = row.durationHours;
  if (duration <= 0) {
    return const <GraphAxisTick>[];
  }
  return <GraphAxisTick>[
    for (final tick in row.labeledTicks)
      GraphAxisTick(
        fraction: (tick.positionHours / duration).clamp(0.0, 1.0),
        label: tick.label,
        isBoundary: tick.isBoundary,
        repeated: tick.repeated,
      ),
  ];
}

String? graphAnomalyLabel(GraphRow row) {
  if (row.skippedHours.isNotEmpty) {
    return '${row.skippedHours.first} skipped · ${row.zoneLabel}';
  }
  if (row.repeatedHours.isNotEmpty) {
    return '${row.repeatedHours.first} repeated · ${row.zoneLabel}';
  }
  return null;
}

/// Paints only from [geometry] and [palette]. The screen never computes a
/// second position and the hit tester never maintains another copy of the
/// rectangles.
class GraphPainter extends CustomPainter {
  const GraphPainter({required this.geometry, required this.palette});

  final GraphGeometry geometry;
  final GraphPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final model = geometry.model;
    final plot = geometry.plotRect;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = palette.background,
    );
    final gridPaint = Paint()
      ..color = palette.grid
      ..strokeWidth = 1;

    // Choose the selected row's axis when one is selected, otherwise the first
    // row. Ticks and boundary labels come from that row's local zone rules and
    // actual duration.
    GraphRow? axisRow = model.rows.isEmpty ? null : model.rows.first;
    final selectedId = geometry.selectedId;
    if (selectedId != null) {
      for (final segment in geometry.segments) {
        if (segment.mark.eventId == selectedId) {
          axisRow = model.rows[segment.mark.rowIndex];
          break;
        }
      }
    }
    if (axisRow != null) {
      for (final tick in graphAxisTicks(axisRow)) {
        final y = plot.top + tick.fraction * plot.height;
        canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
        _paintText(
          canvas,
          tick.label,
          Offset(4, (y - 7).clamp(0, size.height - 14)),
          fontSize: 11,
          color: palette.text,
          bold: tick.isBoundary,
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
      canvas.drawRect(rect, Paint()..color = palette.card);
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
        color: palette.text,
        bold: true,
      );
      final anomaly = graphAnomalyLabel(row);
      if (anomaly != null) {
        _paintText(
          canvas,
          anomaly,
          Offset(rect.left + 4, 20),
          fontSize: 9,
          color: row.skippedHours.isNotEmpty ? palette.error : palette.accent,
        );
      }
    }

    canvas.save();
    canvas.clipRect(plot);
    // Paint whole-day milestone bands and their start/end lines behind every
    // ordinary mark so normal interval and point interaction stays untouched.
    for (final segment in geometry.segments) {
      final mark = segment.mark;
      if (!mark.isDayMilestone) continue;
      final band = segment.milestoneBandRect;
      if (band == null) continue;
      final isSelected = mark.eventId == selectedId;
      final lane = segment.milestoneLane;
      if (lane == 0) {
        final alpha = isSelected || mark.highlighted
            ? 0.30
            : geometry.view.points
            ? 0.24
            : 0.16;
        canvas.drawRect(
          band,
          Paint()..color = palette.accent.withValues(alpha: alpha),
        );
      }
      final lineOffset = lane * 3.0;
      final linePaint = Paint()
        ..color = palette.accent
        ..strokeWidth = isSelected ? 3 : 2;
      final startY = segment.milestoneStartY;
      final endY = segment.milestoneEndY;
      if (startY != null) {
        final y = (startY + lineOffset).clamp(plot.top, plot.bottom);
        canvas.drawLine(Offset(band.left, y), Offset(band.right, y), linePaint);
      }
      if (endY != null && endY != startY) {
        final y = (endY + lineOffset).clamp(plot.top, plot.bottom);
        canvas.drawLine(Offset(band.left, y), Offset(band.right, y), linePaint);
      }
      final flag = segment.milestoneFlagRect;
      if (flag != null) {
        final path = Path()
          ..moveTo(flag.left, flag.top)
          ..lineTo(flag.right, flag.top)
          ..lineTo(flag.right - 4, flag.center.dy)
          ..lineTo(flag.right, flag.bottom)
          ..lineTo(flag.left, flag.bottom)
          ..close();
        canvas.drawPath(path, Paint()..color = palette.text);
        canvas.drawPath(
          path,
          Paint()
            ..color = palette.accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSelected ? 2.5 : 1.5,
        );
        _paintText(
          canvas,
          mark.label,
          Offset(flag.center.dx, flag.top + 1),
          fontSize: 9,
          color: palette.background,
          bold: true,
          center: true,
        );
      }
      if (isSelected) {
        canvas.drawRect(
          band.deflate(1),
          Paint()
            ..color = palette.accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
      if (geometry.view.labels && flag == null) {
        _paintText(
          canvas,
          mark.label,
          Offset(band.left + 4, band.top + 4 + lane * 12),
          fontSize: 10,
          color: palette.text,
          bold: true,
        );
      }
    }
    for (final segment in geometry.segments) {
      final mark = segment.mark;
      if (mark.isDayMilestone) continue;
      final isSelected = mark.eventId == selectedId;
      final baseColour = _markColour(mark, geometry.view, palette);
      final onFill = palette.labelOn(baseColour);
      if (segment.isPoint) {
        final fill = Paint()
          ..color = baseColour
          ..style = PaintingStyle.fill;
        final stroke = Paint()
          ..color = isSelected ? palette.accent : palette.text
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
            color: palette.text,
            bold: true,
          );
        }
      } else {
        if (segment.outlineRect != null) {
          final outline = Paint()
            ..color = baseColour.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5;
          canvas.drawRect(segment.outlineRect!, outline);
        }
        final fill = Paint()
          ..color = baseColour.withValues(
            alpha: geometry.view.points || mark.highlighted ? 0.96 : 0.78,
          )
          ..style = PaintingStyle.fill;
        for (final fillRect in segment.fillRects) {
          final radius = Radius.circular(fillRect.width >= 14 ? 4 : 2);
          canvas.drawRRect(RRect.fromRectAndRadius(fillRect, radius), fill);
        }
        // Known interruptions are explicit blanks in the active surface colour
        // (dark in Night), never a hard-coded light patch.
        for (final cut in segment.cutRects) {
          canvas.drawRect(cut, Paint()..color = palette.cutFill);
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
            ..color = palette.accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3;
          canvas.drawRect(segment.rect.inflate(1), highlight);
        }
        if (isSelected) {
          final selectedPaint = Paint()
            ..color = palette.accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3;
          canvas.drawRect(segment.rect.inflate(2), selectedPaint);
        }
        if (geometry.view.endpointMarkers) {
          final dot = Paint()..color = baseColour;
          canvas.drawCircle(
            Offset(segment.rect.center.dx, segment.rect.top),
            3,
            dot,
          );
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
            color: onFill,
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
            color: onFill,
            center: true,
          );
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant GraphPainter oldDelegate) {
    return !identical(oldDelegate.geometry, geometry) ||
        !identical(oldDelegate.palette, palette) ||
        oldDelegate.palette.night != palette.night;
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

Color _markColour(GraphMark mark, GraphView view, GraphPalette palette) {
  switch (view.colour) {
    case 'amber':
      return palette.lightFill;
    case 'teal':
      return palette.night
          ? const Color(0xFF6FC7C0)
          : const Color(0xFF2F6F6A);
    case 'ink':
      return palette.night ? palette.text : CircalogColors.ink;
    default:
      return mark.isSleep
          ? palette.sleepFill
          : mark.typeId.value == 't-light-therapy'
          ? palette.lightFill
          : palette.intervalFill;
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
