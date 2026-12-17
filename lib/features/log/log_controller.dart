import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../data/reset_service.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/interruption.dart';
import '../../domain/light.dart';
import '../../domain/operation.dart';
import '../../domain/person.dart';
import '../../domain/question.dart';
import '../../domain/type_order.dart';
import '../../domain/undo.dart';
import '../../platform/haptics.dart';
import '../../platform/light_sensor.dart';
import '../light/light_capture.dart';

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

final class Undone extends LogReceipt {
  const Undone(this.text);

  final String text;
}

/// A committed note about an interruption or a resume. It has no Clickable
/// entry action because it does not start or end the sleep itself.
final class Noted extends LogReceipt {
  const Noted(this.text);

  final String text;
}

/// Keep the accepted operation and its receipt together until the store resolves it. Retry must not reconstruct an action from a possibly changed tile.
final class _LogWrite {
  _LogWrite({
    required this.operation,
    required this.label,
    required this.failure,
    required this.onSaved,
    this.promptType,
  });

  final DiaryOperation operation;
  final String label;
  final String failure;
  final LogReceipt Function(EventRecord) onSaved;
  final EventType? promptType;
  LogReceipt status = const Saving();
}

class _LastAction {
  _LastAction({
    required this.event,
    required this.kind,
    required this.atUtc,
  });

  final EventRecord event;
  final UndoActionKind kind;
  final DateTime atUtc;
}

/// Turns a tap into an idempotent operation, waits for the committed result and
/// then refreshes from the store. It never derives the active tile from a timer
/// or from a local tap table.
class LogController extends ChangeNotifier {
  LogController({
    required this.store,
    required this.clock,
    LightSensor Function()? lightSensor,
    this.haptics,
  }) : _capture = lightSensor == null ? null : LightCapture(store, clock, lightSensor);

  final LocalStore store;
  final Clock clock;
  final SaveHaptics? haptics;

  static const _lightSetting = 'auto_light';
  final LightCapture? _capture;
  bool saveHapticsEnabled = true;
  bool hapticsSettingNotSaved = false;
  bool? saveHapticsAvailable;
  bool _foreground = true;
  bool? _lightEnabled;
  bool get supportsLightSetting => _capture != null;
  bool get lightEnabled => _lightEnabled == true;
  bool lightSettingNotSaved = false;
  LightReading? receiptLight;
  bool lightNotSaved = false;
  OperationId? _receiptOperation;

  bool _ownsReceipt(DiaryOperation operation) =>
      !_disposed &&
      person?.id == operation.personId &&
      _receiptOperation == operation.operationId;

  void setLightEnabled(bool enabled) {
    if (!enabled) _capture?.cancelAll();
    try {
      store.settings.write(_lightSetting, enabled ? '1' : '0');
      _lightEnabled = enabled;
      lightSettingNotSaved = false;
    } catch (_) {
      // Fail closed on this device for the session, even if persisting an opt-out failed.
      _lightEnabled = false;
      lightSettingNotSaved = true;
    }
    _notify();
  }

  void setForeground(bool active) {
    _foreground = active;
    if (!active) _capture?.cancelAll();
  }

  /// Persists the optional save-haptics preference. A failed write keeps the
  /// last durable value and reports the failure instead of pretending it saved.
  bool setSaveHapticsEnabled(bool enabled) {
    final previous = saveHapticsEnabled;
    try {
      store.settings.saveHaptics = enabled;
      saveHapticsEnabled = enabled;
      hapticsSettingNotSaved = false;
      _notify();
      return true;
    } catch (_) {
      saveHapticsEnabled = previous;
      hapticsSettingNotSaved = true;
      _notify();
      return false;
    }
  }

  /// Probes the injected adapter for the More settings surface. The persisted
  /// preference stays untouched; an unavailable platform simply shows the
  /// preference as unavailable and disabled instead of presenting a no-op on.
  Future<void> refreshSaveHapticsAvailability() async {
    final adapter = haptics;
    if (adapter == null) {
      saveHapticsAvailable = false;
      _notify();
      return;
    }
    try {
      saveHapticsAvailable =
          (await adapter.capability()) == SaveHapticCapability.available;
    } catch (_) {
      saveHapticsAvailable = false;
    }
    _notify();
  }

