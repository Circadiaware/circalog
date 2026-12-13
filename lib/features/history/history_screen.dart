import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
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
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final events = await widget.store.history(widget.person.id);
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
    if (_events.isEmpty) {
      return const Center(child: Text(CircalogStrings.emptyHistory));
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _events.length,
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final event = _events[index];
        final type = _typeFor(event.typeId);
        final details = _details[event.id];
        final incomplete = _incomplete.contains(event.id);
        return ListTile(
          key: Key('history-${event.id.value}'),
          title: Text(
            '${widget.person.displayName} · ${type?.name ?? 'Entry'}',
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_timeLine(event)),
              if (details != null && details.tags.isNotEmpty)
                Text(
                  CircalogStrings.tagsLine(
                    details.tags.map((tag) => tag.name).join(', '),
                  ),
                  key: Key('history-tags-${event.id.value}'),
                ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (incomplete)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Badge(
                    key: Key('history-incomplete-${event.id.value}'),
                    label: const Text(CircalogStrings.incomplete),
                  ),
                ),
              const Icon(Icons.chevron_right),
            ],
          ),
          onTap: () => _openEditor(event, type),
        );
      },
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
}
