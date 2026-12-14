import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/person.dart';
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

  GraphController get controller => _controller;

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
    if (controller.listMode) {
      return _buildList(context, controller);
    }
    final geometry = controller.geometryFor(size);
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            key: const Key('graph-plot'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => _onPlotTap(controller, details, size),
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
    Size size,
  ) {
    final geometry = controller.geometryFor(size);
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
