import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/interruption.dart';
import '../../domain/operation.dart';
import '../../domain/person.dart';
import '../../domain/question.dart';
import '../../domain/stage.dart';
import '../editor/editor_controller.dart';
import 'graph_painter.dart';

/// A dated draft opened on the plot or through + Add. An interval starts with a
/// one-hour suggestion; an instant has no end.
/// Occurrence guard for one draft endpoint. `chosenIndex == null` means the
/// repeated local wall time is still unresolved and blocks saving; a chosen
/// index is valid only for this endpoint while its wall value is unchanged.
final class DraftOccurrenceState {
  const DraftOccurrenceState({
    required this.isEnd,
    required this.wallClock,
    required this.occurrences,
    this.chosenIndex,
  });

  final bool isEnd;
  final DateTime wallClock;
  final List<LocalOccurrence> occurrences;
  final int? chosenIndex;

  bool get unresolved => chosenIndex == null;
}

final class GraphDraft {
  const GraphDraft({
    required this.operationId,
    required this.requestedAt,
    required this.typeId,
    required this.start,
    this.end,
  });

  /// Stable operation identity for the whole draft. Retries and replays after
  /// an uncertain acknowledgement reuse it, so the store returns the original
  /// event instead of creating a duplicate.
  final OperationId operationId;
  final DateTime requestedAt;
  final EventTypeId typeId;
  final Instant start;
  final Instant? end;

  GraphDraft copyWith({
    EventTypeId? typeId,
    Instant? start,
    Instant? end,
    bool clearEnd = false,
  }) {
    return GraphDraft(
      operationId: operationId,
      requestedAt: requestedAt,
      typeId: typeId ?? this.typeId,
      start: start ?? this.start,
      end: clearEnd ? null : (end ?? this.end),
    );
  }
}

/// Owns the graph's range, filters, selection, zoom, pan, drafts and saved
/// personal view. It always reloads from committed store state; the plot and
/// the List read the same [model] and [geometryFor] results.
class GraphController extends ChangeNotifier {
  GraphController({
    required this.store,
    required this.person,
    required this.types,
    required this.clock,
    GraphZone? zone,
    int dayCount = 7,
    GraphWindowMode initialMode = GraphWindowMode.noon,
  }) : _dayCount = dayCount < 1 ? 1 : dayCount {
    final now = clock.now();
    final local = now.local;
    final today = DateTime.utc(local.year, local.month, local.day);
    _zone =
        zone ??
        (clock is SystemClock
            ? platformLocalZone(aroundUtc: now.utc)
            : GraphZone(
                offsetMinutes: now.offsetMinutes,
                zoneName: now.zoneName,
              ));
    _window = _makeWindow(
      startDate: DateTime.utc(
        today.year,
        today.month,
        today.day - (_dayCount - 1),
      ),
      mode: initialMode,
      hour: 12,
      minute: 0,
    );
  }

  final LocalStore store;
  final Person person;
  List<EventType> types;
  final Clock clock;

  final int _dayCount;
  late GraphZone _zone;
  late GraphWindow _window;
  GraphWindowMode _boundaryMode = GraphWindowMode.noon;
  int _boundaryHour = 12;
  int _boundaryMinute = 0;

  bool loading = true;
  String? error;
  bool listMode = false;
  double zoom = 1;
  double pan = 0;

  GraphFilters filters = const GraphFilters();
  GraphView view = const GraphView();
  List<Tag> tags = const <Tag>[];
  EventId? selectedId;
  GraphModel? _model;
  EditorController? _editor;
  EditorController? get editor => _editor;
  GraphDraft? draft;
  String? draftIssue;
  DraftOccurrenceState? draftStartOccurrence;
  DraftOccurrenceState? draftEndOccurrence;
  bool draftStartMissing = false;
  bool draftEndMissing = false;
  bool get draftStartNeedsOccurrence =>
      draftStartOccurrence != null && draftStartOccurrence!.unresolved;
  bool get draftEndNeedsOccurrence =>
      draftEndOccurrence != null && draftEndOccurrence!.unresolved;
  bool get draftHasUnresolvedOccurrence =>
      draftStartNeedsOccurrence || draftEndNeedsOccurrence;
  DateTime? selectedDate;
  int? selectedHour;
  int? selectedMinute;

