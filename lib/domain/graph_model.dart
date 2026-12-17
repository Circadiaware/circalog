import 'event.dart';
import 'event_type.dart';
import 'ids.dart';
import 'instant.dart';
import 'interruption.dart';
import 'stage.dart';

/// One explicit offset change in the graph's named zone. The application has no
/// time-zone database dependency, so transitions are supplied explicitly by
/// the caller (or by the test fixture) and the model never guesses an offset.
final class ZoneTransition {
  const ZoneTransition({
    required this.utc,
    required this.offsetMinutesAfter,
  });

  final DateTime utc;
  final int offsetMinutesAfter;
}

/// The local zone used for row boundaries, axis labels and occurrence checks.
final class GraphZone {
  const GraphZone({
    required this.offsetMinutes,
    this.zoneName,
    this.transitions = const <ZoneTransition>[],
  });

  /// Offset before the first transition, or the fixed offset when none exist.
  final int offsetMinutes;
  final String? zoneName;
  final List<ZoneTransition> transitions;

  /// A short, human-readable zone label shown beside the plot. A named zone is
  /// used verbatim; otherwise the numeric offset is written as UTC+HH:MM.
  String get label {
    final name = zoneName;
    if (name != null && name.trim().isNotEmpty) {
      return name.trim();
    }
    final sign = offsetMinutes < 0 ? '-' : '+';
    final absolute = offsetMinutes.abs();
    final hours = (absolute ~/ 60).toString().padLeft(2, '0');
    final minutes = (absolute % 60).toString().padLeft(2, '0');
    return 'UTC$sign$hours:$minutes';
  }

  int offsetAt(DateTime utc) {
    final timestamp = utc.toUtc();
    var offset = offsetMinutes;
    final sorted = transitions.toList()
      ..sort((a, b) => a.utc.compareTo(b.utc));
    for (final transition in sorted) {
      if (!timestamp.isBefore(transition.utc.toUtc())) {
        offset = transition.offsetMinutesAfter;
      }
    }
    return offset;
  }

  /// The local wall-clock reading at [utc] as a UTC-tagged DateTime whose
  /// fields are the local year, month, day, hour and minute.
  DateTime localAt(DateTime utc) {
    return utc.toUtc().add(Duration(minutes: offsetAt(utc)));
  }

  /// Every UTC occurrence of [wallClock] in this zone, oldest first. A fixed
  /// offset returns one, a repeated local time returns two, and a skipped local
  /// time returns none.
  List<LocalOccurrence> occurrencesOf(DateTime wallClock) {
    final wallAsUtc = DateTime.utc(
      wallClock.year,
      wallClock.month,
      wallClock.day,
      wallClock.hour,
      wallClock.minute,
      wallClock.second,
      wallClock.millisecond,
      wallClock.microsecond,
    );
    final candidateOffsets = <int>{offsetMinutes};
    for (final transition in transitions) {
      candidateOffsets.add(transition.offsetMinutesAfter);
    }
    final occurrences = <LocalOccurrence>[];
    final seen = <DateTime>{};
    final sortedOffsets = candidateOffsets.toList()..sort();
    for (final offset in sortedOffsets) {
      final utc = wallAsUtc.subtract(Duration(minutes: offset));
      if (offsetAt(utc) != offset) {
        continue;
      }
      if (seen.add(utc)) {
        occurrences.add(LocalOccurrence(utc: utc, offsetMinutes: offset));
      }
    }
    occurrences.sort((a, b) => a.utc.compareTo(b.utc));
    return occurrences;
  }
}

/// Derives the platform's real local-zone transitions from Dart's local
/// [DateTime] conversions. No IANA name is invented: the zone label uses the
/// numeric offset unless a caller injects a named zone (for tests or import).
GraphZone platformLocalZone({DateTime? aroundUtc}) {
  final reference = (aroundUtc ?? DateTime.now().toUtc()).toUtc();
  final start = reference.subtract(const Duration(days: 400));
  final end = reference.add(const Duration(days: 400));
  final initialOffset = start.toLocal().timeZoneOffset.inMinutes;
  final transitions = <ZoneTransition>[];
  const step = Duration(hours: 6);
  var previousTime = start;
  var previousOffset = initialOffset;
  var cursor = start.add(step);
  while (!cursor.isAfter(end)) {
    final offset = cursor.toLocal().timeZoneOffset.inMinutes;
    if (offset != previousOffset) {
      var low = previousTime;
      var high = cursor;
      while (high.difference(low) > const Duration(milliseconds: 1)) {
        final midMs =
            low.millisecondsSinceEpoch +
            (high.millisecondsSinceEpoch - low.millisecondsSinceEpoch) ~/ 2;
        final mid = DateTime.fromMillisecondsSinceEpoch(midMs, isUtc: true);
        if (mid.toLocal().timeZoneOffset.inMinutes == previousOffset) {
          low = mid;
        } else {
          high = mid;
        }
      }
      final after = high.toLocal().timeZoneOffset.inMinutes;
      if (after != previousOffset) {
        transitions.add(
          ZoneTransition(utc: high, offsetMinutesAfter: after),
        );
        previousOffset = after;
      }
    }
    previousTime = cursor;
    cursor = cursor.add(step);
  }
  return GraphZone(
    offsetMinutes: initialOffset,
    transitions: List<ZoneTransition>.unmodifiable(transitions),
  );
}

