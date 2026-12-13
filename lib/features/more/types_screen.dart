import 'package:material_ui/material_ui.dart';

import '../../app/strings.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../log/log_controller.dart';

/// Type customization: stable pins, a configurable use window, day milestones
/// and stage labels. A definition edit never rewrites an existing event or a
/// stage row already stored.
class TypesScreen extends StatelessWidget {
  const TypesScreen({super.key, required this.controller});

  final LogController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final types = controller.types;
        return Scaffold(
          appBar: AppBar(
            title: const Text(CircalogStrings.typesTitle),
            actions: <Widget>[
              IconButton(
                key: const Key('types-usage-window'),
                tooltip: CircalogStrings.usageWindow,
                icon: const Icon(Icons.tune),
                onPressed: () => _editUsageWindow(context),
              ),
            ],
          ),
          body: ListView(
            key: const Key('types-list'),
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Card(
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    CircalogStrings.typeExplanation(
                      controller.store.settings.usageWindowDays,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              for (var index = 0; index < types.length; index++)
                _TypeTile(
                  type: types[index],
                  isFirstPinned: index == 0 || !types[index - 1].pinned,
                  isLastPinned:
                      index == types.length - 1 || !types[index + 1].pinned,
                  onTogglePin: () => _togglePin(types[index]),
                  onMoveUp: index == 0 || !types[index - 1].pinned
                      ? null
                      : () => _swapPinned(types[index - 1], types[index]),
                  onMoveDown:
                      index == types.length - 1 || !types[index + 1].pinned
                      ? null
                      : () => _swapPinned(types[index], types[index + 1]),
                  onEdit: () => _editType(context, types[index]),
                ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('type-add'),
            onPressed: () => _editType(context, null),
            icon: const Icon(Icons.add),
            label: const Text(CircalogStrings.addType),
          ),
        );
      },
    );
  }

  Future<void> _togglePin(EventType type) async {
    try {
      if (type.pinned) {
        await controller.store.updateEventType(
          type.copyWith(pinned: false, pinnedPosition: 0),
        );
      } else {
        final next = controller.types
                .where((candidate) => candidate.pinned)
                .map((candidate) => candidate.pinnedPosition)
                .fold<int>(-1, (a, b) => a > b ? a : b) +
            1;
        await controller.store.updateEventType(
          type.copyWith(pinned: true, pinnedPosition: next),
        );
      }
      await controller.reloadTypes();
    } catch (_) {
      // The list stays at committed state; a failure is not shown as saved.
    }
  }

  Future<void> _swapPinned(EventType first, EventType second) async {
    try {
      await controller.store.updateEventType(
        first.copyWith(pinnedPosition: second.pinnedPosition),
      );
      await controller.store.updateEventType(
        second.copyWith(pinnedPosition: first.pinnedPosition),
      );
      await controller.reloadTypes();
    } catch (_) {
      await controller.reloadTypes();
    }
  }

  Future<void> _editUsageWindow(BuildContext context) async {
    final text = TextEditingController(
      text: controller.store.settings.usageWindowDays.toString(),
    );
    final days = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(CircalogStrings.usageWindow),
        content: TextField(
          key: const Key('usage-window-field'),
          controller: text,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: CircalogStrings.usageWindowDays,
            helperText: CircalogStrings.usageWindowHelp,
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(CircalogStrings.cancel),
          ),
          FilledButton(
            key: const Key('usage-window-save'),
            onPressed: () {
              final parsed = int.tryParse(text.text.trim());
              Navigator.of(context).pop(parsed);
            },
            child: const Text(CircalogStrings.save),
          ),
        ],
      ),
    );
    text.dispose();
    if (days == null) {
      return;
    }
    controller.store.settings.usageWindowDays = days;
    await controller.reloadTypes();
  }

  Future<void> _editType(BuildContext context, EventType? existing) async {
    final draft = await showDialog<EventType>(
      context: context,
      builder: (context) => _TypeDialog(
        existing: existing,
        nextPinnedPosition:
            controller.types
                .where((candidate) => candidate.pinned)
                .map((candidate) => candidate.pinnedPosition)
                .fold<int>(-1, (a, b) => a > b ? a : b) +
            1,
      ),
    );
    if (draft == null) {
      return;
    }
    try {
      if (existing == null) {
        await controller.store.createEventType(draft);
      } else {
        await controller.store.updateEventType(draft);
      }
      await controller.reloadTypes();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(CircalogStrings.typeNotSaved)),
        );
      }
    }
  }
}

class _TypeTile extends StatelessWidget {
  const _TypeTile({
    required this.type,
    required this.isFirstPinned,
    required this.isLastPinned,
    required this.onTogglePin,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onEdit,
  });