  final List<String> _actions = <String>[];
  List<String> get actionLog => List<String>.unmodifiable(_actions);
  void clearActionLog() => _actions.clear();

  final Map<EventTypeId, String> _typeNames = <EventTypeId, String>{};
  final Map<EventTypeId, EventTypeKind> _typeKinds =
      <EventTypeId, EventTypeKind>{};
  final Set<EventTypeId> _dayMilestoneTypes = <EventTypeId>{};
  final Map<EventId, List<Interruption>> _interruptions =
      <EventId, List<Interruption>>{};
  final Map<EventId, List<EventStage>> _stages =
      <EventId, List<EventStage>>{};
  final Map<EventId, Set<String>> _tags = <EventId, Set<String>>{};
  final Map<EventId, Map<QuestionId, String>> _answers =
      <EventId, Map<QuestionId, String>>{};

  GraphWindow get window => _window;
  GraphZone get zone => _zone;
  GraphWindowMode get boundaryMode => _boundaryMode;
  int get boundaryHour => _boundaryHour;
  int get boundaryMinute => _boundaryMinute;
  int get dayCount => _dayCount;
  GraphModel get model {
    final existing = _model;
    if (existing != null) {
      return existing;
    }
    final empty = buildGraph(
      const <EventRecord>[],
      _window,
      filters,
      typeNames: _typeNames,
      typeKinds: _typeKinds,
      dayMilestoneTypes: _dayMilestoneTypes,
    );
    _model = empty;
    return empty;
  }

  List<EventRecord> get records => model.records;
  EventRecord? get selectedRecord {
    final id = selectedId;
    return id == null ? null : model.recordFor(id);
  }

  EventType? typeFor(EventTypeId typeId) {
    for (final type in types) {
      if (type.id == typeId) {
        return type;
      }
    }
    return null;
  }

  String get viewSettingKey => 'graph_view_${person.id.value}';

  /// The text shown in the graph header, for example `11 Dec – 17 Dec`.
  String get rangeLabel {
    final start = _window.dateAt(0);
    final end = _window.dateAt(_window.dayCount - 1);
    return '${shortDateLabel(start)} – ${shortDateLabel(end)}';
  }

