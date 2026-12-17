import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/responsive.dart';
import '../../app/semantics.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/person.dart';
import '../analysis/analysis_screen.dart';
import '../editor/event_editor.dart';
import 'graph_controller.dart';
import 'graph_painter.dart';

/// The Graphs destination. It hosts the plot and the accessible List over one
/// geometry and one controller, so selection and range stay identical in both
/// presentations. Tasks 5.3 and 5.4 add the editor, drafts, filters and views.
class GraphScreen extends StatefulWidget {
  const GraphScreen({
    super.key,
    required this.store,
    required this.person,
    required this.types,
    required this.clock,
    this.onChanged,
    this.zone,
  });

  final LocalStore store;
  final Person person;
  final List<EventType> types;
  final Clock clock;
  final VoidCallback? onChanged;

  /// Injectable local zone for deterministic DST tests; production derives the
  /// real platform transitions from the system clock.
  final GraphZone? zone;

  @override
  State<GraphScreen> createState() => GraphScreenState();
}

class GraphScreenState extends State<GraphScreen> {
  late GraphController _controller;
  double _gestureStartZoom = 1;
  double _gestureStartPan = 0;
  double _gestureWidth = 1;
  double _gesturePanDelta = 0;
  final FocusNode _nudgeMinusFocus = FocusNode(
    debugLabel: 'graph-nudge-minus',
  );
  final GlobalKey _editorPaneHostKey = GlobalKey(
    debugLabel: 'graph-editor-pane-host',
  );
  final GlobalKey _draftPaneHostKey = GlobalKey(
    debugLabel: 'graph-draft-pane-host',
  );

  GraphController get controller => _controller;
  FocusNode get nudgeMinusFocus => _nudgeMinusFocus;

  @override
  void initState() {
    super.initState();
    _controller = _createController();
    unawaited(_controller.load());
  }

  GraphController _createController() {
    return GraphController(
      store: widget.store,
      person: widget.person,
      types: widget.types,
      clock: widget.clock,
      zone: widget.zone,
    );
  }