  final EventType type;
  final bool isFirstPinned;
  final bool isLastPinned;
  final VoidCallback onTogglePin;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final subtitle = <String>[
      type.isInterval
          ? CircalogStrings.interval
          : CircalogStrings.instant,
      if (type.pinned) 'Pinned ${type.pinnedPosition + 1}',
      if (type.isDayMilestone) CircalogStrings.dayMilestone,
      if (type.stageLabels.isNotEmpty)
        'Stages: ${type.stageLabels.join(', ')}',
    ].join(' · ');
    return ListTile(
      key: Key('type-${type.id.value}'),
      contentPadding: EdgeInsets.zero,
      leading: IconButton(
        key: Key('type-pin-${type.id.value}'),
        tooltip: type.pinned
            ? CircalogStrings.unpin
            : CircalogStrings.pin,
        icon: Icon(type.pinned ? Icons.push_pin : Icons.push_pin_outlined),
        onPressed: onTogglePin,
      ),
      title: Text(type.name),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (type.pinned) ...<Widget>[
            IconButton(
              tooltip: CircalogStrings.moveUp,
              onPressed: isFirstPinned ? null : onMoveUp,
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              tooltip: CircalogStrings.moveDown,
              onPressed: isLastPinned ? null : onMoveDown,
              icon: const Icon(Icons.arrow_downward),
            ),
          ],
          IconButton(
            key: Key('type-edit-${type.id.value}'),
            tooltip: CircalogStrings.editType,
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined),
          ),
        ],
      ),
    );
  }
}

class _TypeDialog extends StatefulWidget {
  const _TypeDialog({required this.existing, required this.nextPinnedPosition});

  final EventType? existing;
  final int nextPinnedPosition;

  @override
  State<_TypeDialog> createState() => _TypeDialogState();
}

class _TypeDialogState extends State<_TypeDialog> {
  late final TextEditingController _name;
  late final TextEditingController _stageLabels;
  late EventTypeKind _kind;
  late bool _pinned;
  late bool _dayMilestone;
  String? _issue;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _name = TextEditingController(text: existing?.name ?? '');
    _stageLabels = TextEditingController(
      text: existing?.stageLabels.join(', ') ?? '',
    );
    _kind = existing?.kind ?? EventTypeKind.instant;
    _pinned = existing?.pinned ?? false;
    _dayMilestone = existing?.isDayMilestone ?? false;
  }

  @override
  void dispose() {
    _name.dispose();
    _stageLabels.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? CircalogStrings.addType
            : CircalogStrings.editType,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('type-name'),
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(
                labelText: CircalogStrings.name,
                errorText: _issue,
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<EventTypeKind>(
              key: const Key('type-kind'),
              initialValue: _kind,
              decoration: const InputDecoration(
                labelText: CircalogStrings.kind,
              ),
              items: const <DropdownMenuItem<EventTypeKind>>[
                DropdownMenuItem(
                  value: EventTypeKind.instant,
                  child: Text(CircalogStrings.instant),
                ),
                DropdownMenuItem(
                  value: EventTypeKind.interval,
                  child: Text(CircalogStrings.interval),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    _kind = value;
                  });
                }
              },
            ),
            SwitchListTile(
              key: const Key('type-pinned'),
              contentPadding: EdgeInsets.zero,
              title: const Text(CircalogStrings.pin),
              value: _pinned,
              onChanged: (value) => setState(() {
                _pinned = value;
              }),
            ),
            SwitchListTile(
              key: const Key('type-milestone'),
              contentPadding: EdgeInsets.zero,
              title: const Text(CircalogStrings.dayMilestone),
              value: _dayMilestone,
              onChanged: (value) => setState(() {
                _dayMilestone = value;
              }),
            ),
            TextField(
              key: const Key('type-stage-labels'),
              controller: _stageLabels,
              decoration: const InputDecoration(
                labelText: CircalogStrings.stageLabels,
                helperText: CircalogStrings.stageLabelsHelp,
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(CircalogStrings.cancel),
        ),
        FilledButton(
          key: const Key('type-save'),
          onPressed: _save,
          child: const Text(CircalogStrings.save),
        ),
      ],
    );
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() {
        _issue = CircalogStrings.nameRequired;
      });
      return;
    }
    final labels = <String>[];
    for (final label in _stageLabels.text.split(',')) {
      final trimmed = label.trim();
      if (trimmed.isNotEmpty && !labels.contains(trimmed)) {
        labels.add(trimmed);
      }
    }
    final existing = widget.existing;
    final pinnedPosition = !_pinned
        ? 0
        : existing?.pinned == true
        ? existing!.pinnedPosition
        : widget.nextPinnedPosition;
    Navigator.of(context).pop(
      EventType(
        id: existing?.id ?? EventTypeId(newId()),
        name: name,
        kind: _kind,
        pinned: _pinned,
        pinnedPosition: pinnedPosition,
        isDayMilestone: _dayMilestone,
        stageLabels: labels,
      ),
    );
  }
}