final class LocalOccurrence {
  const LocalOccurrence({required this.utc, required this.offsetMinutes});

  final DateTime utc;
  final int offsetMinutes;
}

/// The result of resolving a local wall-clock reading in a graph zone. An
/// ambiguous repeated time deliberately yields no instant until the person
/// chooses an occurrence.
final class LocalTimeResolution {
  const LocalTimeResolution({
    required this.wallClock,
    required this.zone,
    required this.occurrences,
  });

  final DateTime wallClock;
  final GraphZone zone;
  final List<LocalOccurrence> occurrences;

  bool get ambiguous => occurrences.length > 1;
  bool get nonexistent => occurrences.isEmpty;
  bool get unique => occurrences.length == 1;

  Instant? resolve({int? occurrence}) {
    if (nonexistent) {
      return null;
    }
    if (ambiguous && occurrence == null) {
      return null;
    }
    final index = ambiguous ? occurrence! : 0;
    if (index < 0 || index >= occurrences.length) {
      return null;
    }
    final chosen = occurrences[index];
    return Instant(
      utc: chosen.utc,
      offsetMinutes: chosen.offsetMinutes,
      zoneName: zone.zoneName,
    );
  }
}

LocalTimeResolution resolveLocalWallClock(DateTime wallClock, GraphZone zone) {
  return LocalTimeResolution(
    wallClock: wallClock,
    zone: zone,
    occurrences: zone.occurrencesOf(wallClock),
  );
}

enum GraphWindowMode { noon, midnight, custom }

/// A range of dated graph rows. The default is noon to noon: a row labelled
/// 11 December covers 11 December 12:00 through 12 December 12:00 local time.
final class GraphWindow {
  const GraphWindow({
    required this.startDate,
    required this.dayCount,
    required this.zone,
    required this.mode,
    required this.boundaryHour,
    required this.boundaryMinute,
  });

  factory GraphWindow.noon({
    required DateTime startDate,
    int dayCount = 7,
    GraphZone zone = const GraphZone(offsetMinutes: 0),
  }) {
    return GraphWindow(
      startDate: _dateOnly(startDate),
      dayCount: dayCount,
      zone: zone,
      mode: GraphWindowMode.noon,
      boundaryHour: 12,
      boundaryMinute: 0,
    );
  }

  factory GraphWindow.midnight({
    required DateTime startDate,
    int dayCount = 7,
    GraphZone zone = const GraphZone(offsetMinutes: 0),
  }) {
    return GraphWindow(
      startDate: _dateOnly(startDate),
      dayCount: dayCount,
      zone: zone,
      mode: GraphWindowMode.midnight,
      boundaryHour: 0,
      boundaryMinute: 0,
    );
  }

  factory GraphWindow.custom({
    required DateTime startDate,
    required int boundaryHour,
    int boundaryMinute = 0,
    int dayCount = 7,
    GraphZone zone = const GraphZone(offsetMinutes: 0),
  }) {
    if (boundaryHour < 0 || boundaryHour > 23) {
      throw RangeError.range(boundaryHour, 0, 23, 'boundaryHour');
    }
    if (boundaryMinute < 0 || boundaryMinute > 59) {
      throw RangeError.range(boundaryMinute, 0, 59, 'boundaryMinute');
    }
    return GraphWindow(
      startDate: _dateOnly(startDate),
      dayCount: dayCount,
      zone: zone,
      mode: GraphWindowMode.custom,
      boundaryHour: boundaryHour,
      boundaryMinute: boundaryMinute,
    );
  }

  final DateTime startDate;
  final int dayCount;
  final GraphZone zone;
  final GraphWindowMode mode;
  final int boundaryHour;
  final int boundaryMinute;

  DateTime dateAt(int rowIndex) {
    return DateTime.utc(
      startDate.year,
      startDate.month,
      startDate.day + rowIndex,
    );
  }

