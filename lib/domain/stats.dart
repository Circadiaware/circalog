import 'event.dart';
import 'event_type.dart';
import 'ids.dart';
import 'instant.dart';
import 'sleep_report.dart';
import 'wake_series.dart';

/// Why an entry was left out of settled statistics.
enum StatsExclusionReason { openInterval, disputedNight }

/// One excluded entry with its reason, kept so the panel can list it and route
/// back to the entry. Excluded entries never contribute to counts or spread.
final class StatsExclusion {
  const StatsExclusion({
    required this.eventId,
    required this.typeId,
    required this.start,
    required this.reason,
  });

  final EventId eventId;
  final EventTypeId typeId;
  final Instant start;
  final StatsExclusionReason reason;
}

/// One contributing entry. Every contribution carries its event identity so
/// the analysis panel can open that exact entry. Exactly one of [duration] and
/// [localClockDelta] is normally present; [elapsedDelta] accompanies a clock
/// change and is never mixed into duration statistics.
final class StatsContribution {
  const StatsContribution({
    required this.eventId,
    required this.typeId,
    this.tags = const <String>[],
    this.duration,
    this.localClockDelta,
    this.elapsedDelta,
  });

  final EventId eventId;
  final EventTypeId typeId;
  final List<String> tags;
  final Duration? duration;
  final Duration? localClockDelta;
  final Duration? elapsedDelta;

  double? get hours {
    final value = duration;
    if (value == null) {
      return null;
    }
    return value.inMicroseconds / Duration.microsecondsPerHour;
  }

  double? get clockChangeMinutes {
    final value = localClockDelta;
    if (value == null) {
      return null;
    }
    return value.inMicroseconds / Duration.microsecondsPerMinute;
  }
}

/// Mean, median and Tukey-hinge quartiles of closed durations, in hours.
/// Durations and clock changes deliberately use separate result fields and
/// separate units, so a change in wake time can never be averaged as hours of
/// sleep or the reverse.
final class DurationStats {
  const DurationStats({
    required this.count,
    required this.meanHours,
    required this.medianHours,
    required this.q1Hours,
    required this.q3Hours,
    required this.iqrHours,
    required this.contributions,
  });

  final int count;
  final double meanHours;
  final double medianHours;
  final double q1Hours;
  final double q3Hours;
  final double iqrHours;
  final List<StatsContribution> contributions;
}

/// Mean, median and Tukey-hinge quartiles of signed local-clock wake changes,
/// in minutes. This is a separate field and unit from [DurationStats].
final class ClockChangeStats {
  const ClockChangeStats({
    required this.count,
    required this.meanMinutes,
    required this.medianMinutes,
    required this.q1Minutes,
    required this.q3Minutes,
    required this.iqrMinutes,
    required this.contributions,
  });

  final int count;
  final double meanMinutes;
  final double medianMinutes;
  final double q1Minutes;
  final double q3Minutes;
  final double iqrMinutes;
  final List<StatsContribution> contributions;
}

/// Settled statistics for one person. Open intervals and disputed nights are
/// excluded from counts, durations, tags and wake changes, and listed with
/// reasons and IDs so they remain visible and reachable.
final class StatsResult {
  StatsResult({
    required this.person,
    required Map<EventTypeId, int> countsByType,
    required Map<String, int> countsByTag,
    required Map<EventTypeId, DurationStats> durationByType,
    required Map<String, DurationStats> durationByTag,
    required List<StatsContribution> contributions,
    required this.clockChange,
    required List<StatsExclusion> exclusions,
  }) : countsByType = Map<EventTypeId, int>.unmodifiable(countsByType),
       countsByTag = Map<String, int>.unmodifiable(countsByTag),
       durationByType = Map<EventTypeId, DurationStats>.unmodifiable(
         durationByType,
       ),
       durationByTag = Map<String, DurationStats>.unmodifiable(durationByTag),
       contributions = List<StatsContribution>.unmodifiable(contributions),
       exclusions = List<StatsExclusion>.unmodifiable(exclusions);

  final PersonId person;
  final Map<EventTypeId, int> countsByType;
  final Map<String, int> countsByTag;

  /// Closed interval durations in hours, keyed by event type.
  final Map<EventTypeId, DurationStats> durationByType;

  /// Closed interval durations in hours, keyed by tag name.
  final Map<String, DurationStats> durationByTag;

  /// Every included entry in chronological order.
  final List<StatsContribution> contributions;

  /// Local wake-time changes in minutes, or null when no comparable change
  /// exists. This field is intentionally separate from duration maps.
  final ClockChangeStats? clockChange;