  @override
  void didUpdateWidget(covariant GraphScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.person.id != widget.person.id ||
        oldWidget.store != widget.store ||
        oldWidget.zone != widget.zone) {
      _controller.dispose();
      _controller = _createController();
      unawaited(_controller.load());
    } else if (oldWidget.types != widget.types) {
      _controller.types = widget.types;
    }
  }

  @override
  void dispose() {
    _nudgeMinusFocus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final controller = _controller;
        if (controller.loading && controller.model.records.isEmpty) {
          return const Center(child: Text(CircalogStrings.loading));
        }
        if (controller.error != null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(controller.error!),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => unawaited(controller.load()),
                  child: const Text(CircalogStrings.retry),
                ),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildHeader(context, controller),
            const Divider(height: 1),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = Size(constraints.maxWidth, constraints.maxHeight);
                  return _buildBody(context, controller, size);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context, GraphController controller) {
    final analysis = OutlinedButton(
      key: const Key('graph-analysis'),
      onPressed: () => _openAnalysis(controller),
      child: const Text(CircalogStrings.analysisTitle),
    );
    final controls = <Widget>[
      Text(
        widget.person.displayName,
        key: const Key('graph-person'),
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(
        '${controller.rangeLabel} · ${controller.zone.label}',
        key: const Key('graph-range'),
        maxLines: 1,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      ChoiceChip(
        key: const Key('graph-boundary-noon'),
        label: const Text(CircalogStrings.noon),
        selected: controller.boundaryMode == GraphWindowMode.noon,
        onSelected: (_) =>
            unawaited(controller.setBoundaryMode(GraphWindowMode.noon)),
      ),
      ChoiceChip(
        key: const Key('graph-boundary-midnight'),
        label: const Text(CircalogStrings.midnight),
        selected: controller.boundaryMode == GraphWindowMode.midnight,
        onSelected: (_) =>
            unawaited(controller.setBoundaryMode(GraphWindowMode.midnight)),
      ),
      TextButton(
        key: const Key('graph-boundary-custom'),
        onPressed: () => _chooseCustomBoundary(controller),
        child: const Text(CircalogStrings.custom),
      ),
      TextButton(
        key: const Key('graph-previous'),
        onPressed: () => unawaited(controller.previousRange()),
        child: const Text(CircalogStrings.previous),
      ),
      TextButton(
        key: const Key('graph-next'),
        onPressed: () => unawaited(controller.nextRange()),
        child: const Text(CircalogStrings.next),
      ),
      OutlinedButton(
        key: const Key('graph-fit'),
        onPressed: controller.fit,
        child: const Text(CircalogStrings.fit),
      ),
      OutlinedButton(
        key: const Key('graph-zoom'),
        onPressed: controller.zoomIn,
        child: const Text(CircalogStrings.zoom),
      ),
      OutlinedButton(
        key: const Key('graph-zoom-out'),
        onPressed: controller.zoomOut,
        child: const Text(CircalogStrings.zoomOut),
      ),
      FilledButton(
        key: const Key('graph-add'),
        onPressed: () => _onAddPressed(controller),
        child: const Text(CircalogStrings.add),
      ),
      OutlinedButton(
        key: const Key('graph-list-toggle'),
        onPressed: controller.toggleList,
        child: Text(
          controller.listMode ? CircalogStrings.plot : CircalogStrings.list,
        ),
      ),
      TextButton(
        key: const Key('graph-filter'),
        onPressed: () => _onFilterPressed(controller),
        child: const Text(CircalogStrings.filter),
      ),
      TextButton(
        key: const Key('graph-view-settings'),
        onPressed: () => _openViewSettings(controller),
        child: const Text(CircalogStrings.personalView),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Wide windows wrap naturally; narrow windows keep one horizontal
          // strip so enlarged text never consumes the plot's height.
          if (constraints.maxWidth >= circalogWideBreakpoint) {
            return Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [...controls, analysis],
            );
          }
          // Keep the destination in reach even after scrolling to change the date or filters.
          return Row(
            spacing: 8,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(spacing: 8, children: controls),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.55),
                child: analysis,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    GraphController controller,
    Size size,
  ) {
    final wide = size.width >= circalogWideBreakpoint;
    final hasEditor = controller.editor != null || controller.draft != null;
    final primary = controller.listMode
        ? _buildList(context, controller)
        : _buildPlotPane(controller);
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(child: primary),
          const VerticalDivider(width: 1),
          SizedBox(
            width: 380,
            child: hasEditor
                ? _buildEditorPane(controller)
                : _editorPlaceholder(context),
          ),
        ],
      );
    }
    if (hasEditor) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _NeighbouringDaysPreview(
            controller: controller,
            person: widget.person,
          ),
          const Divider(height: 1),
          Expanded(child: _buildEditorPane(controller)),
        ],
      );
    }
    return primary;
  }

  Widget _buildPlotPane(GraphController controller) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final geometry = controller.geometryFor(size);
        return Stack(
          children: <Widget>[
            Positioned.fill(
              child: GestureDetector(
                key: const Key('graph-plot'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => _onPlotTap(controller, details, geometry),
                onScaleStart: (details) {
                  _gestureStartZoom = controller.zoom;
                  _gestureStartPan = controller.pan;
                  _gestureWidth = geometry.plotRect.width;
                  _gesturePanDelta = 0;
                },
                onScaleUpdate: (details) {
                  _gesturePanDelta += details.focalPointDelta.dx;
                  if (details.scale != 1.0 && _gestureWidth > 0) {
                    controller.setZoom(_gestureStartZoom * details.scale);
                  }
                  if (controller.zoom > 1.0001 && _gestureWidth > 0) {
                    final span = _gestureWidth * (controller.zoom - 1);
                    if (span > 0) {
                      controller.setPan(
                        _gestureStartPan - _gesturePanDelta / span,
                      );
                    }
                  }
                },
                child: Semantics(
                  label: CircalogStrings.graphPlotSemantics(
                    widget.person.displayName,
                  ),
                  child: CustomPaint(
                    key: const Key('graph-paint'),
                    painter: GraphPainter(
                      geometry: geometry,
                      palette: GraphPalette.fromContext(context),
                    ),
                    size: size,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              bottom: 8,
              right: 12,
              child: Wrap(
                spacing: 6,
                children: <Widget>[
                  for (final type in widget.types)
                    GestureDetector(
                      key: Key('graph-legend-${type.id.value}'),
                      onLongPress: () => unawaited(
                        _openLegendSettings(controller, type),
                      ),
                      child: _LegendChip(type: type),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _editorPlaceholder(BuildContext context) {
    return Center(
      key: const Key('graph-editor-empty'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          CircalogStrings.selectEntry,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    );
  }

  Widget _buildEditorPane(GraphController controller) {
    if (controller.draft != null) {
      return GraphDraftPane(
        key: _draftPaneHostKey,
        controller: controller,
        onChanged: widget.onChanged,
      );
    }
    return GraphEditorPane(
      key: _editorPaneHostKey,
      controller: controller,
      nudgeMinusFocus: _nudgeMinusFocus,
      onChanged: widget.onChanged,
    );
  }

  Widget _buildList(BuildContext context, GraphController controller) {
    final records = controller.records;
    if (records.isEmpty) {
      return const Center(child: Text(CircalogStrings.emptyGraphs));
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: records.length,
      separatorBuilder: (context, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final event = records[index];
        final type = controller.typeFor(event.typeId);
        final selected = controller.selectedId == event.id;
        final start = '${dateLabel(event.start)} ${clockLabel(event.start)}';
        final end = event.end == null
            ? CircalogStrings.open
            : '${dateLabel(event.end!)} ${clockLabel(event.end!)}';
        final gaps = controller.gapsFor(event.id);
        final gapLabels = <String>[
          for (final gap in gaps)
            if (gap.placementUnknown)
              CircalogStrings.uncertainGapLabel(gap.durationMinutes ?? 0)
            else if (gap.hasKnownPlacement)
              CircalogStrings.knownGapLabel(
                gap.knownDuration == null
                    ? CircalogStrings.open
                    : durationLabel(gap.knownDuration!),
              ),
        ];
        return ListTile(
          key: Key('graph-list-${event.id.value}'),
          selected: selected,
          title: Text(
            '${widget.person.displayName} · ${type?.name ?? CircalogStrings.entry}',
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                event.end == null
                    ? '$start → $end'
                    : '$start → $end · ${durationLabel(event.duration!)}',
              ),
              if (gapLabels.isNotEmpty)
                Text(
                  '${CircalogStrings.gapsLabel}: ${gapLabels.join(' · ')}',
                  key: Key('graph-list-gaps-${event.id.value}'),
                ),
              if (type?.isDayMilestone ?? false)
                Text(
                  CircalogStrings.dayMilestone,
                  key: Key('graph-list-milestone-${event.id.value}'),
                ),
            ],
          ),
          trailing: IconButton(
            key: Key('graph-list-edit-${event.id.value}'),
            tooltip: CircalogStrings.editEntryShort,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => controller.selectEvent(event.id),
          ),
          onTap: () => _selectRecord(controller, event.id, size: null),
        );
      },
    );
  }

  void _selectRecord(
    GraphController controller,
    EventId id, {
    required Size? size,
  }) {
    controller.selectEvent(id);
  }

  void _onPlotTap(
    GraphController controller,
    TapUpDetails details,
    GraphGeometry geometry,
  ) {
    final hits = geometry.hitTestAll(details.localPosition);
    if (hits.isNotEmpty) {
      if (hits.length > 1) {
        unawaited(_showChooser(hits));
      } else {
        controller.selectEvent(hits.first);
      }
      return;
    }
    final slot = geometry.emptySlotAt(details.localPosition);
    if (slot != null) {
      final row = controller.model.rows[slot.rowIndex];
      controller.openDraft(
        date: row.date,
        hour: slot.hour,
        minute: slot.minute,
      );
    }
  }

  Future<void> _showChooser(List<EventId> hits) async {
    final controller = _controller;
    final selected = await showDialog<EventId>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('graph-chooser'),
        title: const Text(CircalogStrings.chooseRecord),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final id in hits)
                ListTile(
                  key: Key('graph-chooser-${id.value}'),
                  title: Text(_chooserTitle(controller, id)),
                  onTap: () => Navigator.of(context).pop(id),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) {
      controller.selectEvent(selected);
    }
  }

  String _chooserTitle(GraphController controller, EventId id) {
    final event = controller.model.recordFor(id);
    if (event == null) {
      return id.value;
    }
    final type = controller.typeFor(event.typeId);
    return '${widget.person.displayName} · ${type?.name ?? CircalogStrings.entry} · '
        '${dateLabel(event.start)} ${clockLabel(event.start)}';
  }

  void _onAddPressed(GraphController controller) {
    controller.openDraft();
  }

  Future<void> _onFilterPressed(GraphController controller) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _GraphFilterDialog(controller: controller),
    );
  }

  Future<void> _openAnalysis(GraphController controller) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => AnalysisScreen(
          store: widget.store,
          person: widget.person,
          types: widget.types,
          clock: widget.clock,
          window: controller.window,
          filters: controller.filters,
          onChanged: () {
            unawaited(controller.refresh());
            widget.onChanged?.call();
          },
        ),
      ),
    );
  }

  Future<void> _openViewSettings(GraphController controller) async {
    final next = await showDialog<GraphView>(
      context: context,
      builder: (context) => _ViewSettingsDialog(
        dialogKey: const Key('graph-view-dialog'),
        title: CircalogStrings.personalView,
        initial: controller.view,
        tagNames: <String>[
          for (final tag in controller.tags) tag.name,
        ],
      ),
    );
    if (next != null && mounted) {
      await controller.savePersonalView(next);
    }
  }

  Future<void> _openLegendSettings(
    GraphController controller,
    EventType type,
  ) async {
    final next = await showDialog<GraphView>(
      context: context,
      builder: (context) => _ViewSettingsDialog(
        dialogKey: const Key('graph-legend-settings'),
        title: '${CircalogStrings.legendSettings} · ${type.name}',
        initial: controller.view,
        tagNames: <String>[
          for (final tag in controller.tags) tag.name,
        ],
      ),
    );
    if (next != null && mounted) {
      await controller.savePersonalView(next);
    }
  }

  Future<void> _chooseCustomBoundary(GraphController controller) async {
    final result = await showDialog<({int hour, int minute})>(
      context: context,
      builder: (context) => _CustomBoundaryDialog(
        initialHour: controller.boundaryHour,
        initialMinute: controller.boundaryMinute,
      ),
    );
    if (result != null && mounted) {
      await controller.setBoundaryMode(
        GraphWindowMode.custom,
        hour: result.hour,
        minute: result.minute,
      );
    }
  }
}

/// Owns its text controllers until the dialog route finishes its dismissal
/// animation, so a closing route never rebuilds with disposed controllers.
class _CustomBoundaryDialog extends StatefulWidget {
  const _CustomBoundaryDialog({
    required this.initialHour,
    required this.initialMinute,
  });

  final int initialHour;
  final int initialMinute;

  @override
  State<_CustomBoundaryDialog> createState() => _CustomBoundaryDialogState();
}

class _CustomBoundaryDialogState extends State<_CustomBoundaryDialog> {
  late final TextEditingController _hour;
  late final TextEditingController _minute;

  @override
  void initState() {
    super.initState();
    _hour = TextEditingController(text: widget.initialHour.toString());
    _minute = TextEditingController(
      text: widget.initialMinute.toString().padLeft(2, '0'),
    );
  }

  @override
  void dispose() {
    _hour.dispose();
    _minute.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('graph-custom-boundary-dialog'),
      title: const Text(CircalogStrings.customBoundary),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const Key('graph-custom-hour'),
            controller: _hour,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: CircalogStrings.hour,
            ),
          ),
          TextField(
            key: const Key('graph-custom-minute'),
            controller: _minute,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: CircalogStrings.minute,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(CircalogStrings.cancel),
        ),
        FilledButton(
          key: const Key('graph-custom-apply'),
          onPressed: () {
            final hour = int.tryParse(_hour.text.trim());
            final minute = int.tryParse(_minute.text.trim());
            if (hour == null ||
                minute == null ||
                hour < 0 ||
                hour > 23 ||
                minute < 0 ||
                minute > 59) {
              return;
            }
            Navigator.of(context).pop((hour: hour, minute: minute));
          },
          child: const Text(CircalogStrings.apply),
        ),
      ],
    );
  }
}

