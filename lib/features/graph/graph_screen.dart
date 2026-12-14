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
  });

  final LocalStore store;
  final Person person;
  final List<EventType> types;
  final Clock clock;
  final VoidCallback? onChanged;

  @override
  State<GraphScreen> createState() => GraphScreenState();
}

class GraphScreenState extends State<GraphScreen> {
  late GraphController _controller;
  double _gestureStartZoom = 1;
  double _gestureStartPan = 0;
  double _gestureWidth = 1;
  final FocusNode _nudgeMinusFocus = FocusNode(
    debugLabel: 'graph-nudge-minus',
  );
  final GlobalKey _editorPaneHostKey = GlobalKey(
    debugLabel: 'graph-editor-pane-host',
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
    );
  }

  @override
  void didUpdateWidget(covariant GraphScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.person.id != widget.person.id ||
        oldWidget.store != widget.store) {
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Text(
            widget.person.displayName,
            key: const Key('graph-person'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text(
            '${controller.rangeLabel} · ${controller.zone.label}',
            key: const Key('graph-range'),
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
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    GraphController controller,
    Size size,
  ) {
    final wide = size.width >= circalogWideBreakpoint;
    final hasEditor = controller.editor != null;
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
                },
                onScaleUpdate: (details) {
                  if (details.scale != 1.0 && _gestureWidth > 0) {
                    controller.setZoom(_gestureStartZoom * details.scale);
                    if (controller.zoom > 1.0001 && _gestureWidth > 0) {
                      final span = _gestureWidth * (controller.zoom - 1);
                      final delta = span <= 0
                          ? 0.0
                          : -details.focalPointDelta.dx / span;
                      controller.setPan(controller.pan + delta);
                    }
                  } else if (controller.zoom > 1.0001 && _gestureWidth > 0) {
                    final span = _gestureWidth * (controller.zoom - 1);
                    if (span > 0) {
                      controller.setPan(
                        _gestureStartPan - details.focalPointDelta.dx / span,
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
                    painter: GraphPainter(geometry: geometry),
                    size: size,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              bottom: 8,
              right: 12,
              child: IgnorePointer(
                child: Wrap(
                  spacing: 6,
                  children: <Widget>[
                    for (final type in widget.types)
                      _LegendChip(
                        key: Key('graph-legend-${type.id.value}'),
                        type: type,
                      ),
                  ],
                ),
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
        return ListTile(
          key: Key('graph-list-${event.id.value}'),
          selected: selected,
          title: Text(
            '${widget.person.displayName} · ${type?.name ?? CircalogStrings.entry}',
          ),
          subtitle: Text(
            event.end == null
                ? '$start → $end'
                : '$start → $end · ${durationLabel(event.duration!)}',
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
      unawaited(_showChooserOrDraftForSlot(controller, slot));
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

  Future<void> _showChooserOrDraftForSlot(
    GraphController controller,
    ({int rowIndex, int hour, int minute}) slot,
  ) async {
    // Task 5.4 fills this with the dated draft. Until then an empty tap keeps
    // the current selection unchanged rather than inventing an event.
  }

  void _onAddPressed(GraphController controller) {
    // Task 5.4 opens the dated draft at the selected hour or today.
  }

  void _onFilterPressed(GraphController controller) {
    // Task 5.4 opens the shared filter settings.
  }

  Future<void> _chooseCustomBoundary(GraphController controller) async {
    final hourField = TextEditingController(
      text: controller.boundaryHour.toString(),
    );
    final minuteField = TextEditingController(
      text: controller.boundaryMinute.toString().padLeft(2, '0'),
    );
    final result = await showDialog<({int hour, int minute})>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('graph-custom-boundary-dialog'),
        title: const Text(CircalogStrings.customBoundary),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('graph-custom-hour'),
              controller: hourField,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: CircalogStrings.hour,
              ),
            ),
            TextField(
              key: const Key('graph-custom-minute'),
              controller: minuteField,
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
              final hour = int.tryParse(hourField.text.trim());
              final minute = int.tryParse(minuteField.text.trim());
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
      ),
    );
    hourField.dispose();
    minuteField.dispose();
    if (result != null && mounted) {
      await controller.setBoundaryMode(
        GraphWindowMode.custom,
        hour: result.hour,
        minute: result.minute,
      );
    }
  }
}

class _LegendChip extends StatelessWidget {
  const _LegendChip({super.key, required this.type});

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
        '${markerLabel(type.name)} ${type.name}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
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
                  onSaved: widget.onChanged,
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
