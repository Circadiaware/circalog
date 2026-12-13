import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../../domain/operation.dart';
import '../../domain/person.dart';
import '../../domain/question.dart';
import '../editor/editor_controller.dart';
import '../editor/event_editor.dart';

/// History ordered by start descending. Every row opens the shared editor; a
/// successful save reloads this list and notifies the shell so the Log tiles
/// also refresh from committed state.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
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
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<EventRecord> _events = const <EventRecord>[];
  Map<EventId, EventDetails> _details = const <EventId, EventDetails>{};
  Set<EventId> _incomplete = const <EventId>{};
  bool _showDeleted = false;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.person.id != widget.person.id ||
        oldWidget.store != widget.store) {
      setState(() {
        _events = const <EventRecord>[];
        _details = const <EventId, EventDetails>{};
        _incomplete = const <EventId>{};
        _loading = true;
        _error = null;
      });
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final events = await widget.store.history(
        widget.person.id,
        includeDeleted: _showDeleted,
      );
      final details = <EventId, EventDetails>{};
      for (final event in events) {
        details[event.id] = await widget.store.detailsFor(event);
      }
      final incomplete = await widget.store.incompleteEventIds(
        widget.person.id,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _events = events;
        _details = details;
        _incomplete = incomplete;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _error = CircalogStrings.localStoreUnavailable;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: Text(CircalogStrings.loading));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(_error!),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  setState(() {
                    _loading = true;
                  });
                  _load();
                },
                child: const Text(CircalogStrings.retry),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      children: <Widget>[
        SwitchListTile(
          key: const Key('history-show-deleted'),
          title: const Text(CircalogStrings.showDeleted),
          value: _showDeleted,
          onChanged: (value) {
            setState(() {
              _showDeleted = value;
              _loading = true;
            });
            _load();
          },
        ),
        const Divider(height: 1),
        Expanded(
          child: _events.isEmpty
              ? const Center(child: Text(CircalogStrings.emptyHistory))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _events.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final event = _events[index];
                    final type = _typeFor(event.typeId);
                    final details = _details[event.id];
                    final incomplete = _incomplete.contains(event.id);
                    final deleted = event.isDeleted;
                    return ListTile(
                      key: Key('history-${event.id.value}'),
                      title: Text(
                        '${widget.person.displayName} · '
                        '${type?.name ?? 'Entry'}'
                        '${deleted ? ' · ${CircalogStrings.deleted}' : ''}',
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(_timeLine(event)),
                          if (details != null && details.tags.isNotEmpty)
                            Text(
                              CircalogStrings.tagsLine(
                                details.tags
                                    .map((tag) => tag.name)
                                    .join(', '),
                              ),
                              key: Key('history-tags-${event.id.value}'),
                            ),
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (deleted)
                            IconButton(
                              key: Key(
                                'history-restore-${event.id.value}',
                              ),
                              tooltip: CircalogStrings.restore,
                              icon: const Icon(Icons.restore_from_trash),
                              onPressed: () => _restore(event),
                            )
                          else ...<Widget>[
                            if (incomplete)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Badge(
                                  key: Key(
                                    'history-incomplete-${event.id.value}',
                                  ),
                                  label: const Text(
                                    CircalogStrings.incomplete,
                                  ),
                                ),
                              ),
                            IconButton(
                              key: Key('history-delete-${event.id.value}'),
                              tooltip: CircalogStrings.deleteEntry,
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _delete(event),
                            ),
                            const Icon(Icons.chevron_right),
                          ],
                        ],
                      ),
                      onTap: deleted
                          ? null
                          : () => _openEditor(event, type),
                    );
                  },
                ),
        ),
      ],
    );
  }

  String _timeLine(EventRecord event) {
    final start = '${dateLabel(event.start)} ${clockLabel(event.start)}';
    final end = event.end;
    if (end == null) {
      return '$start · ${CircalogStrings.open}';
    }
    return '$start → ${dateLabel(end)} ${clockLabel(end)} · '
        '${durationLabel(event.duration!)}';
  }

  EventType? _typeFor(EventTypeId typeId) {
    for (final type in widget.types) {
      if (type.id == typeId) {
        return type;
      }
    }
    return null;
  }

  Future<void> _openEditor(EventRecord event, EventType? type) async {
    if (type == null) {
      return;
    }
    final controller = EditorController(
      store: widget.store,
      event: event,
      type: type,
      person: widget.person,
      clock: widget.clock,
    );
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (context) => EventEditor(controller: controller),
      ),
    );
    controller.dispose();
    if (saved == true) {
      await _load();
      widget.onChanged?.call();
    }
  }

  Future<void> _delete(EventRecord event) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(CircalogStrings.deleteEntry),
        content: const Text(CircalogStrings.deleteEntryConfirm),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text(CircalogStrings.cancel),
          ),
          FilledButton(
            key: const Key('history-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(CircalogStrings.delete),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    final result = await widget.store.apply(
      DeleteEvent(
        operationId: OperationId(newId()),
        personId: widget.person.id,
        requestedAt: widget.clock.now().utc,
        eventId: event.id,
        expectedRevision: event.revisionId,
      ),
    );
    if (!mounted) {
      return;
    }
    if (result is Committed || result is AlreadyApplied) {
      await _load();
      widget.onChanged?.call();
    } else {
      _showFailure();
    }
  }

  Future<void> _restore(EventRecord event) async {
    final result = await widget.store.apply(
      RestoreEvent(
        operationId: OperationId(newId()),
        personId: widget.person.id,
        requestedAt: widget.clock.now().utc,
        eventId: event.id,
        expectedRevision: event.revisionId,
      ),
    );
    if (!mounted) {
      return;
    }
    if (result is Committed || result is AlreadyApplied) {
      await _load();
      widget.onChanged?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(CircalogStrings.entryRestored)),
        );
      }
    } else {
      _showFailure();
    }
  }

  void _showFailure() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text(CircalogStrings.changeNotSaved)),
    );
  }
}
