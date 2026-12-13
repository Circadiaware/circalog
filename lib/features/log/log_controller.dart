import 'package:flutter/foundation.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../../domain/operation.dart';
import '../../domain/person.dart';
import '../../domain/type_order.dart';

sealed class LogReceipt {
  const LogReceipt();
}

final class Saving extends LogReceipt {
  const Saving();
}

final class Saved extends LogReceipt {
  const Saved({required this.event, required this.text});

  final EventRecord event;
  final String text;

  EventId get eventId => event.id;
}

final class Failed extends LogReceipt {
  const Failed(this.text);

  final String text;
}

final class RetryPending extends LogReceipt {
  const RetryPending(this.text);

  final String text;
}

/// Turns a tap into an idempotent operation, waits for the committed result and
/// then refreshes from the store. It never derives the active tile from a timer
/// or from a local tap table.
class LogController extends ChangeNotifier {
  LogController({required this.store, required this.clock});

  final LocalStore store;
  final Clock clock;

  Person? person;
  List<Person> people = const <Person>[];
  List<EventType> types = const <EventType>[];
  List<EventRecord> activeEvents = const <EventRecord>[];
  LogReceipt? receipt;
  DiaryOperation? pendingOperation;
  EventRecord? lastClosed;
  bool isLoading = false;
  String? loadError;

  bool _disposed = false;

  bool get isLoaded => person != null && !isLoading;

  Future<void> load() async {
    isLoading = true;
    loadError = null;
    _notify();
    try {
      final loadedPerson = await store.ensureDefaultPerson();
      final loadedTypes = await store.ensureDefaultTypes();
      final loadedPeople = await store.people();
      final selectedId = store.settings.selectedPerson;
      var selected = loadedPerson;
      for (final candidate in loadedPeople) {
        if (candidate.id == selectedId) {
          selected = candidate;
          break;
        }
      }
      if (store.settings.selectedPerson != selected.id) {
        store.settings.selectedPerson = selected.id;
      }
      person = selected;
      people = loadedPeople;
      types = loadedTypes;
      await _refreshFromStore();
    } catch (_) {
      loadError = CircalogStrings.localStoreUnavailable;
    }
    isLoading = false;
    _notify();
  }

  /// Re-ranks tiles after a type or usage-window change, always from committed
  /// state.
  Future<void> reloadTypes() async {
    await _refreshTypes();
    _notify();
  }

  EventRecord? activeEventFor(EventTypeId typeId) {
    for (final event in activeEvents) {
      if (event.typeId == typeId) {
        return event;
      }
    }
    return null;
  }

  /// Switches the diary shown on this device only. It never copies, moves or
  /// deletes an entry; every person keeps the records already stored.
  Future<void> switchPerson(PersonId personId) async {
    if (person?.id == personId) {
      return;
    }
    Person? target;
    for (final candidate in people) {
      if (candidate.id == personId) {
        target = candidate;
        break;
      }
    }
    if (target == null) {
      return;
    }
    store.settings.selectedPerson = personId;
    person = target;
    receipt = null;
    pendingOperation = null;
    lastClosed = null;
    activeEvents = const <EventRecord>[];
    await _refreshFromStore();
    _notify();
  }

  Future<Person> createPerson(String displayName) async {
    final person = Person(
      id: PersonId(newId()),
      displayName: displayName.trim(),
    );
    final created = await store.createPerson(person);
    people = await store.people();
    _notify();
    return created;
  }

  Future<void> renamePerson(PersonId personId, String displayName) async {
    final renamed = await store.renamePerson(personId, displayName.trim());
    people = await store.people();
    if (person?.id == personId) {
      person = renamed;
    }
    _notify();
  }

  /// Elapsed time derived from the committed start and the current clock, never
  /// from a local tap table.
  Duration elapsedFor(EventRecord event) {
    return clock.now().utc.difference(event.start.utc);
  }

  Future<void> onTapType(EventTypeId typeId) async {
    final currentPerson = person;
    if (currentPerson == null) {
      return;
    }
    EventType? type;
    for (final candidate in types) {
      if (candidate.id == typeId) {
        type = candidate;
        break;
      }
    }
    if (type == null) {
      return;
    }
    final requested = clock.now();
    final active = activeEventFor(typeId);
    if (type.kind == EventTypeKind.interval && active != null) {
      await _commit(
        EndEvent(
          operationId: OperationId(newId()),
          personId: currentPerson.id,
          requestedAt: requested.utc,
          eventId: active.id,
          end: requested,
          expectedRevision: active.revisionId,
        ),
        type,
        isEnd: true,
      );
      return;
    }
    await _commit(
      StartEvent(
        operationId: OperationId(newId()),
        personId: currentPerson.id,
        requestedAt: requested.utc,
        typeId: typeId,
        start: requested,
      ),
      type,
      isEnd: false,
    );
  }