  /// The local boundary reading for one row, resolved in the graph zone. If a
  /// boundary falls in a skipped hour, the first offset after the gap is used
  /// so rows remain contiguous instead of shifting the date label.
  DateTime rowStartUtc(int rowIndex) {
    final date = dateAt(rowIndex);
    final wall = DateTime.utc(
      date.year,
      date.month,
      date.day,
      boundaryHour,
      boundaryMinute,
    );
    final occurrences = zone.occurrencesOf(wall);
    if (occurrences.isNotEmpty) {
      return occurrences.first.utc;
    }
    final offset = zone.offsetAt(wall.subtract(const Duration(hours: 2)));
    return wall.subtract(Duration(minutes: offset));
  }

  DateTime rowEndUtc(int rowIndex) => rowStartUtc(rowIndex + 1);

  DateTime get rangeStartUtc => rowStartUtc(0);
  DateTime get rangeEndUtc => rowStartUtc(dayCount);

  GraphWindow copyWith({
    DateTime? startDate,
    int? dayCount,
    GraphZone? zone,
    GraphWindowMode? mode,
    int? boundaryHour,
    int? boundaryMinute,
  }) {
    return GraphWindow(
      startDate: startDate == null ? this.startDate : _dateOnly(startDate),
      dayCount: dayCount ?? this.dayCount,
      zone: zone ?? this.zone,
      mode: mode ?? this.mode,
      boundaryHour: boundaryHour ?? this.boundaryHour,
      boundaryMinute: boundaryMinute ?? this.boundaryMinute,
    );
  }
}

DateTime _dateOnly(DateTime value) {
  return DateTime.utc(value.year, value.month, value.day);
}

/// Filters shared by the graph plot and its List. An empty type set includes
/// every type. Highlight tags add visual emphasis without hiding other records.
final class GraphFilters {
  const GraphFilters({
    this.typeIds = const <EventTypeId>{},
    this.tagNames = const <String>{},
    this.answers = const <QuestionId, String>{},
    this.highlightTags = const <String>{},
  });

  final Set<EventTypeId> typeIds;
  final Set<String> tagNames;
  final Map<QuestionId, String> answers;
  final Set<String> highlightTags;

  bool get isActive =>
      typeIds.isNotEmpty ||
      tagNames.isNotEmpty ||
      answers.isNotEmpty ||
      highlightTags.isNotEmpty;

  bool get filtersRecords =>
      typeIds.isNotEmpty || tagNames.isNotEmpty || answers.isNotEmpty;

  GraphFilters copyWith({
    Set<EventTypeId>? typeIds,
    Set<String>? tagNames,
    Map<QuestionId, String>? answers,
    Set<String>? highlightTags,
  }) {
    return GraphFilters(
      typeIds: typeIds ?? this.typeIds,
      tagNames: tagNames ?? this.tagNames,
      answers: answers ?? this.answers,
      highlightTags: highlightTags ?? this.highlightTags,
    );
  }

  bool matches(
    EventRecord event, {
    Set<String> tags = const <String>{},
    Map<QuestionId, String> answerValues = const <QuestionId, String>{},
  }) {
    if (typeIds.isNotEmpty && !typeIds.contains(event.typeId)) {
      return false;
    }
    if (tagNames.isNotEmpty) {
      final normalized = tags.map((tag) => tag.trim().toLowerCase()).toSet();
      for (final requiredTag in tagNames) {
        if (!normalized.contains(requiredTag.trim().toLowerCase())) {
          return false;
        }
      }
    }
    for (final entry in answers.entries) {
      final actual = answerValues[entry.key]?.trim().toLowerCase();
      final wanted = entry.value.trim().toLowerCase();
      if (actual == null || actual != wanted) {
        return false;
      }
    }
    return true;
  }

  bool highlights(Set<String> tags) {
    if (highlightTags.isEmpty) {
      return false;
    }
    final normalized = tags.map((tag) => tag.trim().toLowerCase()).toSet();
    for (final tag in highlightTags) {
      if (normalized.contains(tag.trim().toLowerCase())) {
        return true;
      }
    }
    return false;
  }
}

enum GraphMarkKind { interval, point }

final class GraphCut {
  const GraphCut({
    required this.startUtc,
    required this.endUtc,
    required this.label,
  });

  final DateTime startUtc;
  final DateTime endUtc;
  final String label;
}

