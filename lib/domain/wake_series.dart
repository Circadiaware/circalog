import 'correction.dart';
import 'event.dart';
import 'graph_model.dart';
import 'ids.dart';
import 'instant.dart';

/// Which wake view produced a series. Daily is the default view in the app.
enum WakeSeriesMode { daily, episodes }

/// The origin of one wake sample. A linked wake is the final wake of a chain
/// of explicitly linked sleep sessions; an independent wake is a single closed
/// session; an open sample is an unfinished sleep with no wake instant and is
/// reported separately as excluded.
enum WakeKind { linked, independent, open }

/// The reason a Daily line cannot connect through a diary day.
enum WakeGapKind { missing, ambiguous }

/// One wake (or one excluded open sleep) in a series. The wake instant keeps
/// its original UTC time, offset and zone; [diaryDay] and local clock
/// comparisons are evaluated in the supplied graph zone.
final class WakeSample {
  const WakeSample({
    required this.person,
    required this.wake,
    required this.eventId,
    required this.linkedEventIds,
    required this.diaryDay,
    required this.kind,
    this.localClockDelta,
    this.elapsedDelta,
    this.previousEventId,
    this.ambiguous = false,
    this.clear = true,
  });

  final PersonId person;

  /// The wake instant. It is null only for [WakeKind.open], because an open
  /// sleep has no recorded wake and no end is ever invented for it.
  final Instant? wake;

  /// The event whose end is this wake; for a linked chain this is the final
  /// session. For an open sample it is the open sleep event.
  final EventId eventId;

  /// Every sleep session in a linked chain, ordered by session start. A single
  /// independent wake lists only its own event. Open samples list nothing.
  final List<EventId> linkedEventIds;

  /// The local calendar date of waking in the graph zone, represented as a
  /// UTC-midnight date-only value so calendar arithmetic is independent of the
  /// host time zone.
  final DateTime diaryDay;

  final WakeKind kind;

  /// Change in local clock time-of-day from the previous compared wake. It is
  /// null for the first compared wake, for a break (missing or unresolved day)
  /// and for excluded samples. It is deliberately distinct from elapsed time.
  final Duration? localClockDelta;

  /// UTC elapsed time from the previous compared wake. It is null under the
  /// same conditions as [localClockDelta].
  final Duration? elapsedDelta;

  /// The previous compared sample's event, when this sample has deltas.
  final EventId? previousEventId;

  /// True when the day has more than one wake candidate. In Daily an unchosen
  /// candidate also has [clear] false.
  final bool ambiguous;

  /// True when this sample participates in the wake line. Open, missing and
  /// unchosen ambiguous candidates are never clear.
  final bool clear;

  bool get isOpen => kind == WakeKind.open;

  WakeSample copyWith({
    Duration? localClockDelta,
    Duration? elapsedDelta,
    EventId? previousEventId,
    bool? clear,
  }) {
    return WakeSample(
      person: person,
      wake: wake,
      eventId: eventId,
      linkedEventIds: linkedEventIds,
      diaryDay: diaryDay,
      kind: kind,
      localClockDelta: localClockDelta ?? this.localClockDelta,
      elapsedDelta: elapsedDelta ?? this.elapsedDelta,
      previousEventId: previousEventId ?? this.previousEventId,
      ambiguous: ambiguous,
      clear: clear ?? this.clear,
    );
  }
}

/// One break in the Daily line: a day with no wake at all, or a day whose
/// unlinked wakes still need an explicit choice.
final class WakeGap {
  const WakeGap({
    required this.diaryDay,
    required this.kind,
    this.candidates = const <WakeSample>[],
  });

  final DateTime diaryDay;
  final WakeGapKind kind;
  final List<WakeSample> candidates;
}

/// The immutable result of building a wake view. Daily exposes clear samples,
/// candidate samples, gaps and line segments; Episodes compares every
/// successive independent or linked-final wake. No function mutates records.
final class WakeSeries {
  WakeSeries({
    required this.person,
    required this.mode,
    required this.zone,
    required List<WakeSample> samples,
    required List<WakeSample> clearSamples,
    required List<WakeSample> excludedOpenSamples,
    required List<WakeGap> gaps,
    required List<List<WakeSample>> segments,
    required Map<DateTime, EventId> chosen,
  }) : samples = List<WakeSample>.unmodifiable(samples),
       clearSamples = List<WakeSample>.unmodifiable(clearSamples),
       excludedOpenSamples = List<WakeSample>.unmodifiable(excludedOpenSamples),
       gaps = List<WakeGap>.unmodifiable(gaps),
       segments = List<List<WakeSample>>.unmodifiable(
         segments.map(List<WakeSample>.unmodifiable),
       ),
       chosenByDay = Map<DateTime, EventId>.unmodifiable(chosen);