class _LegendChip extends StatelessWidget {
  const _LegendChip({required this.type});

  final EventType type;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        type.isDayMilestone
            ? '${markerLabel(type.name)} ${type.name} · ${CircalogStrings.dayMilestone}'
            : '${markerLabel(type.name)} ${type.name}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

/// Dated draft editor. Date and time are independent fields; an interval starts
/// with a one-hour suggestion and an invalid order is flagged before saving.
class GraphDraftPane extends StatefulWidget {
  const GraphDraftPane({
    super.key,
    required this.controller,
    this.onChanged,
    this.typeLocked = false,
    this.onSaved,
    this.onCancel,
  });

  final GraphController controller;
  final VoidCallback? onChanged;

  /// Log's per-tile + Add route already owns the type context, so it hides the
  /// type selector and keeps the draft on that tile's type.
  final bool typeLocked;
  final VoidCallback? onSaved;
  final VoidCallback? onCancel;

  @override
  State<GraphDraftPane> createState() => _GraphDraftPaneState();
}

class _GraphDraftPaneState extends State<GraphDraftPane> {
  late final TextEditingController _date;
  late final TextEditingController _time;
  late final TextEditingController _endDate;
  late final TextEditingController _endTime;
  final FocusNode _dateFocus = FocusNode(debugLabel: 'draft-date');
  final FocusNode _timeFocus = FocusNode(debugLabel: 'draft-time');
  final FocusNode _endDateFocus = FocusNode(debugLabel: 'draft-end-date');
  final FocusNode _endTimeFocus = FocusNode(debugLabel: 'draft-end-time');
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final draft = widget.controller.draft!;
    _date = TextEditingController(text: dateOnlyLabel(draft.start));
    _time = TextEditingController(text: timeOnlyLabel(draft.start));
    _endDate = TextEditingController(
      text: draft.end == null ? '' : dateOnlyLabel(draft.end!),
    );
    _endTime = TextEditingController(
      text: draft.end == null ? '' : timeOnlyLabel(draft.end!),
    );
    widget.controller.addListener(_onController);
  }

