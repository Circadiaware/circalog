import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/interruption.dart';
import '../../domain/person.dart';
import '../../domain/stage.dart';
import '../editor/editor_controller.dart';
import 'graph_painter.dart';

/// Owns the graph's range, filters, selection, zoom, pan and saved personal
/// view. It always reloads from committed store state; the plot and the List
/// read the same [model] and [geometryFor] results.
class GraphController extends ChangeNotifier {
  GraphController({
    required this.store,
    required this.person,
    required this.types,
    required this.clock,
    int dayCount = 7,
    GraphWindowMode initialMode = GraphWindowMode.noon,
  }) : _dayCount = dayCount < 1 ? 1 : dayCount {
    final now = clock.now();
    final local = now.local;
    final today = DateTime.utc(local.year, local.month, local.day);
    _zone = GraphZone(
      offsetMinutes: now.offsetMinutes,
      zoneName: now.zoneName,
    );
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
  EventId? selectedId;
  GraphModel? _model;
  EditorController? _editor;
  EditorController? get editor => _editor;

  final List<String> _actions = <String>[];
  List<String> get actionLog => List<String>.unmodifiable(_actions);
  void clearActionLog() => _actions.clear();

  final Map<EventTypeId, String> _typeNames = <EventTypeId, String>{};
  final Map<EventTypeId, EventTypeKind> _typeKinds =
      <EventTypeId, EventTypeKind>{};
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
      _typeNames.clear();
      _typeKinds.clear();
      for (final type in types) {
        _typeNames[type.id] = type.name;
        _typeKinds[type.id] = type.kind;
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
      _rebuildModel();
      _loadView();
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
    _model = buildGraph(
      _lastLoadedEvents,
      _window,
      filters,
      interruptionsByEvent: _interruptions,
      stagesByEvent: _stages,
      tagsByEvent: _tags,
      answersByEvent: _answers,
      typeNames: _typeNames,
      typeKinds: _typeKinds,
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
    notifyListeners();
  }

  void applyView(GraphView next) {
    view = next;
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
        _setEditor(
          EditorController(
            store: store,
            event: record,
            type: type,
            person: person,
            clock: clock,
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
