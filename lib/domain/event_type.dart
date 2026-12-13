import 'diary_issue.dart';
import 'ids.dart';

enum EventTypeKind { instant, interval }

/// A diary event definition. Definitions are shared by people; entries are not.
final class EventType {
  const EventType({
    required this.id,
    required this.name,
    required this.kind,
    this.pinned = false,
    this.pinnedPosition = 0,
  });

  final EventTypeId id;
  final String name;
  final EventTypeKind kind;
  final bool pinned;

  /// Stable position among pinned types. Only pinned types are ordered by it.
  final int pinnedPosition;

  bool get isInterval => kind == EventTypeKind.interval;

  DiaryIssue? validate() {
    if (name.trim().isEmpty) {
      return const DiaryIssue('name', 'An event type needs a name.');
    }
    if (pinned && pinnedPosition < 0) {
      return const DiaryIssue(
        'pinnedPosition',
        'A pinned type needs a non-negative position.',
      );
    }
    return null;
  }
}