  Future<void> retry() async {
    final operation = pendingOperation;
    if (operation == null) {
      return;
    }
    final type = _typeFor(operation);
    if (type == null) {
      return;
    }
    await _commit(
      operation,
      type,
      isEnd: operation is EndEvent,
      retrying: true,
    );
  }

  Future<void> _commit(
    DiaryOperation operation,
    EventType type, {
    required bool isEnd,
    bool retrying = false,
  }) async {
    pendingOperation = operation;
    receipt = retrying
        ? RetryPending(CircalogStrings.retryingReceipt(_operationTime(operation)))
        : const Saving();
    _notify();
    try {
      final result = await store.apply(operation);
      switch (result) {
        case Committed(:final event):
          await _refreshFromStore();
          if (isEnd) {
            lastClosed = event;
          }
          receipt = Saved(event: event, text: _savedText(event, type, isEnd));
          pendingOperation = null;
        case AlreadyApplied(:final event):
          await _refreshFromStore();
          if (isEnd) {
            lastClosed = event;
          }
          receipt = Saved(event: event, text: _savedText(event, type, isEnd));
          pendingOperation = null;
        case RevisionConflict():
          await _refreshFromStore();
          receipt = const Failed('This entry changed. Review history.');
          pendingOperation = null;
        case Rejected(:final issue):
          receipt = Failed(issue.message);
      }
    } catch (_) {
      receipt = Failed(
        isEnd
            ? CircalogStrings.endFailedReceipt(_operationTime(operation))
            : CircalogStrings.failedReceipt(_operationTime(operation)),
      );
    }
    _notify();
  }

  Future<void> _refreshFromStore() async {
    final currentPerson = person;
    if (currentPerson == null) {
      return;
    }
    final records = await store.history(currentPerson.id);
    final kindById = <String, EventTypeKind>{
      for (final type in types) type.id.value: type.kind,
    };
    final active = <EventRecord>[];
    EventRecord? closed;
    for (final event in records) {
      if (kindById[event.typeId.value] != EventTypeKind.interval) {
        continue;
      }
      if (event.end == null) {
        active.add(event);
      } else {
        closed ??= event;
      }
    }
    activeEvents = active;
    lastClosed = closed ?? lastClosed;
    await _refreshTypes();
  }

  Future<void> _refreshTypes() async {
    final currentPerson = person;
    if (currentPerson == null) {
      return;
    }
    final window = normalizeUsageWindowDays(store.settings.usageWindowDays);
    final fromUtc = clock
        .now()
        .utc
        .subtract(Duration(days: window));
    final counts = await store.usageCounts(currentPerson.id, fromUtc);
    types = rankTypes(await store.types(), counts);
  }

  EventType? _typeFor(DiaryOperation operation) {
    EventTypeId? typeId;
    EventId? eventId;
    switch (operation) {
      case StartEvent():
        typeId = operation.typeId;
      case EndEvent():
        eventId = operation.eventId;
      case CorrectStart():
        eventId = operation.eventId;
    }
    if (typeId != null) {
      for (final type in types) {
        if (type.id == typeId) {
          return type;
        }
      }
      return null;
    }
    if (eventId == null) {
      return null;
    }
    final candidates = <EventRecord>[
      ...activeEvents,
      ?lastClosed,
    ];
    for (final event in candidates) {
      if (event.id == eventId) {
        for (final type in types) {
          if (type.id == event.typeId) {
            return type;
          }
        }
      }
    }
    return null;
  }

  String _savedText(EventRecord event, EventType type, bool isEnd) {
    final personName = person?.displayName ?? '';
    final instant = isEnd ? event.end ?? event.start : event.start;
    final time = clockLabel(instant);
    return isEnd
        ? CircalogStrings.endedReceipt(personName, type.name, time)
        : CircalogStrings.savedReceipt(personName, type.name, time);
  }

  String _operationTime(DiaryOperation operation) {
    final instant = switch (operation) {
      StartEvent() => operation.start,
      EndEvent() => operation.end,
      CorrectStart() => operation.start,
    };
    return clockLabel(instant);
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
