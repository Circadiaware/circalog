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
    this.isDayMilestone = false,
    this.stageLabels = const <String>[],
  });

  final EventTypeId id;
  final String name;
  final EventTypeKind kind;
  final bool pinned;

  /// Stable position among pinned types. Only pinned types are ordered by it.
  final int pinnedPosition;

  /// Marks a type whose events are shown as day milestones rather than as a
  /// usage-ranked shortcut.
  final bool isDayMilestone;

  /// Labels for optional stages of this type, for example In bed or Woke up.
  /// Editing the definition never rewrites stage rows already stored on an
  /// event.
  final List<String> stageLabels;

  bool get isInterval => kind == EventTypeKind.interval;

  EventType copyWith({
    String? name,
    EventTypeKind? kind,
    bool? pinned,
    int? pinnedPosition,
    bool? isDayMilestone,
    List<String>? stageLabels,
  }) {
    return EventType(
      id: id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      pinned: pinned ?? this.pinned,
      pinnedPosition: pinnedPosition ?? this.pinnedPosition,
      isDayMilestone: isDayMilestone ?? this.isDayMilestone,
      stageLabels: stageLabels ?? this.stageLabels,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id.value,
      'name': name,
      'kind': kind.name,
      'pinned': pinned,
      'pinnedPosition': pinnedPosition,
      'isDayMilestone': isDayMilestone,
      'stageLabels': stageLabels,
    };
  }

  static EventType fromJson(Map<String, Object?> json) {
    return EventType(
      id: EventTypeId(json['id']! as String),
      name: json['name']! as String,
      kind: (json['kind']! as String) == 'instant'
          ? EventTypeKind.instant
          : EventTypeKind.interval,
      pinned: json['pinned'] == true,
      pinnedPosition: json['pinnedPosition'] as int? ?? 0,
      isDayMilestone: json['isDayMilestone'] == true,
      stageLabels: <String>[
        for (final label in json['stageLabels'] as List<Object?>? ?? <Object?>[])
          label! as String,
      ],
    );
  }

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
    for (final label in stageLabels) {
      if (label.trim().isEmpty) {
        return const DiaryIssue(
          'stageLabels',
          'A stage label cannot be empty.',
        );
      }
    }
    return null;
  }
}