  final PersonId person;
  final WakeSeriesMode mode;
  final GraphZone zone;

  /// Closed wake candidates in chronological order, including both sides of an
  /// unresolved ambiguous day. Open sleeps are never placed here.
  final List<WakeSample> samples;

  /// The clear wake samples that form the line, in chronological order.
  final List<WakeSample> clearSamples;

  /// Open sleeps excluded from both views because they have no completed wake.
  final List<WakeSample> excludedOpenSamples;

  /// Daily breaks, one per missing or unresolved diary day. Episodes compares
  /// successive wakes, so it has no calendar gaps.
  final List<WakeGap> gaps;

  /// Connected line segments. A missing or unresolved day starts a new segment.
  final List<List<WakeSample>> segments;

  /// Explicit Daily choices keyed by diary day.
  final Map<DateTime, EventId> chosenByDay;

  String get zoneLabel => zone.label;

  int get excludedOpenCount => excludedOpenSamples.length;

  List<EventId> get excludedOpenIds => <EventId>[
    for (final sample in excludedOpenSamples) sample.eventId,
  ];

  bool get isEmpty => samples.isEmpty && excludedOpenSamples.isEmpty;
}

/// Builds the default Daily wake series: one clear wake per consecutive diary
/// day. Explicitly linked sleep sessions collapse to their final wake. A day
/// with several unlinked candidates stays visible with both samples and an
/// ambiguity gap until [chosenByDay] selects one; a missing day has a missing
/// gap and breaks the line so the next day is not compared as consecutive.
WakeSeries dailySeries({
  required PersonId person,
  required List<EventRecord> events,
  List<EventSessionLink> links = const <EventSessionLink>[],
  GraphZone zone = const GraphZone(offsetMinutes: 0),
  Map<DateTime, EventId> chosenByDay = const <DateTime, EventId>{},
  EventTypeId sleepTypeId = const EventTypeId('t-sleep'),
}) {
  final built = _collectWakeData(
    person: person,
    events: events,
    links: links,
    zone: zone,
    sleepTypeId: sleepTypeId,
  );
  final choices = <DateTime, EventId>{
    for (final entry in chosenByDay.entries) _dateOnly(entry.key): entry.value,
  };
  final byDay = <DateTime, List<WakeSample>>{};
  for (final sample in built.closed) {
    byDay.putIfAbsent(sample.diaryDay, () => <WakeSample>[]).add(sample);
  }
  final days = byDay.keys.toList()..sort();
  final samples = <WakeSample>[];
  final gaps = <WakeGap>[];
  final clearByDay = <DateTime, WakeSample>{};

  if (days.isNotEmpty) {
    DateTime cursor = days.first;
    final last = days.last;
    while (!cursor.isAfter(last)) {
      final candidates = byDay[cursor];
      if (candidates == null || candidates.isEmpty) {
        gaps.add(
          WakeGap(
            diaryDay: cursor,
            kind: WakeGapKind.missing,
            candidates: const <WakeSample>[],
          ),
        );
      } else {
        final chosenId = choices[cursor];
        WakeSample? chosen;
        if (chosenId != null) {
          for (final candidate in candidates) {
            if (candidate.eventId == chosenId) {
              chosen = candidate;
              break;
            }
          }
        }
        final ambiguous = candidates.length > 1;
        if (chosen == null && candidates.length == 1) {
          chosen = candidates.single;
        }
        for (final candidate in candidates) {
          final isChosen =
              chosen != null && candidate.eventId == chosen.eventId;
          final sample = WakeSample(
            person: candidate.person,
            wake: candidate.wake,
            eventId: candidate.eventId,
            linkedEventIds: candidate.linkedEventIds,
            diaryDay: candidate.diaryDay,
            kind: candidate.kind,
            ambiguous: ambiguous,
            clear: isChosen,
          );
          samples.add(sample);
          if (isChosen) {
            clearByDay[cursor] = sample;
          }
        }
        if (chosen == null) {
          gaps.add(
            WakeGap(
              diaryDay: cursor,
              kind: WakeGapKind.ambiguous,
              candidates: List<WakeSample>.unmodifiable(<WakeSample>[
                for (final sample in samples)
                  if (sample.diaryDay == cursor) sample,
              ]),
            ),
          );
        }
      }
      cursor = cursor.add(const Duration(days: 1));
    }
  }

  final clearDays = clearByDay.keys.toList()..sort();
  final finalClear = <WakeSample>[];
  WakeSample? previous;
  for (final day in clearDays) {
    var sample = clearByDay[day]!;
    if (previous != null && _isNextDay(previous.diaryDay, day)) {
      final wake = sample.wake!;
      final previousWake = previous.wake!;
      sample = WakeSample(
        person: sample.person,
        wake: sample.wake,
        eventId: sample.eventId,
        linkedEventIds: sample.linkedEventIds,
        diaryDay: sample.diaryDay,
        kind: sample.kind,
        localClockDelta: _localClockDelta(previousWake, wake, zone),
        elapsedDelta: wake.utc.difference(previousWake.utc),
        previousEventId: previous.eventId,
        ambiguous: sample.ambiguous,
        clear: true,
      );
    }
    clearByDay[day] = sample;
    finalClear.add(sample);
    previous = sample;
  }
  // Replace the stored clear samples with the ones carrying computed deltas.
  final adjustedSamples = <WakeSample>[
    for (final sample in samples)
      if (sample.clear) clearByDay[sample.diaryDay] ?? sample else sample,
  ];
  final adjustedGaps = <WakeGap>[
    for (final gap in gaps)
      if (gap.kind == WakeGapKind.ambiguous)
        WakeGap(
          diaryDay: gap.diaryDay,
          kind: gap.kind,
          candidates: List<WakeSample>.unmodifiable(<WakeSample>[
            for (final sample in adjustedSamples)
              if (sample.diaryDay == gap.diaryDay && sample.ambiguous) sample,
          ]),
        )
      else
        gap,
  ];

  return WakeSeries(
    person: person,
    mode: WakeSeriesMode.daily,
    zone: zone,
    samples: adjustedSamples,
    clearSamples: finalClear,
    excludedOpenSamples: built.open,
    gaps: adjustedGaps,
    segments: _segmentsForDaily(finalClear),
    chosen: choices,
  );
}

