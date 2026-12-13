import 'event.dart';
import 'event_type.dart';
import 'ids.dart';

/// The default window for ranking unpinned event types. Pinned positions never
/// move because of use; only unpinned types react to recent activity.
const int defaultUsageWindowDays = 30;

int normalizeUsageWindowDays(int value) => value.clamp(1, 365);

/// Counts events of each type whose start is at or after [fromUtc]. Deleted
/// events are already absent from the history the caller passes.
Map<EventTypeId, int> usageCountsFor(
  Iterable<EventRecord> events,
  DateTime fromUtc,
) {
  final counts = <EventTypeId, int>{};
  for (final event in events) {
    if (event.start.utc.isBefore(fromUtc)) {
      continue;
    }
    counts[event.typeId] = (counts[event.typeId] ?? 0) + 1;
  }
  return counts;
}

/// Deterministic tile order: pinned types in configured order, then unpinned
/// types by use count, then name and ID. No timer, random source or last-tap
/// table can move a pinned type.
List<EventType> rankTypes(
  Iterable<EventType> types,
  Map<EventTypeId, int> usageCounts,
) {
  final ranked = types.toList();
  ranked.sort((a, b) {
    if (a.pinned != b.pinned) {
      return a.pinned ? -1 : 1;
    }
    if (a.pinned) {
      final byPosition = a.pinnedPosition.compareTo(b.pinnedPosition);
      if (byPosition != 0) {
        return byPosition;
      }
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (byName != 0) {
        return byName;
      }
      return a.id.value.compareTo(b.id.value);
    }
    final byUse = (usageCounts[b.id] ?? 0).compareTo(usageCounts[a.id] ?? 0);
    if (byUse != 0) {
      return byUse;
    }
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byName != 0) {
      return byName;
    }
    return a.id.value.compareTo(b.id.value);
  });
  return ranked;
}