  /// Confirms one committed save only when the preference is on and the
  /// adapter reports a usable capability. Capability and channel failures are
  /// absorbed because optional feedback must never disturb a saved entry.
  Future<void> _confirmSaveHaptic() async {
    final adapter = haptics;
    if (adapter == null || !saveHapticsEnabled || _disposed) {
      return;
    }
    try {
      final capability = await adapter.capability();
      if (capability != SaveHapticCapability.available ||
          !saveHapticsEnabled ||
          _disposed) {
        return;
      }
      await adapter.confirmSave();
    } catch (_) {
      // Optional feedback is best-effort after durable success.
    }
  }

  Future<CommitResult> _applyLogOperation(
    DiaryOperation operation,
    bool retrying,
  ) async {
    // apply() may enter SQLite synchronously. Queue it now so capture dispatches readOnce on this tap's stack, without waiting for a sensor reply before saving.
    final commit = Future<CommitResult>.microtask(() => store.apply(operation));
    if (!retrying && !_disposed && _foreground && lightEnabled &&
        (operation is StartEvent || operation is EndEvent || operation is EndAtWake ||
         operation is StartInterruption || operation is ResumeSleep)) {
      unawaited(_capture?.capture(operation, commit, (reading) {
        if (!_ownsReceipt(operation)) return;
        receiptLight = reading;
        lightNotSaved = reading == null;
        _notify();
      }));
    }
    final result = await commit;
    // The selected person controls presentation, never whether a write can be recovered.
    if (result is! Rejected && !_disposed && person?.id == operation.personId) {
      await _refreshFromStore();
    }
    return result;
  }

  Person? person;
  List<Person> people = const <Person>[];
  // One owner label across diary views. Never persist a disambiguator as a rename.
  String ownerLabel(Person owner) => people.any((other) =>
    other.id != owner.id && other.displayName.trim().toLowerCase() == owner.displayName.trim().toLowerCase())
    ? '${owner.displayName} · ${owner.id.value}' : owner.displayName;
  Person? get displayedPerson {
    final owner = person;
    if (owner == null) return null;
    final label = ownerLabel(owner);
    return label == owner.displayName ? owner : Person(id: owner.id, displayName: label);
  }
  List<EventType> types = const <EventType>[];
  List<EventRecord> activeEvents = const <EventRecord>[];

  /// The most recent committed entries for the selected person, newest first.
  /// The wide Log shows them beside the tiles; narrow Log ignores them.
  List<EventRecord> recentEvents = const <EventRecord>[];
  final _writes = <PersonId, _LogWrite>{};
  _LogWrite? get _pending => _writes[person?.id];
  DiaryOperation? get pendingOperation => _pending?.operation;
  String? get pendingLabel => _pending?.label;
  LogReceipt? _receipt;
  LogReceipt? get receipt => _pending?.status ?? _receipt;
  bool get canSubmit => _pending == null && pendingUndoDifference == null;
  bool get isSaving => receipt is Saving || receipt is RetryPending;
  bool needsRetry(PersonId id) => _writes[id]?.status is Failed;
  EventRecord? lastClosed;
  final List<QuestionPrompt> _promptQueue = <QuestionPrompt>[];
  Map<EventId, List<Interruption>> _interruptions =
      <EventId, List<Interruption>>{};
  bool isLoading = false;
  String? loadError;

  QuestionPrompt? get pendingPrompt =>
      _promptQueue.isEmpty ? null : _promptQueue.first;

