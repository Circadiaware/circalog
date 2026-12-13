import 'package:flutter/foundation.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/operation.dart';
import '../../domain/person.dart';

/// The shared editor draft. It owns an independent start and a fixed end, and
/// its save issues CorrectStart only: no end field is ever written.
class EditorController extends ChangeNotifier {
  EditorController({
    required this.store,
    required this.event,
    required this.type,
    required this.person,
    required this.clock,
  }) : start = event.start,
       end = event.end;

  final LocalStore store;
  final EventRecord event;
  final EventType type;
  final Person person;
  final Clock clock;

  Instant start;
  final Instant? end;
  DiaryIssue? issue;
  bool saving = false;
  EventRecord? updatedEvent;

  bool get changed => start != event.start;

  bool get canSave => changed && issue == null && !saving;

  /// [wallClock] carries the intended local reading in its year, month, day,
  /// hour and minute fields. The recorded offset and zone are preserved.
  void setStartWallClock(DateTime wallClock) {
    start = Instant(
      utc: DateTime.utc(
        wallClock.year,
        wallClock.month,
        wallClock.day,
        wallClock.hour,
        wallClock.minute,
      ).subtract(Duration(minutes: event.start.offsetMinutes)),
      offsetMinutes: event.start.offsetMinutes,
      zoneName: event.start.zoneName,
    );
    _validate();
    notifyListeners();
  }

  void setParseIssue(String message) {
    issue = DiaryIssue('start', message);
    notifyListeners();
  }

  String get previewText {
    final fixedEnd = end;
    if (fixedEnd == null) {
      return '${dateLabel(start)} ${clockLabel(start)} · ${CircalogStrings.open}';
    }
    final duration = fixedEnd.utc.difference(start.utc);
    return '${dateLabel(start)} ${clockLabel(start)} → '
        '${dateLabel(fixedEnd)} ${clockLabel(fixedEnd)} · '
        '${durationLabel(duration)} · End unchanged';
  }

  Future<bool> save() async {
    if (!canSave) {
      return false;
    }
    saving = true;
    notifyListeners();
    try {
      final result = await store.apply(
        CorrectStart(
          operationId: OperationId(newId()),
          personId: person.id,
          requestedAt: clock.now().utc,
          eventId: event.id,
          start: start,
          expectedRevision: event.revisionId,
        ),
      );
      switch (result) {
        case Committed(:final event):
          updatedEvent = event;
          issue = null;
          saving = false;
          notifyListeners();
          return true;
        case AlreadyApplied(:final event):
          updatedEvent = event;
          issue = null;
          saving = false;
          notifyListeners();
          return true;
        case RevisionConflict():
          issue = const DiaryIssue(
            'revision',
            CircalogStrings.changedElsewhere,
          );
        case Rejected(:final issue):
          this.issue = issue;
      }
    } catch (_) {
      issue = const DiaryIssue('store', CircalogStrings.changeNotSaved);
    }
    saving = false;
    notifyListeners();
    return false;
  }

  void _validate() {
    final fixedEnd = end;
    if (fixedEnd != null && !fixedEnd.utc.isAfter(start.utc)) {
      issue = const DiaryIssue('start', CircalogStrings.startBeforeEnd);
      return;
    }
    issue = null;
  }
}