  /// Excluded entries in chronological order with their reasons.
  final List<StatsExclusion> exclusions;

  int get excludedCount => exclusions.length;

  List<EventId> get excludedIds => <EventId>[
    for (final exclusion in exclusions) exclusion.eventId,
  ];

  List<EventId> get excludedOpenIds => <EventId>[
    for (final exclusion in exclusions)
      if (exclusion.reason == StatsExclusionReason.openInterval)
        exclusion.eventId,
  ];

  List<EventId> get excludedDisputedIds => <EventId>[
    for (final exclusion in exclusions)
      if (exclusion.reason == StatsExclusionReason.disputedNight)
        exclusion.eventId,
  ];

  Iterable<StatsContribution> contributionsForType(EventTypeId typeId) {
    return contributions.where((contribution) => contribution.typeId == typeId);
  }

  Iterable<StatsContribution> contributionsForTag(String tag) {
    final key = tag.trim().toLowerCase();
    return contributions.where(
      (contribution) =>
          contribution.tags.any((name) => name.trim().toLowerCase() == key),
    );
  }
}

/// Computes settled statistics from one filtered event list. Deleted events
/// and other people are ignored. An open interval is excluded, not completed;
/// a disputed night is excluded from settled totals. Closed intervals with a
/// duration contribute hours by type and by tag; instant entries contribute to
/// counts only. When [wakeSeries] is supplied, its clear samples with a local
/// clock delta contribute to the separate clock-change field.
StatsResult computeStats({
  required PersonId person,
  required List<EventRecord> events,
  required List<EventType> types,
  Map<EventId, Iterable<String>> tagsByEvent =
      const <EventId, Iterable<String>>{},
  Set<EventId> disputedEventIds = const <EventId>{},
  Map<EventId, SleepReport> sleepReports = const {},
  WakeSeries? wakeSeries,
}) {
  final typeById = <EventTypeId, EventType>{
    for (final type in types) type.id: type,
  };
  final ordered =
      <EventRecord>[
        for (final event in events)
          if (!event.isDeleted && event.personId == person) event,
      ]..sort((a, b) {
        final byStart = a.start.utc.compareTo(b.start.utc);
        if (byStart != 0) {
          return byStart;
        }
        return a.id.value.compareTo(b.id.value);
      });

  final excludedIds = disputedEventIds;
  final countsByType = <EventTypeId, int>{};
  final countsByTag = <String, int>{};
  final contributions = <StatsContribution>[];
  final exclusions = <StatsExclusion>[];
  final durationValuesByType = <EventTypeId, List<double>>{};
  final durationContributionsByType = <EventTypeId, List<StatsContribution>>{};
  final durationValuesByTag = <String, List<double>>{};
  final durationContributionsByTag = <String, List<StatsContribution>>{};

  for (final event in ordered) {
    final type = typeById[event.typeId];
    final isOpen = type?.kind == EventTypeKind.interval && event.end == null;
    if (excludedIds.contains(event.id)) {
      exclusions.add(
        StatsExclusion(
          eventId: event.id,
          typeId: event.typeId,
          start: event.start,
          reason: StatsExclusionReason.disputedNight,
        ),
      );
      continue;
    }
    if (isOpen) {
      exclusions.add(
        StatsExclusion(
          eventId: event.id,
          typeId: event.typeId,
          start: event.start,
          reason: StatsExclusionReason.openInterval,
        ),
      );
      continue;
    }

    final tags = _normalizedTags(tagsByEvent[event.id]);
    final report = sleepReports[event.id];
    final duration = type?.kind != EventTypeKind.interval
        ? null
        : report == null
        ? event.duration
        : report.asleep;
    final contribution = StatsContribution(
      eventId: event.id,
      typeId: event.typeId,
      tags: tags,
      duration: duration,
    );
    contributions.add(contribution);
    countsByType[event.typeId] = (countsByType[event.typeId] ?? 0) + 1;
    for (final tag in tags) {
      countsByTag[tag] = (countsByTag[tag] ?? 0) + 1;
    }
    if (duration != null) {
      final hours = duration.inMicroseconds / Duration.microsecondsPerHour;
      durationValuesByType
          .putIfAbsent(event.typeId, () => <double>[])
          .add(hours);
      durationContributionsByType
          .putIfAbsent(event.typeId, () => <StatsContribution>[])
          .add(contribution);
      for (final tag in tags) {
        durationValuesByTag.putIfAbsent(tag, () => <double>[]).add(hours);
        durationContributionsByTag
            .putIfAbsent(tag, () => <StatsContribution>[])
            .add(contribution);
      }
    }
  }

  final durationByType = <EventTypeId, DurationStats>{
    for (final entry in durationValuesByType.entries)
      entry.key: _durationStats(
        entry.value,
        durationContributionsByType[entry.key]!,
      ),
  };
  final durationByTag = <String, DurationStats>{
    for (final entry in durationValuesByTag.entries)
      entry.key: _durationStats(
        entry.value,
        durationContributionsByTag[entry.key]!,
      ),
  };

  ClockChangeStats? clockChange;
  if (wakeSeries != null) {
    final clockValues = <double>[];
    final clockContributions = <StatsContribution>[];
    for (final sample in wakeSeries.clearSamples) {
      final delta = sample.localClockDelta;
      final elapsed = sample.elapsedDelta;
      if (delta == null || sample.wake == null) {
        continue;
      }
      if (excludedIds.contains(sample.eventId)) {
        continue;
      }
      clockValues.add(delta.inMicroseconds / Duration.microsecondsPerMinute);
      clockContributions.add(
        StatsContribution(
          eventId: sample.eventId,
          typeId: const EventTypeId('t-sleep'),
          tags: _normalizedTags(tagsByEvent[sample.eventId]),
          localClockDelta: delta,
          elapsedDelta: elapsed,
        ),
      );
    }
    if (clockValues.isNotEmpty) {
      clockChange = _clockChangeStats(clockValues, clockContributions);
    }
  }

  return StatsResult(
    person: person,
    countsByType: countsByType,
    countsByTag: countsByTag,
    durationByType: durationByType,
    durationByTag: durationByTag,
    contributions: contributions,
    clockChange: clockChange,
    exclusions: exclusions,
  );
}