  @override
  void didUpdateWidget(covariant GraphDraftPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _date.dispose();
    _time.dispose();
    _endDate.dispose();
    _endTime.dispose();
    _dateFocus.dispose();
    _timeFocus.dispose();
    _endDateFocus.dispose();
    _endTimeFocus.dispose();
    super.dispose();
  }

  void _onController() {
    if (!mounted) {
      return;
    }
    _syncFromController();
    setState(() {});
  }

  void _syncFromController({bool force = false}) {
    final draft = widget.controller.draft;
    if (draft == null) {
      return;
    }
    _syncField(_date, dateOnlyLabel(draft.start), _dateFocus, force: force);
    _syncField(_time, timeOnlyLabel(draft.start), _timeFocus, force: force);
    _syncField(
      _endDate,
      draft.end == null ? '' : dateOnlyLabel(draft.end!),
      _endDateFocus,
      force: force,
    );
    _syncField(
      _endTime,
      draft.end == null ? '' : timeOnlyLabel(draft.end!),
      _endTimeFocus,
      force: force,
    );
  }

  void _syncField(
    TextEditingController field,
    String value,
    FocusNode focus, {
    bool force = false,
  }) {
    if ((force || !focus.hasFocus) && field.text != value) {
      field.text = value;
    }
  }