/// Builds the Episodes wake series: every successive effective wake, including
/// every unlinked wake on the same day. Linked sessions contribute only their
/// final wake. No nap labels are added or inferred.
WakeSeries episodesSeries({
  required PersonId person,
  required List<EventRecord> events,
  List<EventSessionLink> links = const <EventSessionLink>[],
  GraphZone zone = const GraphZone(offsetMinutes: 0),
  EventTypeId sleepTypeId = const EventTypeId('t-sleep'),
}) {
  final built = _collectWakeData(
    person: person,
    events: events,
    links: links,
    zone: zone,
    sleepTypeId: sleepTypeId,
  );
  final ordered = built.closed.toList()
    ..sort((a, b) {
      final byWake = a.wake!.utc.compareTo(b.wake!.utc);
      if (byWake != 0) {
        return byWake;
      }
      return a.eventId.value.compareTo(b.eventId.value);
    });
  final samples = <WakeSample>[];
  WakeSample? previous;
  for (final base in ordered) {
    final sample = WakeSample(
      person: base.person,
      wake: base.wake,
      eventId: base.eventId,
      linkedEventIds: base.linkedEventIds,
      diaryDay: base.diaryDay,
      kind: base.kind,
      localClockDelta: previous == null
          ? null
          : _localClockDelta(previous.wake!, base.wake!, zone),
      elapsedDelta: previous == null
          ? null
          : base.wake!.utc.difference(previous.wake!.utc),
      previousEventId: previous?.eventId,
      ambiguous: false,
      clear: true,
    );
    samples.add(sample);
    previous = sample;
  }
  return WakeSeries(
    person: person,
    mode: WakeSeriesMode.episodes,
    zone: zone,
    samples: samples,
    clearSamples: samples,
    excludedOpenSamples: built.open,
    gaps: const <WakeGap>[],
    segments: samples.isEmpty
        ? const <List<WakeSample>>[]
        : <List<WakeSample>>[samples],
    chosen: const <DateTime, EventId>{},
  );
}

final class _WakeData {
  const _WakeData({required this.closed, required this.open});

  final List<WakeSample> closed;
  final List<WakeSample> open;
}