/// One event's drawn mark in one graph row. The original event endpoints stay
/// on [start] and [end] (null end means open); the clipped segment fields are
/// geometry only and never replace the stored record.
final class GraphMark {
  const GraphMark({
    required this.eventId,
    required this.typeId,
    required this.kind,
    required this.start,
    required this.end,
    required this.segmentStartUtc,
    required this.segmentEndUtc,
    required this.lane,
    required this.label,
    required this.open,
    required this.rowIndex,
    this.cuts = const <GraphCut>[],
    this.uncertainGapMinutes = 0,
    this.highlighted = false,
    this.isSleep = false,
    this.isDayMilestone = false,
    this.inBedStartUtc,
    this.inBedEndUtc,
  });

  final EventId eventId;
  final EventTypeId typeId;
  final GraphMarkKind kind;
  final Instant start;
  final Instant? end;
  final DateTime segmentStartUtc;
  final DateTime segmentEndUtc;
  final int lane;
  final String label;
  final bool open;
  final int rowIndex;
  final List<GraphCut> cuts;
  final int uncertainGapMinutes;
  final bool highlighted;
  final bool isSleep;

  /// True for an event whose type is configured as a day milestone. The mark
  /// keeps its event identity and hit target but is painted as a whole-day
  /// band with start and end lines instead of an ordinary duration block.
  final bool isDayMilestone;

  /// Optional outline for time in bed. It is only set when explicit stages
  /// describe both the bed span and a sleep fill; no onset is ever inferred.
  final DateTime? inBedStartUtc;
  final DateTime? inBedEndUtc;

  /// The fill (or point) minus known dated cuts. Unknown placements are never
  /// subtracted from the drawn geometry; they remain a labelled uncertainty.
  List<GraphSpan> get visibleFillSpans {
    if (kind == GraphMarkKind.point) {
      return <GraphSpan>[
        GraphSpan(start: segmentStartUtc, end: segmentEndUtc),
      ];
    }
    final sorted = cuts.toList()
      ..sort((a, b) => a.startUtc.compareTo(b.startUtc));
    final spans = <GraphSpan>[];
    var cursor = segmentStartUtc;
    for (final cut in sorted) {
      final cutStart = cut.startUtc.isBefore(cursor) ? cursor : cut.startUtc;
      final cutEnd = cut.endUtc.isAfter(segmentEndUtc)
          ? segmentEndUtc
          : cut.endUtc;
      if (!cutEnd.isAfter(cutStart)) {
        continue;
      }
      if (cutStart.isAfter(cursor)) {
        spans.add(GraphSpan(start: cursor, end: cutStart));
      }
      if (cutEnd.isAfter(cursor)) {
        cursor = cutEnd;
      }
    }
    if (cursor.isBefore(segmentEndUtc)) {
      spans.add(GraphSpan(start: cursor, end: segmentEndUtc));
    }
    return spans;
  }
}

final class GraphSpan {
  const GraphSpan({required this.start, required this.end});

  final DateTime start;
  final DateTime end;

  Duration get duration => end.difference(start);
}

final class GraphHourTick {
  const GraphHourTick({
    required this.positionHours,
    required this.utc,
    required this.label,
    required this.repeated,
    required this.isBoundary,
    required this.showLabel,
  });

  /// Elapsed hours from the row start; divide by [GraphRow.durationHours] for
  /// the vertical fraction. This stays truthful for 23- and 25-hour DST rows.
  final double positionHours;
  final DateTime utc;
  final String label;
  final bool repeated;
  final bool isBoundary;

  /// Boundary labels and aligned local labels are painted; the full hourly
  /// tick list still drives hit-testing, anomaly checks and tests.
  final bool showLabel;
}

final class GraphRow {
  const GraphRow({
    required this.index,
    required this.date,
    required this.label,
    required this.startUtc,
    required this.endUtc,
    required this.zoneLabel,
    required this.marks,
    required this.hourTicks,
    required this.skippedHours,
    required this.repeatedHours,
  });

  final int index;
  final DateTime date;
  final String label;
  final DateTime startUtc;
  final DateTime endUtc;
  final String zoneLabel;
  final List<GraphMark> marks;
  final List<GraphHourTick> hourTicks;
  final List<String> skippedHours;
  final List<String> repeatedHours;

  /// Exact elapsed duration of this local date row (23, 24 or 25 hours around
  /// daylight-saving transitions, or 24 hours for a fixed-offset window).
  double get durationHours =>
      endUtc.difference(startUtc).inMinutes / 60.0;

  List<GraphHourTick> get labeledTicks => <GraphHourTick>[
    for (final tick in hourTicks)
      if (tick.showLabel) tick,
  ];
}

final class GraphModel {
  const GraphModel({
    required this.window,
    required this.rows,
    required this.records,
  });

  final GraphWindow window;
  final List<GraphRow> rows;