  GraphWindow _makeWindow({
    required DateTime startDate,
    required GraphWindowMode mode,
    required int hour,
    required int minute,
  }) {
    switch (mode) {
      case GraphWindowMode.noon:
        return GraphWindow.noon(
          startDate: startDate,
          dayCount: _dayCount,
          zone: _zone,
        );
      case GraphWindowMode.midnight:
        return GraphWindow.midnight(
          startDate: startDate,
          dayCount: _dayCount,
          zone: _zone,
        );
      case GraphWindowMode.custom:
        return GraphWindow.custom(
          startDate: startDate,
          dayCount: _dayCount,
          zone: _zone,
          boundaryHour: hour,
          boundaryMinute: minute,
        );
    }
  }

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      types = await store.types();
      tags = await store.tags();
      _typeNames.clear();
      _typeKinds.clear();
      _dayMilestoneTypes.clear();
      for (final type in types) {
        _typeNames[type.id] = type.name;
        _typeKinds[type.id] = type.kind;
        if (type.isDayMilestone) {
          _dayMilestoneTypes.add(type.id);
        }
      }
      final events = await store.eventsInRange(
        person.id,
        _window.rangeStartUtc,
        _window.rangeEndUtc,
      );
      _lastLoadedEvents
        ..clear()
        ..addAll(events);
      _interruptions.clear();
      _stages.clear();
      _tags.clear();
      _answers.clear();
      for (final event in events) {
        _interruptions[event.id] = await store.interruptionsFor(event.id);
        _stages[event.id] = await store.stagesFor(event.id);
        final details = await store.detailsFor(event);
        _tags[event.id] = <String>{for (final tag in details.tags) tag.name};
        _answers[event.id] = <QuestionId, String>{...details.answers};
      }
      _loadView();
      _rebuildModel();
      final currentSelection = selectedId;
      if (currentSelection != null &&
          !model.eventIds.contains(currentSelection)) {
        selectEvent(null);
      }
      loading = false;
      notifyListeners();
    } catch (_) {
      loading = false;
      error = 'The local diary could not be opened.';
      notifyListeners();
    }
  }

  final List<EventRecord> _lastLoadedEvents = <EventRecord>[];

  void _rebuildModel() {
    final effectiveFilters = view.highlightTag.isEmpty
        ? filters
        : filters.copyWith(
            highlightTags: <String>{
              ...filters.highlightTags,
              view.highlightTag,
            },
          );
    _model = buildGraph(
      _lastLoadedEvents,
      _window,
      effectiveFilters,
      interruptionsByEvent: _interruptions,
      stagesByEvent: _stages,
      tagsByEvent: _tags,
      answersByEvent: _answers,
      typeNames: _typeNames,
      typeKinds: _typeKinds,
      dayMilestoneTypes: _dayMilestoneTypes,
    );
  }

  /// Reloads after a range, boundary, filter or save change from committed
  /// store state, including the details the plot and List share.
  Future<void> refresh() async {
    try {
      final events = await store.eventsInRange(
        person.id,
        _window.rangeStartUtc,
        _window.rangeEndUtc,
      );
      tags = await store.tags();
      _lastLoadedEvents
        ..clear()
        ..addAll(events);
      _interruptions.clear();
      _stages.clear();
      _tags.clear();
      _answers.clear();
      for (final event in _lastLoadedEvents) {
        _interruptions[event.id] = await store.interruptionsFor(event.id);
        _stages[event.id] = await store.stagesFor(event.id);
        final details = await store.detailsFor(event);
        _tags[event.id] = <String>{for (final tag in details.tags) tag.name};
        _answers[event.id] = <QuestionId, String>{...details.answers};
      }
      _rebuildModel();
      final currentSelection = selectedId;
      if (currentSelection != null &&
          !model.eventIds.contains(currentSelection)) {
        selectedId = null;
      }
      notifyListeners();
    } catch (_) {
      error = 'The local diary could not be opened.';
      notifyListeners();
    }
  }

  void _loadView() {
    final raw = store.settings.read(viewSettingKey);
    if (raw == null || raw.isEmpty) {
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        view = GraphView.fromJson(decoded);
      } else if (decoded is Map) {
        view = GraphView.fromJson(
          <String, Object?>{
            for (final entry in decoded.entries)
              entry.key.toString(): entry.value,
          },
        );
      }
    } catch (_) {
      // A corrupt setting falls back to the default view; it never touches
      // diary records.
      view = const GraphView();
    }
  }

  Future<void> savePersonalView(GraphView next) async {
    view = next;
    final encoded = jsonEncode(next.toJson());
    store.settings.write(viewSettingKey, encoded);
    _rebuildModel();
    notifyListeners();
  }

  void applyView(GraphView next) {
    view = next;
    _rebuildModel();
    notifyListeners();
  }

  void setFilters(GraphFilters next) {
    filters = next;
    _rebuildModel();
    notifyListeners();
  }

  void showAll() {
    filters = const GraphFilters();
    if (view.highlightTag.isNotEmpty) {
      view = view.copyWith(highlightTag: '');
      store.settings.write(viewSettingKey, jsonEncode(view.toJson()));
    }
    _rebuildModel();
    notifyListeners();
  }

  Future<void> setBoundaryMode(
    GraphWindowMode mode, {
    int? hour,
    int? minute,
  }) async {
    _boundaryMode = mode;
    if (mode == GraphWindowMode.noon) {
      _boundaryHour = 12;
      _boundaryMinute = 0;
    } else if (mode == GraphWindowMode.midnight) {
      _boundaryHour = 0;
      _boundaryMinute = 0;
    } else {
      _boundaryHour = hour ?? (_boundaryHour == 12 ? 21 : _boundaryHour);
      _boundaryMinute = minute ?? _boundaryMinute;
    }
    _window = _makeWindow(
      startDate: _window.startDate,
      mode: _boundaryMode,
      hour: _boundaryHour,
      minute: _boundaryMinute,
    );
    await refresh();
  }

  Future<void> previousRange() async {
    _window = _makeWindow(
      startDate: _window.dateAt(-_window.dayCount),
      mode: _boundaryMode,
      hour: _boundaryHour,
      minute: _boundaryMinute,
    );
    await refresh();
  }

  Future<void> nextRange() async {
    _window = _makeWindow(
      startDate: _window.dateAt(_window.dayCount),
      mode: _boundaryMode,
      hour: _boundaryHour,
      minute: _boundaryMinute,
    );
    await refresh();
  }

  Future<void> setRangeStart(DateTime date) async {
    _window = _makeWindow(
      startDate: DateTime.utc(date.year, date.month, date.day),
      mode: _boundaryMode,
      hour: _boundaryHour,
      minute: _boundaryMinute,
    );
    await refresh();
  }

  void fit() {
    zoom = 1;
    pan = 0;
    notifyListeners();
  }

  void zoomIn() {
    zoom = (zoom * 1.5).clamp(1.0, 6.0);
    _clampPan();
    notifyListeners();
  }

  void zoomOut() {
    zoom = (zoom / 1.5).clamp(1.0, 6.0);
    _clampPan();
    notifyListeners();
  }

  void setZoom(double value) {
    zoom = value.clamp(1.0, 6.0);
    _clampPan();
    notifyListeners();
  }

  void setPan(double value) {
    pan = value.clamp(0.0, 1.0);
    if (zoom <= 1.0001) {
      pan = 0;
    }
    notifyListeners();
  }

  void _clampPan() {
    if (zoom <= 1.0001) {
      pan = 0;
    } else {
      pan = pan.clamp(0.0, 1.0);
    }
  }

  void toggleList() {
    listMode = !listMode;
    notifyListeners();
  }

  void setListMode(bool value) {
    if (listMode == value) {
      return;
    }
    listMode = value;
    notifyListeners();
  }

  void _setEditor(EditorController? next) {
    if (identical(_editor, next)) {
      return;
    }
    _editor?.removeListener(_onEditorChanged);
    _editor?.dispose();
    _editor = next;
    _editor?.addListener(_onEditorChanged);
  }

  bool _editorNotifyScheduled = false;
  bool _disposed = false;

  void _onEditorChanged() {
    // EventEditor starts loading details during its first build; deferring the
    // forwarded notification avoids marking an ancestor dirty mid-build.
    if (_editorNotifyScheduled || _disposed) {
      return;
    }
    _editorNotifyScheduled = true;
    scheduleMicrotask(() {
      _editorNotifyScheduled = false;
      if (!_disposed) {
        notifyListeners();
      }
    });
  }

  void selectEvent(EventId? id, {bool record = true}) {
    if (id != null && record) {
      _actions.add('select');
    }
    final previousId = selectedId;
    selectedId = id;
    if (id == null) {
      _setEditor(null);
    } else if (previousId != id ||
        _editor == null ||
        _editor!.event.id != id) {
      final record = model.recordFor(id);
      final type = record == null ? null : typeFor(record.typeId);
      if (record != null && type != null) {
        final local = record.start.local;
        selectedDate = DateTime.utc(local.year, local.month, local.day);
        selectedHour = local.hour;
        selectedMinute = local.minute;
        _setEditor(
          EditorController(
            store: store,
            event: record,
            type: type,
            person: person,
            clock: clock,
            zone: _zone,
          ),
        );
      } else {
        _setEditor(null);
      }
    }
    notifyListeners();
  }

  /// Nudges the selected record's editable start draft. The end is never part
  /// of this operation; the store receives only CorrectStart on save.
  void nudgeStart(int minutes) {
    final active = _editor;
    if (active == null || active.saving) {
      return;
    }
    active.nudgeStart(minutes);
    _actions.add('nudge $minutes');
    notifyListeners();
  }

  /// Saves the selected draft through the shared editor, refreshes committed
  /// graph data and keeps selection and scale intact.
  Future<bool> saveSelected() async {
    final active = _editor;
    if (active == null) {
      return false;
    }
    _actions.add('save');
    final saved = await active.save();
    if (saved) {
      await refresh();
    }
    notifyListeners();
    return saved;
  }

  void cancelSelected() {
    _setEditor(null);
    selectedId = null;
    notifyListeners();
  }

  List<Interruption> gapsFor(EventId eventId) =>
      _interruptions[eventId] ?? const <Interruption>[];

  Set<String> tagsFor(EventId eventId) =>
      _tags[eventId] ?? const <String>{};

  Map<QuestionId, String> answersFor(EventId eventId) =>
      _answers[eventId] ?? const <QuestionId, String>{};

  EventTypeId _defaultDraftTypeId() {
    for (final type in types) {
      if (type.id.value == 't-sleep' || type.name.toLowerCase() == 'sleep') {
        return type.id;
      }
    }
    for (final type in types) {
      if (type.isInterval) {
        return type.id;
      }
    }
    return types.first.id;
  }

  Instant _instantWithZoneOffset(DateTime wall) {
    final offset = _zone.offsetAt(wall.subtract(const Duration(hours: 2)));
    return Instant(
      utc: wall.subtract(Duration(minutes: offset)),
      offsetMinutes: offset,
      zoneName: _zone.zoneName,
    );
  }

  /// Opens a dated draft at the selected hour, or at today's date and current
  /// local hour when no date is selected. Intervals receive a one-hour end
  /// suggestion; the person can change or save it. Ambiguous repeated local
  /// times require an explicit occurrence choice and nonexistent local times
  /// are blocked instead of shifting silently.
  GraphDraft openDraft({
    DateTime? date,
    int? hour,
    int? minute,
    EventTypeId? typeId,
  }) {
    final nowLocal = clock.now().local;
    final selected = date ?? selectedDate;
    final targetDate = selected == null
        ? DateTime.utc(nowLocal.year, nowLocal.month, nowLocal.day)
        : DateTime.utc(selected.year, selected.month, selected.day);
    final targetHour = hour ?? selectedHour ?? nowLocal.hour;
    final targetMinute = minute ?? selectedMinute ?? 0;
    final wall = DateTime.utc(
      targetDate.year,
      targetDate.month,
      targetDate.day,
      targetHour,
      targetMinute,
    );
    final resolution = resolveLocalWallClock(wall, _zone);
    draftStartOccurrence = null;
    draftEndOccurrence = null;
    draftStartMissing = false;
    draftEndMissing = false;
    Instant start;
    if (resolution.nonexistent) {
      start = _instantWithZoneOffset(wall);
      draftStartMissing = true;
    } else if (resolution.ambiguous) {
      start = resolution.resolve(occurrence: 0)!;
      draftStartOccurrence = DraftOccurrenceState(
        isEnd: false,
        wallClock: wall,
        occurrences: resolution.occurrences,
      );
    } else {
      start = resolution.resolve()!;
    }
    final typeIdValue = typeId ?? _defaultDraftTypeId();
    final type = typeFor(typeIdValue);
    final isInterval = type?.isInterval ?? true;
    final endUtc = start.utc.add(const Duration(hours: 1));
    final end = isInterval
        ? Instant(
            utc: endUtc,
            offsetMinutes: _zone.offsetAt(endUtc),
            zoneName: _zone.zoneName,
          )
        : null;
    selectedDate = targetDate;
    selectedHour = targetHour;
    selectedMinute = targetMinute;
    _setEditor(null);
    selectedId = null;
    draft = GraphDraft(
      operationId: OperationId(newId()),
      requestedAt: clock.now().utc,
      typeId: typeIdValue,
      start: start,
      end: end,
    );
    _validateDraft();
    notifyListeners();
    return draft!;
  }

  void cancelDraft() {
    if (draft == null) {
      return;
    }
    draft = null;
    draftIssue = null;
    draftStartOccurrence = null;
    draftEndOccurrence = null;
    draftStartMissing = false;
    draftEndMissing = false;
    notifyListeners();
  }

  DateTime _draftWallOf(Instant instant) {
    final local = instant.local;
    return DateTime.utc(
      local.year,
      local.month,
      local.day,
      local.hour,
      local.minute,
    );
  }

  DraftOccurrenceState? _reconcileOccurrenceFor(
    Instant instant, {
    required bool isEnd,
  }) {
    final wall = _draftWallOf(instant);
    final resolution = resolveLocalWallClock(wall, _zone);
    if (!resolution.ambiguous) {
      return null;
    }
    final existing = isEnd ? draftEndOccurrence : draftStartOccurrence;
    if (existing != null && existing.wallClock == wall) {
      final chosen = existing.chosenIndex;
      if (chosen == null) {
        // Keep the same unresolved wall value until the person chooses.
        return existing;
      }
      if (chosen >= 0 && chosen < resolution.occurrences.length) {
        final occurrence = resolution.occurrences[chosen];
        if (occurrence.utc == instant.utc &&
            occurrence.offsetMinutes == instant.offsetMinutes) {
          return existing;
        }
      }
    }
    return DraftOccurrenceState(
      isEnd: isEnd,
      wallClock: wall,
      occurrences: resolution.occurrences,
    );
  }

  /// Re-derives both endpoint guards from the current local wall values, so an
  /// edit to the other endpoint, the draft type or any unrelated action cannot
  /// drop an unresolved occurrence choice or a nonexistent-time block.
  void _reconcileDraftOccurrenceGuards() {
    final current = draft;
    if (current == null) {
      draftStartOccurrence = null;
      draftEndOccurrence = null;
      draftStartMissing = false;
      draftEndMissing = false;
      return;
    }
    final type = typeFor(current.typeId);
    final isInterval = type?.isInterval ?? true;
    draftStartOccurrence = _reconcileOccurrenceFor(
      current.start,
      isEnd: false,
    );
    if (isInterval && current.end != null) {
      draftEndOccurrence = _reconcileOccurrenceFor(
        current.end!,
        isEnd: true,
      );
    } else {
      draftEndOccurrence = null;
      draftEndMissing = false;
    }
  }

  void _setDraftStartInstant(Instant next) {
    final current = draft;
    if (current == null) {
      return;
    }
    final type = typeFor(current.typeId);
    final isInterval = type?.isInterval ?? true;
    Instant? nextEnd;
    if (isInterval) {
      final duration = current.end?.utc.difference(current.start.utc);
      final endUtc = duration == null
          ? next.utc.add(const Duration(hours: 1))
          : next.utc.add(duration);
      nextEnd = Instant(
        utc: endUtc,
        offsetMinutes: _zone.offsetAt(endUtc),
        zoneName: _zone.zoneName,
      );
    }
    draft = current.copyWith(
      start: next,
      end: nextEnd,
      clearEnd: !isInterval,
    );
  }

  void _setDraftEndInstant(Instant? next) {
    final current = draft;
    if (current == null) {
      return;
    }
    draft = current.copyWith(end: next, clearEnd: next == null);
  }

  /// Applies an edited wall-clock reading to the draft start or end. Returns
  /// false and records an issue for a nonexistent local time, or waits for an
  /// explicit occurrence choice for that endpoint's repeated local time. The
  /// other endpoint's guard is never cleared by this edit.
  bool applyDraftWall({
    required bool isEnd,
    required DateTime wall,
    int? occurrence,
  }) {
    final current = draft;
    if (current == null) {
      return false;
    }
    final normalized = DateTime.utc(
      wall.year,
      wall.month,
      wall.day,
      wall.hour,
      wall.minute,
    );
    final resolution = resolveLocalWallClock(normalized, _zone);
    if (resolution.nonexistent) {
      if (isEnd) {
        draftEndOccurrence = null;
        draftEndMissing = true;
      } else {
        draftStartOccurrence = null;
        draftStartMissing = true;
      }
      _validateDraft();
      notifyListeners();
      return false;
    }
    if (resolution.ambiguous && occurrence == null) {
      final existing = isEnd ? draftEndOccurrence : draftStartOccurrence;
      if (existing != null && existing.wallClock == normalized) {
        if (existing.unresolved) {
          _validateDraft();
          notifyListeners();
          return false;
        }
        final chosen = existing.chosenIndex!;
        final target = isEnd ? current.end : current.start;
        if (chosen >= 0 &&
            chosen < resolution.occurrences.length &&
            target != null &&
            target.utc == resolution.occurrences[chosen].utc &&
            target.offsetMinutes == resolution.occurrences[chosen].offsetMinutes) {
          // The wall value is unchanged and its explicit choice remains valid.
          _validateDraft();
          notifyListeners();
          return draftIssue == null;
        }
      }
      // A different ambiguous wall value requires a fresh choice for this
      // endpoint only.
      final placeholder = resolution.resolve(occurrence: 0)!;
      final guard = DraftOccurrenceState(
        isEnd: isEnd,
        wallClock: normalized,
        occurrences: resolution.occurrences,
      );
      if (isEnd) {
        draftEndMissing = false;
        draftEndOccurrence = guard;
        _setDraftEndInstant(placeholder);
      } else {
        draftStartMissing = false;
        draftStartOccurrence = guard;
        _setDraftStartInstant(placeholder);
      }
      _validateDraft();
      notifyListeners();
      return false;
    }
    final resolved = resolution.resolve(occurrence: occurrence);
    if (resolved == null) {
      _validateDraft();
      notifyListeners();
      return false;
    }
    if (isEnd) {
      draftEndMissing = false;
      draftEndOccurrence = resolution.ambiguous
          ? DraftOccurrenceState(
              isEnd: true,
              wallClock: normalized,
              occurrences: resolution.occurrences,
              chosenIndex: occurrence,
            )
          : null;
      _setDraftEndInstant(resolved);
    } else {
      draftStartMissing = false;
      draftStartOccurrence = resolution.ambiguous
          ? DraftOccurrenceState(
              isEnd: false,
              wallClock: normalized,
              occurrences: resolution.occurrences,
              chosenIndex: occurrence,
            )
          : null;
      _setDraftStartInstant(resolved);
    }
    _validateDraft();
    notifyListeners();
    return draftIssue == null;
  }

  bool chooseDraftStartOccurrence(int index) {
    final pending = draftStartOccurrence;
    if (pending == null) {
      return false;
    }
    return applyDraftWall(
      isEnd: false,
      wall: pending.wallClock,
      occurrence: index,
    );
  }

  bool chooseDraftEndOccurrence(int index) {
    final pending = draftEndOccurrence;
    if (pending == null) {
      return false;
    }
    return applyDraftWall(
      isEnd: true,
      wall: pending.wallClock,
      occurrence: index,
    );
  }

  void setDraftType(EventTypeId typeId) {
    final current = draft;
    if (current == null) {
      return;
    }
    final type = typeFor(typeId);
    if (type == null) {
      return;
    }
    Instant? nextEnd;
    if (type.isInterval) {
      final endUtc = current.start.utc.add(const Duration(hours: 1));
      nextEnd =
          current.end ??
          Instant(
            utc: endUtc,
            offsetMinutes: _zone.offsetAt(endUtc),
            zoneName: _zone.zoneName,
          );
    } else {
      draftEndOccurrence = null;
      draftEndMissing = false;
    }
    draft = current.copyWith(
      typeId: typeId,
      end: nextEnd,
      clearEnd: !type.isInterval,
    );
    // Start and retained end guards are re-derived and preserved by
    // _validateDraft; changing type never silently chooses an occurrence.
    _validateDraft();
    notifyListeners();
  }

  void setDraftStart(Instant next) {
    final current = draft;
    if (current == null) {
      return;
    }
    draftStartMissing = false;
    draftStartOccurrence = null;
    _setDraftStartInstant(next);
    _validateDraft();
    notifyListeners();
  }

  void setDraftEnd(Instant? next) {
    final current = draft;
    if (current == null) {
      return;
    }
    draftEndMissing = false;
    draftEndOccurrence = null;
    _setDraftEndInstant(next);
    _validateDraft();
    notifyListeners();
  }

  void setDraftIssue(String? issue) {
    draftIssue = issue;
    notifyListeners();
  }

  void _validateDraft() {
    final current = draft;
    if (current == null) {
      draftIssue = null;
      draftStartOccurrence = null;
      draftEndOccurrence = null;
      draftStartMissing = false;
      draftEndMissing = false;
      return;
    }
    _reconcileDraftOccurrenceGuards();
    if (draftStartMissing || draftEndMissing) {
      draftIssue = CircalogStrings.missingLocalTime;
      return;
    }
    if (draftStartNeedsOccurrence || draftEndNeedsOccurrence) {
      draftIssue = CircalogStrings.chooseOccurrence;
      return;
    }
    final type = typeFor(current.typeId);
    final isInterval = type?.isInterval ?? true;
    if (isInterval &&
        current.end != null &&
        !current.end!.utc.isAfter(current.start.utc)) {
      draftIssue = CircalogStrings.startBeforeEnd;
      return;
    }
    draftIssue = null;
  }

  Future<bool> saveDraft() async {
    if (draft == null) {
      return false;
    }
    // Re-derive every endpoint guard from the current wall values immediately
    // before saving so no UI edit sequence can commit an implicit occurrence.
    _validateDraft();
    if (draftStartMissing ||
        draftEndMissing ||
        draftStartNeedsOccurrence ||
        draftEndNeedsOccurrence) {
      _validateDraft();
      notifyListeners();
      return false;
    }
    if (draftIssue != null) {
      notifyListeners();
      return false;
    }
    final current = draft!;
    final type = typeFor(current.typeId);
    if (type == null) {
      draftIssue = CircalogStrings.changeNotSaved;
      notifyListeners();
      return false;
    }
    try {
      // One transaction creates the complete event with both endpoints and
      // records the operation receipt. The draft's stable operation ID makes
      // retries and replays after an uncertain acknowledgement idempotent;
      // there is never an intermediate open start to orphan.
      final result = await store.apply(
        CreateEvent(
          operationId: current.operationId,
          personId: person.id,
          requestedAt: current.requestedAt,
          typeId: current.typeId,
          start: current.start,
          end: type.isInterval ? current.end : null,
        ),
      );
      if (result is! Committed && result is! AlreadyApplied) {
        draftIssue = CircalogStrings.changeNotSaved;
        notifyListeners();
        return false;
      }
      final event = result is Committed
          ? result.event
          : (result as AlreadyApplied).event;
      draft = null;
      draftIssue = null;
      draftStartOccurrence = null;
      draftEndOccurrence = null;
      draftStartMissing = false;
      draftEndMissing = false;
      await refresh();
      _actions.add('draft-save:${event.id.value}');
      notifyListeners();
      return true;
    } catch (_) {
      draftIssue = CircalogStrings.changeNotSaved;
      notifyListeners();
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _setEditor(null);
    super.dispose();
  }

  /// Selects the front-most record at [position] in a geometry built for
  /// [size]. Returns every hit ID so the screen can open the dense chooser.
  List<EventId> selectAt(
    Offset position, {
    required Size size,
    bool record = true,
  }) {
    final geometry = geometryFor(size);
    final hits = geometry.hitTestAll(position);
    if (hits.isNotEmpty) {
      selectEvent(hits.first, record: record);
    }
    return hits;
  }

  GraphGeometry geometryFor(Size size, {EventId? selectedOverride}) {
    return GraphGeometry.build(
      model: model,
      size: size,
      zoom: zoom,
      pan: pan,
      view: view,
      selectedId: selectedOverride ?? selectedId,
    );
  }

  /// The selected record's editable start wall clock, used by the preview in
  /// task 5.3. Kept here so a resize preserves the same draft and range.
  String selectedStartLabel() {
    final record = selectedRecord;
    if (record == null) {
      return '';
    }
    return '${dateLabel(record.start)} ${clockLabel(record.start)}';
  }

  String selectedEndLabel() {
    final record = selectedRecord;
    final end = record?.end;
    if (record == null || end == null) {
      return 'Open';
    }
    return '${dateLabel(end)} ${clockLabel(end)}';
  }
}
