import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/correction.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/interruption.dart';
import '../../domain/light.dart';
import '../../domain/operation.dart';
import '../../domain/person.dart';
import '../../domain/question.dart';
import '../../domain/stage.dart';

/// The shared editor draft. It owns an independent start and a fixed end, and
/// its save issues CorrectStart only for the start: no end field is ever
/// written. Tags, note, links and answers are saved after the entry exists;
/// a missing required answer never blocks the entry and leaves it Incomplete.
class EditorController extends ChangeNotifier {
  EditorController({
    required this.store,
    required this.event,
    required this.type,
    required this.person,
    required this.clock,
    GraphZone? zone,
  }) : zone = zone ?? _defaultEditorZone(clock, event),
       start = event.start,
       end = event.end,
       note = event.note,
       _initialNote = event.note,
       _initialStart = event.start;

  final LocalStore store;
  final EventRecord event;
  final EventType type;
  final Person person;
  final Clock clock;

  /// The local zone rules used to resolve edited wall-clock readings. System
  /// clocks derive real platform DST transitions; deterministic test clocks
  /// keep a fixed offset unless a zone is injected.
  final GraphZone zone;

  static GraphZone _defaultEditorZone(Clock clock, EventRecord event) {
    if (clock is SystemClock) {
      return platformLocalZone(aroundUtc: event.start.utc);
    }
    return GraphZone(
      offsetMinutes: event.start.offsetMinutes,
      zoneName: event.start.zoneName,
    );
  }

  Instant start;
  final Instant? end;
  DiaryIssue? issue;
  bool saving = false;
  EventRecord? updatedEvent;

  /// Occurrences waiting for an explicit first/second choice after a repeated
  /// local wall-clock reading was entered.
  List<LocalOccurrence> pendingStartOccurrences = const <LocalOccurrence>[];
  DateTime? pendingStartWallClock;
  bool _missingLocalTimeBlocked = false;

  String note;
  List<Tag> allTags = const <Tag>[];
  Set<TagId> selectedTagIds = <TagId>{};
  List<EventLinkDraft> links = <EventLinkDraft>[];
  List<Question> questions = const <Question>[];
  Map<QuestionId, String> answers = <QuestionId, String>{};
  bool detailsLoading = false;
  String? detailsError;

  /// Explicit stages loaded from the store and the person's unsaved drafts.
  /// There is deliberately no inferred sleepStart: an empty stage list means
  /// the night was recorded as a start and an end only.
  List<EventStage> stages = const <EventStage>[];
  final Map<StageKind, Instant> stageDrafts = <StageKind, Instant>{};
  Map<StageKind, Instant> _initialStageInstants = <StageKind, Instant>{};

  /// Gaps and the latest correction preview. Flags are shown, never repaired.
  List<Interruption> interruptions = const <Interruption>[];
  List<Observation> observations = const [];
  StreamSubscription<void>? _observationChanges;
  int _observationRequest = 0;
  bool _disposed = false;
  CorrectionPreview? correctionPreview;
  List<DiaryIssue> lastCorrectionIssues = const <DiaryIssue>[];

  List<DiaryIssue> get correctionFlags =>
      correctionPreview?.flags ?? const <DiaryIssue>[];

  late Instant _initialStart;
  late String _initialNote;
  Set<TagId> _initialTagIds = <TagId>{};
  List<EventLinkDraft> _initialLinks = <EventLinkDraft>[];
  Map<QuestionId, String> _initialAnswers = <QuestionId, String>{};

  EventRecord get current => updatedEvent ?? event;

  bool get changed =>
      start != _initialStart ||
      note != _initialNote ||
      _stagesChanged() ||
      !_sameTagIds(selectedTagIds, _initialTagIds) ||
      !_sameLinks(links, _initialLinks) ||
      !_sameAnswers(answers, _initialAnswers);

  bool get canSave => changed && issue == null && !saving && !detailsLoading;

  List<Tag> get selectedTags {
    final selected = <Tag>[
      for (final tag in allTags)
        if (selectedTagIds.contains(tag.id)) tag,
    ];
    return selected;
  }

  bool get hasMissingRequired {
    for (final question in questions) {
      if (question.required &&
          isAnswerMissing(question, answers[question.id])) {
        return true;
      }
    }
    return false;
  }