  /// Each filtered event once, even when its mark spans two day columns.
  final List<EventRecord> records;

  Iterable<GraphMark> get marks => rows.expand((row) => row.marks);

  Set<EventId> get eventIds => <EventId>{
    for (final record in records) record.id,
  };

  List<GraphMark> marksFor(EventId eventId) {
    return <GraphMark>[
      for (final mark in marks)
        if (mark.eventId == eventId) mark,
    ];
  }

  EventRecord? recordFor(EventId eventId) {
    for (final record in records) {
      if (record.id == eventId) {
        return record;
      }
    }
    return null;
  }
}

/// A two-character marker label for a type, for example Coffee -> Co and
/// Light therapy -> LT.
String markerLabel(String typeName) {
  final words = typeName
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) {
    return '?';
  }
  if (words.length > 1) {
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }
  final word = words.first;
  if (word.length == 1) {
    return word.toUpperCase();
  }
  return '${word[0].toUpperCase()}${word[1].toLowerCase()}';
}

GraphModel buildGraph(
  List<EventRecord> events,
  GraphWindow window,
  GraphFilters filters, {
  Map<EventId, List<Interruption>> interruptionsByEvent =
      const <EventId, List<Interruption>>{},
  Map<EventId, List<EventStage>> stagesByEvent =
      const <EventId, List<EventStage>>{},
  Map<EventId, Set<String>> tagsByEvent = const <EventId, Set<String>>{},
  Map<EventId, Map<QuestionId, String>> answersByEvent =
      const <EventId, Map<QuestionId, String>>{},
  Map<EventTypeId, String> typeNames = const <EventTypeId, String>{},
  Map<EventTypeId, EventTypeKind> typeKinds =
      const <EventTypeId, EventTypeKind>{},
  Set<EventTypeId> dayMilestoneTypes = const <EventTypeId>{},
}) {
  DateTime? readStage(List<EventStage>? stages, StageKind kind) {
    if (stages == null) {
      return null;
    }
    for (final stage in stages) {
      if (stage.kind == kind) {
        return stage.at.utc;
      }
    }
    return null;
  }

  final kept = <EventRecord>[];
  for (final event in events) {
    if (event.isDeleted) {
      continue;
    }
    final tags = tagsByEvent[event.id] ?? const <String>{};
    final answerValues =
        answersByEvent[event.id] ?? const <QuestionId, String>{};
    if (!filters.matches(event, tags: tags, answerValues: answerValues)) {
      continue;
    }
    final isPoint =
        typeKinds[event.typeId] == EventTypeKind.instant ||
        event.end == null &&
            (typeKinds[event.typeId] == EventTypeKind.instant);
    final overlaps = isPoint
        ? !event.start.utc.isBefore(window.rangeStartUtc) &&
              event.start.utc.isBefore(window.rangeEndUtc)
        : event.start.utc.isBefore(window.rangeEndUtc) &&
              (event.end == null ||
                  event.end!.utc.isAfter(window.rangeStartUtc));
    if (overlaps) {
      kept.add(event);
    }
  }

  final rows = <GraphRow>[];
  for (var rowIndex = 0; rowIndex < window.dayCount; rowIndex++) {
    final rowStart = window.rowStartUtc(rowIndex);
    final rowEnd = window.rowEndUtc(rowIndex);
    final date = window.dateAt(rowIndex);
    final anomalies = _zoneAnomalies(window.zone, rowStart, rowEnd);
    final hourTicks = _hourTicks(window.zone, rowStart, rowEnd);

    final candidates = <GraphMark>[];
    for (final event in kept) {
      final typeName = typeNames[event.typeId] ?? _fallbackTypeName(event.typeId);
      final typeKind = typeKinds[event.typeId];
      final stages = stagesByEvent[event.id];
      final isSleep = typeName.toLowerCase() == 'sleep';
      final isDayMilestone = dayMilestoneTypes.contains(event.typeId);
      final inBed = readStage(stages, StageKind.inBed);
      final outOfBed = readStage(stages, StageKind.outOfBed);
      final sleepStart = readStage(stages, StageKind.sleepStart);
      final wake = readStage(stages, StageKind.wake);
      final point =
          typeKind == EventTypeKind.instant ||
          (!isSleep && event.end == null && typeKind == null);
      final eventStart = event.start.utc;
      final eventEnd = event.end?.utc;
      if (point) {
        if (eventStart.isBefore(rowStart) || !eventStart.isBefore(rowEnd)) {
          continue;
        }
        candidates.add(
          GraphMark(
            eventId: event.id,
            typeId: event.typeId,
            kind: GraphMarkKind.point,
            start: event.start,
            end: null,
            segmentStartUtc: eventStart,
            segmentEndUtc: eventStart,
            lane: 0,
            label: markerLabel(typeName),
            open: false,
            rowIndex: rowIndex,
            highlighted: filters.highlights(tagsByEvent[event.id] ?? const <String>{}),
            isSleep: false,
            isDayMilestone: isDayMilestone,
          ),
        );
        continue;
      }
      // Explicit stages can move only the reported sleep fill; a default
      // two-tap night has no stages and fills its recorded start to end.
      final fillStart = sleepStart ?? eventStart;
      final fillEnd = wake ?? eventEnd;
      final overlapsOutline =
          !eventStart.isBefore(rowEnd) || (eventEnd != null && !eventEnd.isAfter(rowStart));
      if (overlapsOutline) {
        continue;
      }
      final segmentStart = fillStart.isBefore(rowStart) ? rowStart : fillStart;
      final segmentEnd = fillEnd == null
          ? rowEnd
          : (fillEnd.isAfter(rowEnd) ? rowEnd : fillEnd);
      if (!segmentEnd.isAfter(segmentStart)) {
        continue;
      }
      final interruptions =
          interruptionsByEvent[event.id] ?? const <Interruption>[];
      final cuts = <GraphCut>[];
      var uncertainMinutes = 0;
      for (final interruption in interruptions) {
        if (interruption.placementUnknown) {
          uncertainMinutes += interruption.durationMinutes ?? 0;
          continue;
        }
        final gapStart = interruption.start?.utc;
        if (gapStart == null) {
          continue;
        }
        final gapEnd =
            interruption.end?.utc ?? (eventEnd ?? interruption.start!.utc);
        if (!gapEnd.isAfter(gapStart)) {
          continue;
        }
        final clippedStart = gapStart.isBefore(segmentStart)
            ? segmentStart
            : gapStart;
        final clippedEnd = gapEnd.isAfter(segmentEnd) ? segmentEnd : gapEnd;
        if (!clippedEnd.isAfter(clippedStart)) {
          continue;
        }
        cuts.add(
          GraphCut(
            startUtc: clippedStart,
            endUtc: clippedEnd,
            label: '${markerLabel(typeName)} gap',
          ),
        );
      }
      DateTime? clippedInBedStart;
      DateTime? clippedInBedEnd;
      if (inBed != null) {
        final bedEnd = outOfBed ?? eventEnd ?? rowEnd;
        final cs = inBed.isBefore(rowStart) ? rowStart : inBed;
        final ce = bedEnd.isAfter(rowEnd) ? rowEnd : bedEnd;
        if (ce.isAfter(cs)) {
          clippedInBedStart = cs;
          clippedInBedEnd = ce;
        }
      }
      candidates.add(
        GraphMark(
          eventId: event.id,
          typeId: event.typeId,
          kind: GraphMarkKind.interval,
          start: event.start,
          end: event.end,
          segmentStartUtc: segmentStart,
          segmentEndUtc: segmentEnd,
          lane: 0,
          label: markerLabel(typeName),
          open: event.end == null && wake == null,
          rowIndex: rowIndex,
          cuts: cuts,
          uncertainGapMinutes: uncertainMinutes,
          highlighted: filters.highlights(tagsByEvent[event.id] ?? const <String>{}),
          isSleep: isSleep,
          isDayMilestone: isDayMilestone,
          inBedStartUtc: clippedInBedStart,
          inBedEndUtc: clippedInBedEnd,
        ),
      );
    }

    assignGraphLanes(candidates);
    candidates.sort((a, b) {
      final byStart = a.segmentStartUtc.compareTo(b.segmentStartUtc);
      if (byStart != 0) {
        return byStart;
      }
      final byLane = a.lane.compareTo(b.lane);
      if (byLane != 0) {
        return byLane;
      }
      return a.eventId.value.compareTo(b.eventId.value);
    });

    rows.add(
      GraphRow(
        index: rowIndex,
        date: date,
        label: shortDateLabel(date),
        startUtc: rowStart,
        endUtc: rowEnd,
        zoneLabel: window.zone.label,
        marks: List<GraphMark>.unmodifiable(candidates),
        hourTicks: hourTicks,
        skippedHours: anomalies.skipped,
        repeatedHours: anomalies.repeated,
      ),
    );
  }

  kept.sort((a, b) {
    final byStart = a.start.utc.compareTo(b.start.utc);
    return byStart != 0 ? byStart : a.id.value.compareTo(b.id.value);
  });
  return GraphModel(
    window: window,
    rows: List<GraphRow>.unmodifiable(rows),
    records: List<EventRecord>.unmodifiable(kept),
  );
}