/// Collects closed sleep chains and open sleeps for one person. Linked chains
/// are ordered by session start and represented by their final wake; every
/// chain with more than one session is kind linked, a single session is
/// independent. Open sleeps keep a sample only for explicit exclusion counts.
_WakeData _collectWakeData({
  required PersonId person,
  required List<EventRecord> events,
  required List<EventSessionLink> links,
  required GraphZone zone,
  required EventTypeId sleepTypeId,
}) {
  final sleeps = <EventId, EventRecord>{};
  final openEvents = <EventId, EventRecord>{};
  for (final event in events) {
    if (event.isDeleted ||
        event.personId != person ||
        event.typeId != sleepTypeId) {
      continue;
    }
    if (event.end == null) {
      openEvents[event.id] = event;
    } else {
      sleeps[event.id] = event;
    }
  }

  // Explicit links only connect two present closed sleep sessions of this
  // person. A link never creates an event or fills the gap.
  final adjacency = <EventId, Set<EventId>>{};
  for (final link in links) {
    if (!sleeps.containsKey(link.earlierId) ||
        !sleeps.containsKey(link.laterId) ||
        link.earlierId == link.laterId) {
      continue;
    }
    adjacency.putIfAbsent(link.earlierId, () => <EventId>{}).add(link.laterId);
    adjacency.putIfAbsent(link.laterId, () => <EventId>{}).add(link.earlierId);
  }

  final closedSamples = <WakeSample>[];
  final visited = <EventId>{};
  final orderedSleeps = sleeps.values.toList()
    ..sort((a, b) {
      final byStart = a.start.utc.compareTo(b.start.utc);
      if (byStart != 0) {
        return byStart;
      }
      return a.id.value.compareTo(b.id.value);
    });
  for (final session in orderedSleeps) {
    if (!visited.add(session.id)) {
      continue;
    }
    final component = <EventRecord>[];
    final stack = <EventRecord>[session];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      component.add(current);
      for (final neighbour in adjacency[current.id] ?? const <EventId>{}) {
        final next = sleeps[neighbour];
        if (next != null && visited.add(neighbour)) {
          stack.add(next);
        }
      }
    }
    component.sort((a, b) {
      final byStart = a.start.utc.compareTo(b.start.utc);
      if (byStart != 0) {
        return byStart;
      }
      return a.id.value.compareTo(b.id.value);
    });
    var finalSession = component.first;
    for (final candidate in component) {
      final candidateEnd = candidate.end!.utc;
      final finalEnd = finalSession.end!.utc;
      if (candidateEnd.isAfter(finalEnd) ||
          (candidateEnd == finalEnd &&
              candidate.start.utc.isAfter(finalSession.start.utc))) {
        finalSession = candidate;
      }
    }
    final linkedIds = List<EventId>.unmodifiable(<EventId>[
      for (final record in component) record.id,
    ]);
    final wake = finalSession.end!;
    closedSamples.add(
      WakeSample(
        person: person,
        wake: wake,
        eventId: finalSession.id,
        linkedEventIds: component.length > 1
            ? linkedIds
            : <EventId>[finalSession.id],
        diaryDay: _dayInZone(zone, wake.utc),
        kind: component.length > 1 ? WakeKind.linked : WakeKind.independent,
        clear: true,
      ),
    );
  }

  final openSamples = openEvents.values.toList()
    ..sort((a, b) {
      final byStart = a.start.utc.compareTo(b.start.utc);
      if (byStart != 0) {
        return byStart;
      }
      return a.id.value.compareTo(b.id.value);
    });
  return _WakeData(
    closed: closedSamples,
    open: <WakeSample>[
      for (final event in openSamples)
        WakeSample(
          person: person,
          wake: null,
          eventId: event.id,
          linkedEventIds: const <EventId>[],
          diaryDay: _dayInZone(zone, event.start.utc),
          kind: WakeKind.open,
          clear: false,
        ),
    ],
  );
}

DateTime _dateOnly(DateTime value) {
  return DateTime.utc(value.year, value.month, value.day);
}

DateTime _dayInZone(GraphZone zone, DateTime utc) {
  final local = zone.localAt(utc);
  return DateTime.utc(local.year, local.month, local.day);
}

bool _isNextDay(DateTime previousDay, DateTime day) {
  return _dateOnly(previousDay).add(const Duration(days: 1)) == _dateOnly(day);
}

Duration _localClockDelta(Instant previous, Instant current, GraphZone zone) {
  final before = zone.localAt(previous.utc);
  final after = zone.localAt(current.utc);
  var minutes =
      (after.hour * 60 + after.minute) - (before.hour * 60 + before.minute);
  // Compare clock readings modulo one day and keep the smaller signed change.
  // This keeps 23:30 -> 00:30 as +60 minutes rather than -23 hours.
  if (minutes > 12 * 60) {
    minutes -= 24 * 60;
  } else if (minutes <= -12 * 60) {
    minutes += 24 * 60;
  }
  return Duration(minutes: minutes);
}

List<List<WakeSample>> _segmentsForDaily(List<WakeSample> clearSamples) {
  if (clearSamples.isEmpty) {
    return const <List<WakeSample>>[];
  }
  final segments = <List<WakeSample>>[];
  var current = <WakeSample>[clearSamples.first];
  for (var index = 1; index < clearSamples.length; index++) {
    final previous = clearSamples[index - 1];
    final sample = clearSamples[index];
    if (_isNextDay(previous.diaryDay, sample.diaryDay)) {
      current.add(sample);
    } else {
      segments.add(current);
      current = <WakeSample>[sample];
    }
  }
  segments.add(current);
  return segments;
}