  Future<void> loadDetails() async {
    detailsLoading = true;
    detailsError = null;
    notifyListeners();
    try {
      allTags = await store.tags();
      final details = await store.detailsFor(current);
      note = current.note;
      _initialNote = note;
      selectedTagIds = <TagId>{for (final tag in details.tags) tag.id};
      _initialTagIds = <TagId>{...selectedTagIds};
      links = <EventLinkDraft>[
        for (final link in details.links)
          EventLinkDraft(label: link.label, url: link.url),
      ];
      _initialLinks = <EventLinkDraft>[...links];
      questions = await store.questions();
      answers = <QuestionId, String>{...details.answers};
      _initialAnswers = <QuestionId, String>{...answers};
      stages = await store.stagesFor(current.id);
      _initialStageInstants = <StageKind, Instant>{
        for (final stage in stages) stage.kind: stage.at,
      };
      stageDrafts.clear();
      interruptions = await store.interruptionsFor(current.id);
      _validate();
      if (_disposed) return;
      _observationChanges ??= store
          .observationChanges(person.id, event.id)
          .listen((_) => _loadObservations(live: true));
      await _loadObservations(live: false);
    } catch (_) {
      detailsError = CircalogStrings.detailsUnavailable;
    }
    detailsLoading = false;
    if (!_disposed) notifyListeners();
  }