/// Assigns the lowest free lane to each interval mark. Points stay in lane 0 so
/// a dense cluster of point marks remains together for the chooser. Marks are
/// given a new list position when [marks] is mutated in place.
void assignGraphLanes(List<GraphMark> marks) {
  final intervals = <GraphMark>[
    for (final mark in marks)
      if (mark.kind == GraphMarkKind.interval && !mark.isDayMilestone) mark,
  ]..sort((a, b) {
      final byStart = a.segmentStartUtc.compareTo(b.segmentStartUtc);
      if (byStart != 0) {
        return byStart;
      }
      return a.eventId.value.compareTo(b.eventId.value);
    });
  final laneEnds = <DateTime>[];
  for (final mark in intervals) {
    var placed = false;
    for (var lane = 0; lane < laneEnds.length; lane++) {
      // Touch at an endpoint does not overlap; use <= so back-to-back events
      // share a lane and the plot stays compact.
      if (!laneEnds[lane].isAfter(mark.segmentStartUtc)) {
        marks[marks.indexOf(mark)] = _withLane(mark, lane);
        laneEnds[lane] = mark.segmentEndUtc;
        placed = true;
        break;
      }
    }
    if (!placed) {
      final lane = laneEnds.length;
      marks[marks.indexOf(mark)] = _withLane(mark, lane);
      laneEnds.add(mark.segmentEndUtc);
    }
  }
}

