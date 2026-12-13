import 'event.dart';
import 'instant.dart';

/// Undo last step is a short, configurable grace period. It is not an
/// automatic cancellation: an interval of any length stays saved until the
/// person chooses Undo.
const int defaultUndoWindowMinutes = 15;

int normalizeUndoWindowMinutes(int value) => value.clamp(1, 1440);

enum UndoActionKind { start, end }

sealed class UndoDecision {
  const UndoDecision();
}

final class UndoAvailable extends UndoDecision {
  const UndoAvailable({
    required this.requiresConfirmation,
    required this.difference,
  });

  final bool requiresConfirmation;
  final String difference;
}

final class UndoExpired extends UndoDecision {
  const UndoExpired(this.windowMinutes);

  final int windowMinutes;
}

final class UndoBlocked extends UndoDecision {
  const UndoBlocked(this.reason);

  final String reason;
}

/// Decides whether the last start or end can still be undone. A changed entry
/// requires the difference to be shown before the undo is written.
UndoDecision evaluateUndo({
  required EventRecord savedEvent,
  required EventRecord currentEvent,
  required UndoActionKind kind,
  required DateTime actionAtUtc,
  required DateTime nowUtc,
  required int windowMinutes,
}) {
  if (currentEvent.isDeleted) {
    return const UndoBlocked('The entry is already retracted.');
  }
  final window = normalizeUndoWindowMinutes(windowMinutes);
  final elapsed = nowUtc.difference(actionAtUtc);
  if (elapsed > Duration(minutes: window)) {
    return UndoExpired(window);
  }
  if (kind == UndoActionKind.end && currentEvent.end == null) {
    return const UndoBlocked('The entry is already open.');
  }
  final changed = currentEvent.revisionId != savedEvent.revisionId;
  return UndoAvailable(
    requiresConfirmation: changed,
    difference: changed
        ? differenceSummary(savedEvent, currentEvent)
        : 'No change since this step.',
  );
}

/// Human-readable differences between the saved step and the changed entry.
String differenceSummary(EventRecord saved, EventRecord current) {
  final parts = <String>[];
  if (saved.start.utc != current.start.utc ||
      saved.start.offsetMinutes != current.start.offsetMinutes) {
    parts.add(
      'Start changed from ${_instantLabel(saved.start)} '
      'to ${_instantLabel(current.start)}.',
    );
  }
  final savedEnd = saved.end;
  final currentEnd = current.end;
  if (savedEnd == null && currentEnd != null) {
    parts.add('End added at ${_instantLabel(currentEnd)}.');
  } else if (savedEnd != null && currentEnd == null) {
    parts.add('End removed.');
  } else if (savedEnd != null &&
      currentEnd != null &&
      (savedEnd.utc != currentEnd.utc ||
          savedEnd.offsetMinutes != currentEnd.offsetMinutes)) {
    parts.add(
      'End changed from ${_instantLabel(savedEnd)} '
      'to ${_instantLabel(currentEnd)}.',
    );
  }
  if (saved.note != current.note) {
    parts.add('Note changed.');
  }
  if (parts.isEmpty) {
    parts.add('The entry changed after this step.');
  }
  return parts.join(' ');
}

String _instantLabel(Instant instant) {
  final local = instant.local;
  return '${local.year}-${_two(local.month)}-${_two(local.day)} '
      '${_two(local.hour)}:${_two(local.minute)}';
}

String _two(int value) => value.toString().padLeft(2, '0');