  void _applyDate(bool isEnd, String text) {
    final draft = widget.controller.draft;
    if (draft == null) {
      return;
    }
    final parsed = parseDateOnly(text);
    if (parsed == null) {
      widget.controller.setDraftIssue(CircalogStrings.invalidDate);
      return;
    }
    final reference = isEnd ? draft.end ?? draft.start : draft.start;
    final local = reference.local;
    final applied = widget.controller.applyDraftWall(
      isEnd: isEnd,
      wall: DateTime.utc(
        parsed.year,
        parsed.month,
        parsed.day,
        local.hour,
        local.minute,
      ),
    );
    if (applied) {
      _syncFromController(force: true);
    }
  }

  void _applyTime(bool isEnd, String text) {
    final draft = widget.controller.draft;
    if (draft == null) {
      return;
    }
    final parsed = parseTimeOnly(text);
    if (parsed == null) {
      widget.controller.setDraftIssue(CircalogStrings.invalidTime);
      return;
    }
    final reference = isEnd ? draft.end ?? draft.start : draft.start;
    final local = reference.local;
    final applied = widget.controller.applyDraftWall(
      isEnd: isEnd,
      wall: DateTime.utc(
        local.year,
        local.month,
        local.day,
        parsed.hour,
        parsed.minute,
      ),
    );
    if (applied) {
      _syncFromController(force: true);
    }
  }