GraphMark _withLane(GraphMark mark, int lane) {
  return GraphMark(
    eventId: mark.eventId,
    typeId: mark.typeId,
    kind: mark.kind,
    start: mark.start,
    end: mark.end,
    segmentStartUtc: mark.segmentStartUtc,
    segmentEndUtc: mark.segmentEndUtc,
    lane: lane,
    label: mark.label,
    open: mark.open,
    rowIndex: mark.rowIndex,
    cuts: mark.cuts,
    uncertainGapMinutes: mark.uncertainGapMinutes,
    highlighted: mark.highlighted,
    isSleep: mark.isSleep,
    isDayMilestone: mark.isDayMilestone,
    inBedStartUtc: mark.inBedStartUtc,
    inBedEndUtc: mark.inBedEndUtc,
  );
}

String _fallbackTypeName(EventTypeId typeId) {
  switch (typeId.value) {
    case 't-sleep':
      return 'Sleep';
    case 't-coffee':
      return 'Coffee';
    case 't-meal':
      return 'Meal';
    case 't-light-therapy':
      return 'Light therapy';
    default:
      return typeId.value;
  }
}

final class _ZoneAnomalies {
  const _ZoneAnomalies(this.skipped, this.repeated);

  final List<String> skipped;
  final List<String> repeated;
}

_ZoneAnomalies _zoneAnomalies(
  GraphZone zone,
  DateTime rowStartUtc,
  DateTime rowEndUtc,
) {
  final skipped = <String>[];
  final repeated = <String>[];
  final transitions = zone.transitions.toList()
    ..sort((a, b) => a.utc.compareTo(b.utc));
  for (final transition in transitions) {
    final at = transition.utc.toUtc();
    if (at.isBefore(rowStartUtc) || !at.isBefore(rowEndUtc)) {
      continue;
    }
    final before = zone.offsetAt(at.subtract(const Duration(milliseconds: 1)));
    final after = transition.offsetMinutesAfter;
    if (after > before) {
      final localStart = at.add(Duration(minutes: before));
      final localEnd = localStart.add(Duration(minutes: after - before));
      _collectHourLabels(localStart, localEnd, skipped);
    } else if (after < before) {
      final localStart = at.add(Duration(minutes: after));
      final localEnd = localStart.add(Duration(minutes: before - after));
      _collectHourLabels(localStart, localEnd, repeated);
    }
  }
  return _ZoneAnomalies(
    List<String>.unmodifiable(skipped),
    List<String>.unmodifiable(repeated),
  );
}

void _collectHourLabels(DateTime start, DateTime end, List<String> target) {
  var cursor = DateTime.utc(
    start.year,
    start.month,
    start.day,
    start.hour,
  );
  if (cursor.isBefore(start)) {
    cursor = cursor.add(const Duration(hours: 1));
  }
  while (cursor.isBefore(end)) {
    final label =
        '${cursor.hour.toString().padLeft(2, '0')}:'
        '${cursor.minute.toString().padLeft(2, '0')}';
    if (!target.contains(label)) {
      target.add(label);
    }
    cursor = cursor.add(const Duration(hours: 1));
  }
}