List<String> _normalizedTags(Iterable<String>? names) {
  if (names == null) {
    return const <String>[];
  }
  final seen = <String>{};
  final result = <String>[];
  for (final raw in names) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      continue;
    }
    final key = trimmed.toLowerCase();
    if (seen.add(key)) {
      result.add(trimmed);
    }
  }
  result.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return List<String>.unmodifiable(result);
}

DurationStats _durationStats(
  List<double> values,
  List<StatsContribution> contributions,
) {
  final spread = _spread(values);
  return DurationStats(
    count: values.length,
    meanHours: spread.mean,
    medianHours: spread.median,
    q1Hours: spread.q1,
    q3Hours: spread.q3,
    iqrHours: spread.q3 - spread.q1,
    contributions: List<StatsContribution>.unmodifiable(contributions),
  );
}

ClockChangeStats _clockChangeStats(
  List<double> values,
  List<StatsContribution> contributions,
) {
  final spread = _spread(values);
  return ClockChangeStats(
    count: values.length,
    meanMinutes: spread.mean,
    medianMinutes: spread.median,
    q1Minutes: spread.q1,
    q3Minutes: spread.q3,
    iqrMinutes: spread.q3 - spread.q1,
    contributions: List<StatsContribution>.unmodifiable(contributions),
  );
}

final class _Spread {
  const _Spread({
    required this.mean,
    required this.median,
    required this.q1,
    required this.q3,
  });

  final double mean;
  final double median;
  final double q1;
  final double q3;
}

/// Tukey-hinge spread: for even counts the median splits the sorted values
/// into two equal halves; for odd counts the middle value belongs to both
/// halves, which is the standard Tukey hinge rule. Q1 and Q3 are the medians
/// of those halves. IQR is Q3 - Q1.
_Spread _spread(List<double> values) {
  final sorted = values.toList()..sort();
  final count = sorted.length;
  if (count == 0) {
    return const _Spread(mean: 0, median: 0, q1: 0, q3: 0);
  }
  final mean = sorted.reduce((a, b) => a + b) / count;
  final median = _median(sorted);
  if (count == 1) {
    return _Spread(mean: mean, median: median, q1: sorted[0], q3: sorted[0]);
  }
  final lowerEnd = count.isOdd ? count ~/ 2 + 1 : count ~/ 2;
  final upperStart = count.isOdd ? count ~/ 2 : count ~/ 2;
  final lower = sorted.sublist(0, lowerEnd);
  final upper = sorted.sublist(upperStart);
  return _Spread(
    mean: mean,
    median: median,
    q1: _median(lower),
    q3: _median(upper),
  );
}

double _median(List<double> sorted) {
  final count = sorted.length;
  if (count.isOdd) {
    return sorted[count ~/ 2];
  }
  final middle = count ~/ 2;
  return (sorted[middle - 1] + sorted[middle]) / 2;
}