  void _applyNow(bool isEnd, {required bool date}) {
    final draft = widget.controller.draft;
    if (draft == null) {
      return;
    }
    final reference = isEnd ? draft.end ?? draft.start : draft.start;
    final local = reference.local;
    final nowLocal = widget.controller.clock.now().local;
    final wall = date
        ? DateTime.utc(
            nowLocal.year,
            nowLocal.month,
            nowLocal.day,
            local.hour,
            local.minute,
          )
        : DateTime.utc(
            local.year,
            local.month,
            local.day,
            nowLocal.hour,
            nowLocal.minute,
          );
    final applied = widget.controller.applyDraftWall(isEnd: isEnd, wall: wall);
    if (applied) {
      _syncFromController(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final draft = controller.draft;
    if (draft == null) {
      return const SizedBox.shrink();
    }
    final type = controller.typeFor(draft.typeId);
    final isInterval = type?.isInterval ?? true;
    return Container(
      key: const Key('draft-editor'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
          Text(
            CircalogStrings.newEntry,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            CircalogStrings.personLabel(widget.controller.person.displayName),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 12),
          if (widget.typeLocked)
            InputDecorator(
              decoration: const InputDecoration(
                labelText: CircalogStrings.entryType,
                border: OutlineInputBorder(),
              ),
              child: Text(
                type?.name ?? CircalogStrings.entry,
                key: const Key('draft-fixed-type'),
              ),
            )
          else
            DropdownButtonFormField<EventTypeId>(
              key: const Key('draft-type'),
              initialValue: draft.typeId,
              decoration: const InputDecoration(
                labelText: CircalogStrings.entryType,
                border: OutlineInputBorder(),
              ),
              items: <DropdownMenuItem<EventTypeId>>[
                for (final type in controller.types)
                  DropdownMenuItem<EventTypeId>(
                    value: type.id,
                    child: Text(type.name),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  controller.setDraftType(value);
                }
              },
            ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('draft-date'),
            controller: _date,
            focusNode: _dateFocus,
            decoration: InputDecoration(
              labelText: CircalogStrings.startDate,
              border: const OutlineInputBorder(),
              helperText: CircalogStrings.draftFormat,
              suffixIcon: IconButton(
                key: const Key('draft-date-now'),
                tooltip: CircalogStrings.now,
                icon: const Icon(Icons.today),
                onPressed: () => _applyNow(false, date: true),
              ),
            ),
            onChanged: (value) => _applyDate(false, value),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('draft-time'),
            controller: _time,
            focusNode: _timeFocus,
            decoration: InputDecoration(
              labelText: CircalogStrings.startTime,
              border: const OutlineInputBorder(),
              helperText: CircalogStrings.invalidTime,
              suffixIcon: IconButton(
                key: const Key('draft-time-now'),
                tooltip: CircalogStrings.now,
                icon: const Icon(Icons.schedule),
                onPressed: () => _applyNow(false, date: false),
              ),
            ),
            onChanged: (value) => _applyTime(false, value),
          ),
          if (isInterval) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              CircalogStrings.suggestionOneHour,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('draft-end-date'),
              controller: _endDate,
              focusNode: _endDateFocus,
              decoration: InputDecoration(
                labelText: CircalogStrings.endDate,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  key: const Key('draft-end-date-now'),
                  tooltip: CircalogStrings.now,
                  icon: const Icon(Icons.today),
                  onPressed: () => _applyNow(true, date: true),
                ),
              ),
              onChanged: (value) => _applyDate(true, value),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('draft-end-time'),
              controller: _endTime,
              focusNode: _endTimeFocus,
              decoration: InputDecoration(
                labelText: CircalogStrings.endTime,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  key: const Key('draft-end-time-now'),
                  tooltip: CircalogStrings.now,
                  icon: const Icon(Icons.schedule),
                  onPressed: () => _applyNow(true, date: false),
                ),
              ),
              onChanged: (value) => _applyTime(true, value),
            ),
          ],
          if (controller.draftStartNeedsOccurrence)
            _occurrenceSection(
              context,
              controller,
              isEnd: false,
              label: CircalogStrings.start,
            ),
          if (controller.draftEndNeedsOccurrence)
            _occurrenceSection(
              context,
              controller,
              isEnd: true,
              label: CircalogStrings.end,
            ),
          if (controller.draftIssue != null) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              controller.draftIssue!,
              key: const Key('draft-issue'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: <Widget>[
              FilledButton(
                key: const Key('draft-save'),
                onPressed: _saving ||
                        controller.draftIssue != null ||
                        controller.draftStartMissing ||
                        controller.draftEndMissing ||
                        controller.draftHasUnresolvedOccurrence
                    ? null
                    : () async {
                        setState(() => _saving = true);
                        final saved = await controller.saveDraft();
                        if (mounted) {
                          setState(() => _saving = false);
                        }
                        if (saved) {
                          widget.onChanged?.call();
                          widget.onSaved?.call();
                        }
                      },
                child: const Text(CircalogStrings.saveDraft),
              ),
              OutlinedButton(
                key: const Key('draft-cancel'),
                onPressed: _saving
                    ? null
                    : () {
                        controller.cancelDraft();
                        widget.onCancel?.call();
                      },
                child: const Text(CircalogStrings.cancel),
              ),
            ],
          ),
        ],
        ),
      ),
    );
  }

  Widget _occurrenceSection(
    BuildContext context,
    GraphController controller, {
    required bool isEnd,
    required String label,
  }) {
    final prefix = isEnd
        ? 'draft-end-occurrence'
        : 'draft-start-occurrence';
    return Padding(
      key: Key('$prefix-section'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              FilledButton(
                key: Key('$prefix-first'),
                onPressed: () {
                  isEnd
                      ? controller.chooseDraftEndOccurrence(0)
                      : controller.chooseDraftStartOccurrence(0);
                  _syncFromController(force: true);
                },
                child: const Text(CircalogStrings.firstOccurrence),
              ),
              OutlinedButton(
                key: Key('$prefix-second'),
                onPressed: () {
                  isEnd
                      ? controller.chooseDraftEndOccurrence(1)
                      : controller.chooseDraftStartOccurrence(1);
                  _syncFromController(force: true);
                },
                child: const Text(CircalogStrings.secondOccurrence),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ViewSettingsDialog extends StatefulWidget {
  const _ViewSettingsDialog({
    required this.dialogKey,
    required this.title,
    required this.initial,
    required this.tagNames,
  });

  final Key dialogKey;
  final String title;
  final GraphView initial;
  final List<String> tagNames;

  @override
  State<_ViewSettingsDialog> createState() => _ViewSettingsDialogState();
}

class _ViewSettingsDialogState extends State<_ViewSettingsDialog> {
  late GraphView _view;
  late final TextEditingController _name;

  @override
  void initState() {
    super.initState();
    _view = widget.initial;
    _name = TextEditingController(text: _view.name);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tags = <String>[
      '',
      ...widget.tagNames.where((name) => name.isNotEmpty),
    ];
    final selectedTag = tags.contains(_view.highlightTag)
        ? _view.highlightTag
        : '';
    return AlertDialog(
      key: widget.dialogKey,
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('graph-view-name'),
              controller: _name,
              decoration: const InputDecoration(
                labelText: CircalogStrings.viewName,
              ),
              onChanged: (value) => _view = _view.copyWith(name: value),
            ),
            SwitchListTile(
              key: const Key('graph-view-markers'),
              title: const Text(CircalogStrings.endpointMarkers),
              value: _view.endpointMarkers,
              onChanged: (value) => setState(
                () => _view = _view.copyWith(endpointMarkers: value),
              ),
            ),
            SwitchListTile(
              key: const Key('graph-view-durations'),
              title: const Text(CircalogStrings.durationsLabel),
              value: _view.durations,
              onChanged: (value) =>
                  setState(() => _view = _view.copyWith(durations: value)),
            ),
            SwitchListTile(
              key: const Key('graph-view-points'),
              title: const Text(CircalogStrings.pointsLabel),
              value: _view.points,
              onChanged: (value) =>
                  setState(() => _view = _view.copyWith(points: value)),
            ),
            SwitchListTile(
              key: const Key('graph-view-labels'),
              title: const Text(CircalogStrings.labelsLabel),
              value: _view.labels,
              onChanged: (value) =>
                  setState(() => _view = _view.copyWith(labels: value)),
            ),
            DropdownButtonFormField<String>(
              key: const Key('graph-view-colour'),
              initialValue: _view.colour,
              decoration: const InputDecoration(
                labelText: CircalogStrings.colourLabel,
              ),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: 'indigo', child: Text('indigo')),
                DropdownMenuItem<String>(value: 'amber', child: Text('amber')),
                DropdownMenuItem<String>(value: 'teal', child: Text('teal')),
                DropdownMenuItem<String>(value: 'ink', child: Text('ink')),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _view = _view.copyWith(colour: value));
                }
              },
            ),
            DropdownButtonFormField<String>(
              key: const Key('graph-view-highlight-tag'),
              initialValue: selectedTag,
              decoration: const InputDecoration(
                labelText: CircalogStrings.highlightTagLabel,
              ),
              items: <DropdownMenuItem<String>>[
                for (final tag in tags)
                  DropdownMenuItem<String>(
                    value: tag,
                    child: Text(tag.isEmpty ? '—' : tag),
                  ),
              ],
              onChanged: (value) {
                setState(
                  () => _view = _view.copyWith(
                    highlightTag: value ?? '',
                  ),
                );
              },
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('graph-view-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(CircalogStrings.cancel),
        ),
        FilledButton(
          key: const Key('graph-view-save'),
          onPressed: () {
            final trimmed = _view.name.trim();
            Navigator.of(context).pop(
              _view.copyWith(
                name: trimmed.isEmpty ? 'Standard' : trimmed,
              ),
            );
          },
          child: const Text(CircalogStrings.save),
        ),
      ],
    );
  }
}