List<GraphHourTick> _hourTicks(
  GraphZone zone,
  DateTime rowStartUtc,
  DateTime rowEndUtc,
) {
  final durationMinutes = rowEndUtc.difference(rowStartUtc).inMinutes;
  final durationHours = durationMinutes / 60.0;
  String labelOf(DateTime wall) {
    return '${wall.hour.toString().padLeft(2, '0')}:'
        '${wall.minute.toString().padLeft(2, '0')}';
  }

  final startLocal = zone.localAt(rowStartUtc);
  final endLocal = zone.localAt(rowEndUtc);
  final ticks = <GraphHourTick>[
    GraphHourTick(
      positionHours: 0,
      utc: rowStartUtc,
      label: labelOf(startLocal),
      repeated: false,
      isBoundary: true,
      showLabel: true,
    ),
  ];
  final seenLabels = <String, int>{labelOf(startLocal): 1};
  var wall = DateTime.utc(
    startLocal.year,
    startLocal.month,
    startLocal.day,
    startLocal.hour,
  );
  if (!wall.isAfter(startLocal)) {
    wall = wall.add(const Duration(hours: 1));
  }
  final limit = endLocal.add(const Duration(hours: 1));
  while (wall.isBefore(limit)) {
    final resolution = resolveLocalWallClock(wall, zone);
    for (final occurrence in resolution.occurrences) {
      if (!occurrence.utc.isAfter(rowStartUtc) ||
          !occurrence.utc.isBefore(rowEndUtc)) {
        continue;
      }
      final minutes = occurrence.utc.difference(rowStartUtc).inMinutes;
      if (minutes <= 0 || minutes >= durationMinutes) {
        continue;
      }
      final label = labelOf(wall);
      final alreadySeen = seenLabels.containsKey(label);
      seenLabels[label] = (seenLabels[label] ?? 0) + 1;
      ticks.add(
        GraphHourTick(
          positionHours: minutes / 60.0,
          utc: occurrence.utc,
          label: label,
          repeated: alreadySeen,
          isBoundary: false,
          showLabel: alreadySeen || wall.hour % 3 == 0,
        ),
      );
    }
    wall = wall.add(const Duration(hours: 1));
  }
  ticks.sort((a, b) {
    final byPosition = a.positionHours.compareTo(b.positionHours);
    return byPosition != 0 ? byPosition : a.utc.compareTo(b.utc);
  });
  // Guard against an interior local time resolving exactly to the row end.
  while (ticks.isNotEmpty && ticks.last.positionHours >= durationHours - 1e-9) {
    ticks.removeLast();
  }
  ticks.add(
    GraphHourTick(
      positionHours: durationHours,
      utc: rowEndUtc,
      label: labelOf(endLocal),
      repeated: false,
      isBoundary: true,
      showLabel: true,
    ),
  );
  return List<GraphHourTick>.unmodifiable(ticks);
}

String shortDateLabel(DateTime date) {
  const months = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${date.day} ${months[date.month - 1]}';
}

/// A personal graph view saved per person: which marks and labels to draw,
/// durations, points, endpoint markers and the display colour preference. It is
/// stored in app_settings as JSON and contains no diary records.
final class GraphView {
  const GraphView({
    this.name = 'Standard',
    this.endpointMarkers = false,
    this.durations = false,
    this.points = true,
    this.labels = true,
    this.colour = 'indigo',
    this.highlightTag = '',
  });

  final String name;
  final bool endpointMarkers;
  final bool durations;
  final bool points;
  final bool labels;
  final String colour;
  final String highlightTag;

  GraphView copyWith({
    String? name,
    bool? endpointMarkers,
    bool? durations,
    bool? points,
    bool? labels,
    String? colour,
    String? highlightTag,
  }) {
    return GraphView(
      name: name ?? this.name,
      endpointMarkers: endpointMarkers ?? this.endpointMarkers,
      durations: durations ?? this.durations,
      points: points ?? this.points,
      labels: labels ?? this.labels,
      colour: colour ?? this.colour,
      highlightTag: highlightTag ?? this.highlightTag,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      'endpointMarkers': endpointMarkers,
      'durations': durations,
      'points': points,
      'labels': labels,
      'colour': colour,
      'highlightTag': highlightTag,
    };
  }

  static GraphView fromJson(Map<String, Object?> json) {
    return GraphView(
      name: json['name'] as String? ?? 'Standard',
      endpointMarkers: json['endpointMarkers'] == true,
      durations: json['durations'] == true,
      points: json['points'] != false,
      labels: json['labels'] != false,
      colour: json['colour'] as String? ?? 'indigo',
      highlightTag: json['highlightTag'] as String? ?? '',
    );
  }
}