  // Refresh only read-only rows. Reloading all details here would replace the unsaved note, answers, tags and stages. A slow snapshot must never displace a newer one.
  Future<void> _loadObservations({required bool live}) async {
    final request = ++_observationRequest;
    try {
      final rows = await store.observationsFor(person.id, eventId: event.id);
      if (_disposed || request != _observationRequest) return;
      final selected = store.settings.selectedPerson;
      if (selected != null && selected != person.id) return;
      observations = rows;
    } catch (_) {
      if (_disposed || request != _observationRequest) return;
      detailsError = CircalogStrings.detailsUnavailable;
    }
    if (live) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_observationChanges?.cancel());
    super.dispose();
  }

  final List<Instant> _undoStack = <Instant>[];
  final List<Instant> _redoStack = <Instant>[];
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  void _setStart(Instant next, {bool recordHistory = true}) {
    pendingStartOccurrences = const <LocalOccurrence>[];
    pendingStartWallClock = null;
    _missingLocalTimeBlocked = false;
    if (next == start) {
      // Revalidate so a previously flagged parse or order issue clears when the
      // person returns to the committed value.
      _validate();
      notifyListeners();
      return;
    }
    if (recordHistory) {
      _undoStack.add(start);
      _redoStack.clear();
    }
    start = next;
    _validate();
    notifyListeners();
  }

  /// Resolves an edited wall-clock reading with the real zone rules. A
  /// repeated local time waits for an explicit occurrence choice; a
  /// nonexistent local time is flagged and blocked without moving the draft.
  bool _applyWallStart(
    DateTime wallClock, {
    int? occurrence,
    bool recordHistory = true,
  }) {
    final wall = DateTime.utc(
      wallClock.year,
      wallClock.month,
      wallClock.day,
      wallClock.hour,
      wallClock.minute,
    );
    final resolution = resolveLocalWallClock(wall, zone);
    if (resolution.nonexistent) {
      pendingStartOccurrences = const <LocalOccurrence>[];
      pendingStartWallClock = null;
      _missingLocalTimeBlocked = true;
      issue = const DiaryIssue('start', CircalogStrings.missingLocalTime);
      correctionPreview = null;
      notifyListeners();
      return false;
    }
    if (resolution.ambiguous && occurrence == null) {
      pendingStartOccurrences = resolution.occurrences;
      pendingStartWallClock = wall;
      _missingLocalTimeBlocked = false;
      issue = const DiaryIssue('start', CircalogStrings.chooseOccurrence);
      correctionPreview = null;
      notifyListeners();
      return false;
    }
    final resolved = resolution.resolve(occurrence: occurrence);
    if (resolved == null) {
      issue = const DiaryIssue('start', CircalogStrings.chooseOccurrence);
      correctionPreview = null;
      notifyListeners();
      return false;
    }
    pendingStartOccurrences = const <LocalOccurrence>[];
    pendingStartWallClock = null;
    _missingLocalTimeBlocked = false;
    _setStart(resolved, recordHistory: recordHistory);
    return true;
  }

  void chooseStartOccurrence(int index) {
    final wall = pendingStartWallClock;
    if (wall == null) {
      return;
    }
    if (index < 0 || index >= pendingStartOccurrences.length) {
      return;
    }
    _applyWallStart(wall, occurrence: index);
  }

  /// Moves only the start draft by [minutes] while preserving its offset and
  /// zone. The end is never touched. Invalid order is flagged by [_validate]
  /// and disables Save instead of silently changing another endpoint.
  void nudgeStart(int minutes) {
    _setStart(
      Instant(
        utc: start.utc.add(Duration(minutes: minutes)),
        offsetMinutes: start.offsetMinutes,
        zoneName: start.zoneName,
      ),
    );
  }

  void undo() {
    if (_undoStack.isEmpty) {
      return;
    }
    final previous = _undoStack.removeLast();
    _redoStack.add(start);
    start = previous;
    pendingStartOccurrences = const <LocalOccurrence>[];
    pendingStartWallClock = null;
    _missingLocalTimeBlocked = false;
    _validate();
    notifyListeners();
  }

  void redo() {
    if (_redoStack.isEmpty) {
      return;
    }
    final next = _redoStack.removeLast();
    _undoStack.add(start);
    start = next;
    pendingStartOccurrences = const <LocalOccurrence>[];
    pendingStartWallClock = null;
    _missingLocalTimeBlocked = false;
    _validate();
    notifyListeners();
  }

  /// Changes only the draft's local date, preserving its time and the fixed
  /// end. An invalid resulting order is flagged, never silently repaired.
  void setStartWallDate(DateTime date) {
    final local = start.local;
    _applyWallStart(
      DateTime.utc(date.year, date.month, date.day, local.hour, local.minute),
    );
  }

  /// Changes only the draft's local time, preserving its date and the fixed
  /// end.
  void setStartWallTime(int hour, int minute) {
    final local = start.local;
    _applyWallStart(
      DateTime.utc(local.year, local.month, local.day, hour, minute),
    );
  }

  /// Sets only the date field to the clock's local date.
  void nowDateField() {
    final local = clock.now().local;
    setStartWallDate(DateTime.utc(local.year, local.month, local.day));
  }

  /// Sets only the time field to the clock's local time.
  void nowTimeField() {
    final local = clock.now().local;
    setStartWallTime(local.hour, local.minute);
  }

  /// [wallClock] carries the intended local reading in its year, month, day,
  /// hour and minute fields, resolved with the real zone rules.
  void setStartWallClock(DateTime wallClock, {int? occurrence}) {
    _applyWallStart(wallClock, occurrence: occurrence);
  }

  void setParseIssue(String message) {
    pendingStartOccurrences = const <LocalOccurrence>[];
    pendingStartWallClock = null;
    _missingLocalTimeBlocked = false;
    issue = DiaryIssue('start', message);
    notifyListeners();
  }

  /// The stage currently shown for [kind]: the unsaved draft first, then the
  /// committed observation. Null means no stage of that kind was recorded.
  Instant? stageFor(StageKind kind) {
    return stageDrafts[kind] ?? _initialStageInstants[kind];
  }

  /// Records a stage draft at the stated local reading. The offset and zone of
  /// the already stored stage are kept; a new stage uses the event start's
  /// metadata, so the instant is never guessed from the host time zone.
  void setStageWallClock(StageKind kind, DateTime wallClock) {
    final reference =
        _initialStageInstants[kind] ?? stageDrafts[kind] ?? event.start;
    final localAsUtc = DateTime.utc(
      wallClock.year,
      wallClock.month,
      wallClock.day,
      wallClock.hour,
      wallClock.minute,
    );
    stageDrafts[kind] = Instant(
      utc: localAsUtc.subtract(Duration(minutes: reference.offsetMinutes)),
      offsetMinutes: reference.offsetMinutes,
      zoneName: reference.zoneName,
    );
    _validate();
    notifyListeners();
  }

  void setStageParseIssue(StageKind kind) {
    issue = DiaryIssue(
      'stage',
      '${stageKindName(kind)}: ${CircalogStrings.stageFormat}',
    );
    notifyListeners();
  }

  void setNote(String value) {
    note = value;
    notifyListeners();
  }

  void toggleTag(TagId tagId) {
    if (!selectedTagIds.add(tagId)) {
      selectedTagIds.remove(tagId);
    }
    notifyListeners();
  }

  Future<void> addTag(String name) async {
    try {
      final tag = await store.ensureTag(name);
      allTags = await store.tags();
      selectedTagIds.add(tag.id);
      notifyListeners();
    } catch (_) {
      issue = const DiaryIssue('tag', CircalogStrings.tagNotSaved);
      notifyListeners();
    }
  }

  void addLink(EventLinkDraft draft) {
    links = <EventLinkDraft>[...links, draft];
    notifyListeners();
  }

  void removeLink(int index) {
    if (index < 0 || index >= links.length) {
      return;
    }
    links = <EventLinkDraft>[
      for (var i = 0; i < links.length; i++)
        if (i != index) links[i],
    ];
    notifyListeners();
  }

  void setAnswer(QuestionId questionId, String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      answers.remove(questionId);
    } else {
      answers[questionId] = value!;
    }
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
    issue = null;
    lastCorrectionIssues = const <DiaryIssue>[];
    notifyListeners();
    var currentEvent = current;
    try {
      if (start != _initialStart) {
        final result = await store.apply(
          CorrectStart(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            start: start,
            expectedRevision: currentEvent.revisionId,
            // Dated gaps are anchored to their own instants. The flag tells the
            // store this was an explicit decision, not an omission.
            anchorDatedGaps: interruptions.any(
              (gap) => gap.hasKnownPlacement,
            ),
          ),
        );
        if (result is Committed) {
          lastCorrectionIssues = result.issues;
        }
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      if (note != _initialNote) {
        final result = await store.apply(
          SetEventNote(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            note: note,
            expectedRevision: currentEvent.revisionId,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      for (final kind in StageKind.values) {
        if (!_stageChanged(kind)) {
          continue;
        }
        final result = await store.apply(
          SetStage(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            kind: kind,
            at: stageDrafts[kind]!,
            expectedRevision: currentEvent.revisionId,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      if (!_sameTagIds(selectedTagIds, _initialTagIds)) {
        final names = <String>[
          for (final tag in selectedTags) tag.name,
        ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        final result = await store.apply(
          SetEventTags(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            tagNames: names,
            expectedRevision: currentEvent.revisionId,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      if (!_sameLinks(links, _initialLinks)) {
        final result = await store.apply(
          SetEventLinks(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            links: links,
            expectedRevision: currentEvent.revisionId,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      for (final question in questions) {
        final value = answers[question.id];
        if (_sameAnswer(value, _initialAnswers[question.id])) {
          continue;
        }
        final result = await store.apply(
          AnswerQuestion(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            questionId: question.id,
            value: value,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      updatedEvent = currentEvent;
      _initialStart = start;
      _undoStack.clear();
      _redoStack.clear();
      _initialNote = note;
      _initialStageInstants = <StageKind, Instant>{
        ..._initialStageInstants,
        for (final entry in stageDrafts.entries) entry.key: entry.value,
      };
      stageDrafts.clear();
      stages = await store.stagesFor(currentEvent.id);
      _initialTagIds = <TagId>{...selectedTagIds};
      _initialLinks = <EventLinkDraft>[...links];
      _initialAnswers = <QuestionId, String>{...answers};
      saving = false;
      notifyListeners();
      return true;
    } catch (_) {
      issue = const DiaryIssue('store', CircalogStrings.changeNotSaved);
      saving = false;
      notifyListeners();
      return false;
    }
  }

  EventRecord? _committedEvent(CommitResult result) {
    return switch (result) {
      Committed(:final event) => event,
      AlreadyApplied(:final event) => event,
      _ => null,
    };
  }

  bool _stopAfterFailure(CommitResult result) {
    switch (result) {
      case RevisionConflict():
        issue = const DiaryIssue(
          'revision',
          CircalogStrings.changedElsewhere,
        );
        break;
      case Rejected(:final issue):
        this.issue = issue;
        break;
      case Committed():
      case AlreadyApplied():
        issue = const DiaryIssue('store', CircalogStrings.changeNotSaved);
        break;
    }
    saving = false;
    notifyListeners();
    return false;
  }
  bool _sameTagIds(Set<TagId> a, Set<TagId> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final id in a) {
      if (!b.contains(id)) {
        return false;
      }
    }
    return true;
  }

  bool _sameLinks(List<EventLinkDraft> a, List<EventLinkDraft> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i].label != b[i].label || a[i].url != b[i].url) {
        return false;
      }
    }
    return true;
  }

  bool _sameAnswers(Map<QuestionId, String> a, Map<QuestionId, String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }

  bool _sameAnswer(String? a, String? b) {
    return (a?.trim() ?? '') == (b?.trim() ?? '');
  }

  bool _stagesChanged() {
    for (final kind in StageKind.values) {
      if (_stageChanged(kind)) {
        return true;
      }
    }
    return false;
  }

  bool _stageChanged(StageKind kind) {
    final draft = stageDrafts[kind];
    // A blank field keeps the recorded stage; M3 has no delete-stage action.
    if (draft == null) {
      return false;
    }
    return _initialStageInstants[kind] != draft;
  }

  void _validate() {
    if (pendingStartOccurrences.isNotEmpty) {
      issue = const DiaryIssue('start', CircalogStrings.chooseOccurrence);
      correctionPreview = null;
      return;
    }
    if (_missingLocalTimeBlocked) {
      issue = const DiaryIssue('start', CircalogStrings.missingLocalTime);
      correctionPreview = null;
      return;
    }
    final fixedEnd = end;
    if (fixedEnd != null && !fixedEnd.utc.isAfter(start.utc)) {
      issue = const DiaryIssue('start', CircalogStrings.startBeforeEnd);
      correctionPreview = null;
      return;
    }
    final proposed = <EventStage>[];
    for (final kind in StageKind.values) {
      final instant = stageFor(kind);
      if (instant == null) {
        continue;
      }
      proposed.add(
        EventStage(
          id: StageId('draft-${kind.name}'),
          eventId: current.id,
          kind: kind,
          at: instant,
          source: StageSource.manual,
        ),
      );
    }
    issue = validateStageOrder(proposed, event: current);
    correctionPreview = planStartCorrection(
      event: current,
      newStart: start,
      interruptions: interruptions,
    );
  }
}