  _LastAction? _lastAction;
  String? pendingUndoDifference;
  UndoActionKind? _pendingUndoKind;
  EventRecord? _pendingUndoCurrent;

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
      if (_capture != null && _lightEnabled == null) {
        try {
          _lightEnabled = (store.settings.read(_lightSetting) ?? '1') == '1';
        } catch (_) {
          _lightEnabled = false;
          lightSettingNotSaved = true;
        }
      }
      try {
        saveHapticsEnabled = store.settings.saveHaptics;
        hapticsSettingNotSaved = false;
      } catch (_) {
        saveHapticsEnabled = false;
        hapticsSettingNotSaved = true;
      }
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
    _clearPresentation();
    await _refreshFromStore();
    _notify();
  }

  Future<void> refreshAfterExchange({ResetRequest? reset}) async {
    if (reset is FullLocalReset) {
      _capture?.cancelAll();
      _writes.clear();
      _lightEnabled = null;
    } else if (reset is ResetPersonOnDevice) {
      _capture?.cancelAll(person: reset.id);
      _writes.remove(reset.id);
    }
    person = null;
    people = const [];
    types = const [];
    _clearPresentation();
    await load();
  }

  void _clearPresentation() {
    _receipt = null;
    _receiptOperation = pendingOperation?.operationId;
    receiptLight = null;
    lightNotSaved = false;
    lastClosed = null;
    _promptQueue.clear();
    _lastAction = null;
    pendingUndoDifference = null;
    _pendingUndoCurrent = null;
    _pendingUndoKind = null;
    activeEvents = const <EventRecord>[];
    recentEvents = const [];
    _interruptions = <EventId, List<Interruption>>{};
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

  /// Ends a specific active event by its ID. With two independent starts the
  /// caller chooses which one ends; the other remains open.
  Future<void> endActive(EventId eventId) async {
    final event = _activeById(eventId);
    if (event == null) {
      return;
    }
    final type = _typeForEvent(event);
    if (type == null) {
      return;
    }
    final at = clock.now();
    await _commit(
      EndEvent(
        operationId: OperationId(newId()),
        personId: person!.id,
        requestedAt: at.utc,
        eventId: event.id,
        end: at,
        expectedRevision: event.revisionId,
      ),
      type,
      isEnd: true,
    );
  }

  /// Marks the selected active sleep as interrupted now.
  Future<void> startInterruption(EventId eventId) async {
    final event = _activeById(eventId);
    if (event == null) {
      return;
    }
    final at = clock.now();
    final operation = StartInterruption(
      operationId: OperationId(newId()),
      personId: person!.id,
      requestedAt: at.utc,
      eventId: event.id,
      start: at,
      expectedRevision: event.revisionId,
    );
    await _commitInterruption(
      operation,
      () => CircalogStrings.interruptionStarted(clockLabel(at)),
    );
  }

  /// Resumes sleep by closing the selected open interruption at the clock's
  /// current instant.
  Future<void> resumeSleep(
    EventId eventId,
    InterruptionId interruptionId,
  ) async {
    final event = _activeById(eventId);
    if (event == null) {
      return;
    }
    final at = clock.now();
    final operation = ResumeSleep(
      operationId: OperationId(newId()),
      personId: person!.id,
      requestedAt: at.utc,
      eventId: event.id,
      interruptionId: interruptionId,
      end: at,
      expectedRevision: event.revisionId,
    );
    await _commitInterruption(
      operation,
      () => CircalogStrings.interruptionResumed(clockLabel(at)),
    );
  }

  /// Closes the night and every open interruption at the wake instant. No
  /// resume is invented and the selected event is ended by its ID.
  Future<void> endAtWake(EventId eventId) async {
    final event = _activeById(eventId);
    if (event == null) {
      return;
    }
    final at = clock.now();
    final operation = EndAtWake(
      operationId: OperationId(newId()),
      personId: person!.id,
      requestedAt: at.utc,
      eventId: event.id,
      wake: at,
      expectedRevision: event.revisionId,
    );
    final time = clockLabel(at);
    await _submit(_LogWrite(
      operation: operation,
      label: CircalogStrings.endAtWake,
      failure: CircalogStrings.endFailedReceipt(time),
      onSaved: (saved) {
        lastClosed = saved;
        return Saved(
          event: saved,
          text: CircalogStrings.endedAtWakeReceipt(
            person!.displayName, _typeNameFor(saved.typeId), time,
          ),
        );
      },
    ));
  }

  /// Adds a dated interruption selected by the person.
  Future<void> addInterruption(
    EventId eventId, {
    required Instant start,
    required Instant end,
  }) async {
    final event = _activeById(eventId);
    if (event == null) {
      return;
    }
    final operation = AddInterruption.known(
      operationId: OperationId(newId()),
      personId: person!.id,
      requestedAt: clock.now().utc,
      eventId: event.id,
      start: start,
      end: end,
      expectedRevision: event.revisionId,
    );
    await _commitInterruption(
      operation,
      () => CircalogStrings.interruptionSaved(
        clockLabel(start),
        clockLabel(end),
      ),
    );
  }

  /// Adds "about N min" without inventing where the gap belongs.
  Future<void> addUnknownInterruption(EventId eventId, int minutes) async {
    final event = _activeById(eventId);
    if (event == null) {
      return;
    }
    final operation = AddInterruption.unknown(
      operationId: OperationId(newId()),
      personId: person!.id,
      requestedAt: clock.now().utc,
      eventId: event.id,
      durationMinutes: minutes,
      expectedRevision: event.revisionId,
    );
    await _commitInterruption(
      operation,
      () => CircalogStrings.interruptionUnknownSaved(minutes),
    );
  }

  /// Dated gaps for [event], ordered by start; unknown placements follow.
  List<Interruption> interruptionsFor(EventRecord event) {
    return _interruptions[event.id] ?? const <Interruption>[];
  }

  /// Sleep elapsed after the known gaps are cut out. Unknown placements are
  /// kept separate by [uncertainDurationFor].
  Duration sleepDurationFor(EventRecord event) {
    return interruptedElapsed(elapsedFor(event), interruptionsFor(event));
  }

  Duration uncertainDurationFor(EventRecord event) {
    return uncertainInterruptionTotal(interruptionsFor(event));
  }

  EventRecord? _activeById(EventId eventId) {
    for (final event in activeEvents) {
      if (event.id == eventId) {
        return event;
      }
    }
    return null;
  }

  Future<void> _commitInterruption(
    DiaryOperation operation,
    String Function() savedText,
  ) {
    return _submit(_LogWrite(
      operation: operation,
      label: switch (operation) {
        StartInterruption() => CircalogStrings.startInterruption,
        ResumeSleep() => CircalogStrings.resumeSleep,
        _ => CircalogStrings.addInterruption,
      },
      failure: CircalogStrings.interruptionNotSaved(_operationTime(operation)),
      onSaved: (_) => Noted(savedText()),
    ));
  }

  Future<void> _commit(
    DiaryOperation operation,
    EventType type, {
    required bool isEnd,
  }) {
    final time = _operationTime(operation);
    return _submit(_LogWrite(
      operation: operation,
      label: isEnd ? CircalogStrings.endType(type.name) : type.name,
      failure: isEnd
          ? CircalogStrings.endFailedReceipt(time)
          : CircalogStrings.failedReceipt(time),
      onSaved: (event) {
        if (isEnd) lastClosed = event;
        _rememberLastAction(operation, event);
        return Saved(event: event, text: _savedText(event, type, isEnd));
      },
      promptType: type,
    ));
  }

  Future<void> retry() async {
    final write = _pending;
    if (write == null || write.status is! Failed) return;
    await _submit(write, retrying: true);
  }

  Future<void> _submit(_LogWrite write, {bool retrying = false}) async {
    final operation = write.operation;
    if (_disposed || person?.id != operation.personId) return;
    // Claim the slot before notifying listeners or yielding to SQLite. Only Retry may reuse it; optional readings do not hold it.
    if (!retrying && !canSubmit) return;
    _writes[operation.personId] = write;
    _receipt = null;
    _receiptOperation = operation.operationId;
    receiptLight = null;
    lightNotSaved = false;
    if (retrying) {
      final time = _operationTime(operation);
      write.status = RetryPending(
        time.isEmpty ? CircalogStrings.retrying : CircalogStrings.retryingReceipt(time),
      );
    }
    _notify();
    CommitResult? result;
    try {
      result = await _applyLogOperation(operation, retrying);
    } catch (_) {
      // The store may have committed before losing the acknowledgement. Reuse its idempotency key even if this profile is no longer visible.
    }
    if (_writes[operation.personId] != write) return;
    if (result == null || result is Rejected && result.issue.field == 'store') {
      write.status = Failed(write.failure);
      _notify();
      return;
    }
    // Validation refusals need corrected input, not a retry of the same invalid operation.
    _writes.remove(operation.personId);
    if (!_ownsReceipt(operation)) return;
    switch (result) {
      case Committed(:final event):
      case AlreadyApplied(:final event):
        final saved = write.onSaved(event);
        _receipt = saved;
        _notify();
        // The receipt's live region carries the single screen-reader
        // announcement. Optional haptics are a separate channel and fire only
        // here, after durable commit, never for draft, rejection or failure.
        await _confirmSaveHaptic();
        final type = write.promptType;
        if (saved is Saved && type != null && _ownsReceipt(operation)) {
          try {
            await _queuePrompts(operation, event, type);
          } catch (_) {
            // Optional questions must never turn a confirmed entry into a second save attempt.
            if (!_ownsReceipt(operation)) return;
            _receipt = Saved(event: event, text: '${saved.text} · ${CircalogStrings.detailsUnavailable}');
            _notify();
          }
        }
        return;
      case RevisionConflict():
        _receipt = const Failed(CircalogStrings.changedElsewhere);
      case Rejected(:final issue):
        _receipt = Failed(issue.message);
    }
    _notify();
  }

  Future<void> _refreshFromStore() async {
    final currentPerson = person;
    if (currentPerson == null) {
      return;
    }
    final records = await store.history(currentPerson.id);
    if (_disposed || person?.id != currentPerson.id) return;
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
    // An answer advances the revision just like an edit. Both Edit on the receipt and End on the tile must use the committed version.
    final saved = _receipt;
    if (saved is Saved) {
      final current = records.where((row) => row.id == saved.eventId).firstOrNull;
      _receipt = current == null ? null : Saved(event: current, text: saved.text);
    }
    recentEvents = records.take(5).toList(growable: false);
    lastClosed = closed ?? lastClosed;
    final interruptions = <EventId, List<Interruption>>{};
    for (final event in active) {
      interruptions[event.id] = await store.interruptionsFor(event.id);
    }
    if (lastClosed != null) {
      interruptions[lastClosed!.id] = await store.interruptionsFor(
        lastClosed!.id,
      );
    }
    if (_disposed || person?.id != currentPerson.id) return;
    _interruptions = interruptions;
    await _refreshTypes();
  }

  Future<void> _queuePrompts(
    DiaryOperation operation,
    EventRecord event,
    EventType type,
  ) async {
    final currentPerson = person;
    if (currentPerson == null) {
      return;
    }
    final prompts = <QuestionPrompt>[];
    if (operation is StartEvent) {
      final previous = await store.previousEventFor(
        currentPerson.id,
        event.typeId,
        event.start,
      );
      if (previous != null) {
        final due = await store.dueQuestionsFor(currentPerson.id, previous);
        final nextStart = due
            .where((question) => question.askTiming == AskTiming.nextStart)
            .toList();
        if (nextStart.isNotEmpty) {
          prompts.add(
            QuestionPrompt(
              event: previous,
              questions: nextStart,
              title: CircalogStrings.previousEntryQuestions(type.name),
              subtitle: CircalogStrings.promptEntryLine(
                type.name,
                dateLabel(previous.start),
                clockLabel(previous.start),
              ),
            ),
          );
        }
      }
    }
    final dueCurrent = (await store.dueQuestionsFor(
      currentPerson.id,
      event,
    )).where((question) => question.askTiming != AskTiming.nextStart).toList();
    if (dueCurrent.isNotEmpty) {
      prompts.add(
        QuestionPrompt(
          event: event,
          questions: dueCurrent,
          title: CircalogStrings.answerQuestions,
          subtitle: CircalogStrings.promptEntryLine(
            type.name,
            dateLabel(event.start),
            clockLabel(event.start),
          ),
        ),
      );
    }
    if (!_ownsReceipt(operation)) return;
    _promptQueue.addAll(prompts);
    _notify();
  }

  /// Saves every answer from the open prompt, then advances to the next prompt.
  /// A blank answer clears that answer. The entry was saved before this call.
  Future<void> submitPrompt(Map<QuestionId, String?> answers) async {
    final prompt = pendingPrompt;
    final currentPerson = person;
    if (prompt == null || currentPerson == null) {
      return;
    }
    for (final question in prompt.questions) {
      if (!answers.containsKey(question.id)) {
        continue;
      }
      await store.apply(
        AnswerQuestion(
          operationId: OperationId(newId()),
          personId: currentPerson.id,
          requestedAt: clock.now().utc,
          eventId: prompt.event.id,
          questionId: question.id,
          value: answers[question.id],
        ),
      );
    }
    if (pendingPrompt != prompt) return;
    _promptQueue.removeAt(0);
    await _refreshFromStore();
    _notify();
  }

  void skipPrompt() {
    if (_promptQueue.isEmpty) {
      return;
    }
    _promptQueue.removeAt(0);
    _notify();
  }

  void _rememberLastAction(DiaryOperation operation, EventRecord event) {
    if (operation is StartEvent) {
      _lastAction = _LastAction(
        event: event,
        kind: UndoActionKind.start,
        atUtc: operation.requestedAt,
      );
    } else if (operation is EndEvent) {
      _lastAction = _LastAction(
        event: event,
        kind: UndoActionKind.end,
        atUtc: operation.requestedAt,
      );
    }
  }

  /// Evaluates the configurable Undo window against committed state. It never
  /// writes when the entry changed; [pendingUndoDifference] must be shown and
  /// [confirmUndo] called first.
  Future<void> undoLastStep() async {
    if (!canSubmit) return;
    final action = _lastAction;
    if (action == null) {
      _receipt = const Failed(CircalogStrings.nothingToUndo);
      _notify();
      return;
    }
    final current = await store.eventById(action.event.id);
    if (!canSubmit || !identical(action, _lastAction)) return;
    if (current == null) {
      _receipt = const Failed(CircalogStrings.nothingToUndo);
      _notify();
      return;
    }
    final decision = evaluateUndo(
      savedEvent: action.event,
      currentEvent: current,
      kind: action.kind,
      actionAtUtc: action.atUtc,
      nowUtc: clock.now().utc,
      windowMinutes: store.settings.undoWindowMinutes,
    );
    switch (decision) {
      case UndoExpired(:final windowMinutes):
        _receipt = Failed(CircalogStrings.undoExpired(windowMinutes));
      case UndoBlocked(:final reason):
        _receipt = Failed(reason);
      case UndoAvailable(:final requiresConfirmation, :final difference):
        if (requiresConfirmation) {
          _pendingUndoCurrent = current;
          _pendingUndoKind = action.kind;
          pendingUndoDifference = difference;
          _notify();
          return;
        }
        await _writeUndo(current, action.kind);
        return;
    }
    _notify();
  }

  Future<void> confirmUndo() async {
    final current = _pendingUndoCurrent;
    final kind = _pendingUndoKind;
    pendingUndoDifference = null;
    _pendingUndoCurrent = null;
    _pendingUndoKind = null;
    if (current == null || kind == null) {
      return;
    }
    await _writeUndo(current, kind);
  }

  void cancelUndo() {
    pendingUndoDifference = null;
    _pendingUndoCurrent = null;
    _pendingUndoKind = null;
    _notify();
  }

  Future<void> _writeUndo(EventRecord current, UndoActionKind kind) async {
    final currentPerson = person;
    if (currentPerson == null) {
      return;
    }
    final operation = kind == UndoActionKind.end
        ? UndoEnd(
            operationId: OperationId(newId()),
            personId: currentPerson.id,
            requestedAt: clock.now().utc,
            eventId: current.id,
            expectedRevision: current.revisionId,
          )
        : UndoStart(
            operationId: OperationId(newId()),
            personId: currentPerson.id,
            requestedAt: clock.now().utc,
            eventId: current.id,
            expectedRevision: current.revisionId,
          );
    await _submit(_LogWrite(
      operation: operation,
      label: '${CircalogStrings.undo} ${_typeNameFor(current.typeId)}',
      failure: CircalogStrings.notSavedNoTime,
      onSaved: (event) {
        _lastAction = null;
        _promptQueue.clear();
        final typeName = _typeNameFor(event.typeId);
        return Undone(
          kind == UndoActionKind.end
              ? CircalogStrings.undoEnded(typeName)
              : CircalogStrings.undoStarted(typeName),
        );
      },
    ));
  }

  String _typeNameFor(EventTypeId typeId) {
    for (final type in types) {
      if (type.id == typeId) {
        return type.name;
      }
    }
    return 'entry';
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

  EventType? _typeForEvent(EventRecord event) {
    for (final type in types) {
      if (type.id == event.typeId) {
        return type;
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
      CreateEvent() => operation.start,
      StartEvent() => operation.start,
      EndEvent() => operation.end,
      CorrectStart() => operation.start,
      SetStage() => operation.at,
      EndAtWake() => operation.wake,
      AddInterruption() => operation.start,
      StartInterruption() => operation.start,
      ResumeSleep() => operation.end,
      LinkSessions() => null,
      UnlinkSessions() => null,
      SetEventNote() => null,
      SetEventTags() => null,
      SetEventLinks() => null,
      AnswerQuestion() => null,
      UndoEnd() => null,
      UndoStart() => null,
      DeleteEvent() => null,
      RestoreEvent() => null,
    };
    return instant == null ? '' : clockLabel(instant);
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _capture?.cancelAll();
    super.dispose();
  }
}