class _GraphFilterDialog extends StatelessWidget {
  const _GraphFilterDialog({required this.controller});

  final GraphController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final filters = controller.filters;
        Set<EventTypeId> toggleType(EventTypeId id) {
          final next = <EventTypeId>{...filters.typeIds};
          if (!next.add(id)) {
            next.remove(id);
          }
          return next;
        }

        Set<String> toggleTag(Set<String> current, String name) {
          final next = <String>{...current};
          if (!next.add(name)) {
            next.remove(name);
          }
          return next;
        }

        return AlertDialog(
          key: const Key('graph-filter-dialog'),
          title: const Text(CircalogStrings.filter),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  CircalogStrings.showAllFilters,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: <Widget>[
                    for (final type in controller.types)
                      FilterChip(
                        key: Key('graph-filter-type-${type.id.value}'),
                        label: Text(type.name),
                        selected: filters.typeIds.contains(type.id),
                        onSelected: (selected) => controller.setFilters(
                          filters.copyWith(typeIds: toggleType(type.id)),
                        ),
                      ),
                  ],
                ),
                if (controller.tags.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    CircalogStrings.tags,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: <Widget>[
                      for (final tag in controller.tags)
                        FilterChip(
                          key: Key('graph-filter-tag-${tag.name}'),
                          label: Text(tag.name),
                          selected: filters.tagNames.contains(tag.name),
                          onSelected: (selected) => controller.setFilters(
                            filters.copyWith(
                              tagNames: toggleTag(filters.tagNames, tag.name),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    CircalogStrings.highlightTagLabel,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: <Widget>[
                      for (final tag in controller.tags)
                        FilterChip(
                          key: Key('graph-highlight-tag-${tag.name}'),
                          label: Text(tag.name),
                          selected: filters.highlightTags.contains(tag.name),
                          onSelected: (selected) => controller.setFilters(
                            filters.copyWith(
                              highlightTags: toggleTag(
                                filters.highlightTags,
                                tag.name,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              key: const Key('graph-show-all'),
              onPressed: () {
                controller.showAll();
                Navigator.of(context).pop();
              },
              child: const Text(CircalogStrings.showAll),
            ),
            TextButton(
              key: const Key('graph-filter-close'),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text(CircalogStrings.cancel),
            ),
          ],
        );
      },
    );
  }
}

/// The graph's editor pane. It hosts the shared EventEditor and the two
/// start nudges, keeping one element identity across the 840 breakpoint so a
/// changed draft and the focused nudge survive a resize.
class GraphEditorPane extends StatefulWidget {
  const GraphEditorPane({
    super.key,
    required this.controller,
    required this.nudgeMinusFocus,
    this.onChanged,
  });

  final GraphController controller;
  final FocusNode nudgeMinusFocus;
  final VoidCallback? onChanged;

  @override
  State<GraphEditorPane> createState() => _GraphEditorPaneState();
}

class _GraphEditorPaneState extends State<GraphEditorPane> {
  final FocusNode _plusFocus = FocusNode(debugLabel: 'graph-nudge-plus');

  @override
  void dispose() {
    _plusFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final editor = controller.editor;
        if (editor == null) {
          return const SizedBox.shrink();
        }
        return Container(
          key: const Key('graph-editor-pane'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    VisibleFocus(
                      node: widget.nudgeMinusFocus,
                      ringKey: const Key('focus-ring-graph-nudge-minus'),
                      child: OutlinedButton(
                        key: const Key('graph-nudge-minus'),
                        focusNode: widget.nudgeMinusFocus,
                        onPressed: editor.saving
                            ? null
                            : () => controller.nudgeStart(-5),
                        child: const Text(CircalogStrings.startMinusFive),
                      ),
                    ),
                    VisibleFocus(
                      node: _plusFocus,
                      ringKey: const Key('focus-ring-graph-nudge-plus'),
                      child: OutlinedButton(
                        key: const Key('graph-nudge-plus'),
                        focusNode: _plusFocus,
                        onPressed: editor.saving
                            ? null
                            : () => controller.nudgeStart(5),
                        child: const Text(CircalogStrings.startPlusFive),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: EventEditor(
                  controller: editor,
                  onSave: controller.saveSelected,
                  onSaved: widget.onChanged ?? () {},
                  onCancelled: controller.cancelSelected,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A narrow-window preview of the day before, the selected day and the day
/// after. It is read-only context; the full editor below owns the draft.
class _NeighbouringDaysPreview extends StatelessWidget {
  const _NeighbouringDaysPreview({
    required this.controller,
    required this.person,
  });

  final GraphController controller;
  final Person person;

  @override
  Widget build(BuildContext context) {
    final model = controller.model;
    final selectedId = controller.selectedId;
    var selectedRow = 0;
    if (selectedId != null) {
      for (final segment in controller.geometryFor(
        const Size(400, 400),
      ).segments) {
        if (segment.mark.eventId == selectedId) {
          selectedRow = segment.mark.rowIndex;
          break;
        }
      }
    } else if (controller.draft != null) {
      for (final row in model.rows) {
        final at = controller.draft!.start.utc;
        if (!at.isBefore(row.startUtc) && at.isBefore(row.endUtc)) {
          selectedRow = row.index;
          break;
        }
      }
    }
    final indices = <int>[
      for (var i = selectedRow - 1; i <= selectedRow + 1; i++)
        if (i >= 0 && i < model.rows.length) i,
    ];
    if (indices.isEmpty && model.rows.isNotEmpty) {
      indices.add(0);
    }
    return Container(
      key: const Key('graph-neighbour-preview'),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            CircalogStrings.neighbourDays,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final index in indices)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _neighbourCard(
                      context,
                      model.rows[index],
                      selected: index == selectedRow,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _neighbourCard(
    BuildContext context,
    GraphRow row, {
    required bool selected,
  }) {
    final ids = <EventId>[];
    for (final mark in row.marks) {
      if (!ids.contains(mark.eventId)) {
        ids.add(mark.eventId);
      }
    }
    final lines = <String>[];
    for (final id in ids) {
      final event = controller.model.recordFor(id);
      if (event == null) {
        continue;
      }
      final type = controller.typeFor(event.typeId);
      final end = event.end == null
          ? CircalogStrings.open
          : clockLabel(event.end!);
      lines.add(
        '${person.displayName} · ${type?.name ?? CircalogStrings.entry} '
        '${clockLabel(event.start)}–$end',
      );
    }
    return Container(
      key: Key('graph-neighbour-${row.index}'),
      width: 150,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: selected
            ? Theme.of(context).colorScheme.secondaryContainer
            : Theme.of(context).colorScheme.surface,
        border: Border.all(
          color: selected
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(row.label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 2),
          if (lines.isEmpty)
            Text(
              CircalogStrings.emptyGraphs,
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            for (final line in lines)
              Text(line, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
