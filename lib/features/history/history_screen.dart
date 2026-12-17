import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/responsive.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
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
    this.initialTypeId,
  });

  final LocalStore store;
  final Person person;
  final List<EventType> types;
  final Clock clock;
  final VoidCallback? onChanged;

  /// Optional initial type filter used by Log's Entries shortcut. Normal
  /// History mounts leave this null and keep the all-types default.
  final EventTypeId? initialTypeId;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<EventRecord> _events = const <EventRecord>[];
  Map<EventId, EventDetails> _details = const <EventId, EventDetails>{};
  Set<EventId> _incomplete = const <EventId>{};
  Set<EventId> _disputed = const <EventId>{};
  List<Tag> _allTags = const <Tag>[];
  List<Question> _questions = const <Question>[];
  bool _showDeleted = false;

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _answerController = TextEditingController();
  String _query = '';
  Set<EventTypeId> _typeFilters = <EventTypeId>{};
  Set<String> _tagFilters = <String>{};
  QuestionId? _answerQuestionId;
  String _answerQuery = '';

  /// The row selected in the wide detail pane. It survives a resize and is
  /// cleared when the person changes or the entry is no longer listed.
  EventId? _selectedId;
  bool _loading = true;
  String? _error;

  @override
  void dispose() {
    _searchController.dispose();
    _answerController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialTypeId != null) {
      _typeFilters = <EventTypeId>{widget.initialTypeId!};
    }
    _load();
  }

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.person.id != widget.person.id ||
        oldWidget.store != widget.store) {
      _searchController.clear();
      _answerController.clear();
      setState(() {
        _events = const <EventRecord>[];
        _details = const <EventId, EventDetails>{};
        _incomplete = const <EventId>{};
        _disputed = const <EventId>{};
        _allTags = const <Tag>[];
        _questions = const <Question>[];
        _query = '';
        _typeFilters = widget.initialTypeId == null
            ? <EventTypeId>{}
            : <EventTypeId>{widget.initialTypeId!};
        _tagFilters = <String>{};
        _answerQuestionId = null;
        _answerQuery = '';
        _selectedId = null;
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
      final disputed = await widget.store.disputedEventIds(widget.person.id);
      final allTags = await widget.store.tags();
      final questions = await widget.store.questions();
      if (!mounted) {
        return;
      }
      setState(() {
        _events = events;
        _details = details;
        _incomplete = incomplete;
        _disputed = disputed;
        _allTags = allTags;
        _questions = questions;
        if (_selectedId != null &&
            !events.any((event) => event.id == _selectedId)) {
          _selectedId = null;
        }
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= circalogWideBreakpoint;
        return Column(
          children: <Widget>[
            _buildFilters(context),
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
              child: ResponsivePanes(
                secondaryWidth: 360,
                primary: _buildList(wide),
                secondary: _buildDetail(context),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildFilters(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
          TextField(
            key: const Key('history-search'),
            controller: _searchController,
            decoration: const InputDecoration(
              labelText: CircalogStrings.historySearch,
              prefixIcon: Icon(Icons.search),
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (final type in widget.types)
                FilterChip(
                  key: Key('history-filter-type-${type.id.value}'),
                  label: Text(type.name),
                  selected: _typeFilters.contains(type.id),
                  onSelected: (selected) {
                    setState(() {
                      final next = <EventTypeId>{..._typeFilters};
                      if (selected) {
                        next.add(type.id);
                      } else {
                        next.remove(type.id);
                      }
                      _typeFilters = next;
                    });
                  },
                ),
              for (final tag in _allTags)
                FilterChip(
                  key: Key('history-filter-tag-${tag.name}'),
                  label: Text(tag.name),
                  selected: _tagFilters.contains(tag.name),
                  onSelected: (selected) {
                    setState(() {
                      final next = <String>{..._tagFilters};
                      if (selected) {
                        next.add(tag.name);
                      } else {
                        next.remove(tag.name);
                      }
                      _tagFilters = next;
                    });
                  },
                ),
              if (_questions.isNotEmpty)
                SizedBox(
                  width: 200,
                  child: DropdownButton<QuestionId?>(
                    key: const Key('history-filter-question'),
                    value: _answerQuestionId,
                    hint: const Text(CircalogStrings.answerFilter),
                    isExpanded: true,
                    items: <DropdownMenuItem<QuestionId?>>[
                      for (final question in _questions)
                        DropdownMenuItem<QuestionId?>(
                          value: question.id,
                          child: Text(question.prompt),
                        ),
                    ],
                    onChanged: (value) {
                      setState(() => _answerQuestionId = value);
                    },
                  ),
                ),
              if (_answerQuestionId != null)
                SizedBox(
                  width: 160,
                  child: TextField(
                    key: const Key('history-filter-answer'),
                    controller: _answerController,
                    decoration: const InputDecoration(
                      labelText: CircalogStrings.answerFilter,
                      isDense: true,
                    ),
                    onChanged: (value) =>
                        setState(() => _answerQuery = value),
                  ),
                ),
              TextButton(
                key: const Key('history-show-all'),
                onPressed: _showAllFilters,
                child: const Text(CircalogStrings.showAll),
              ),
            ],
          ),
        ],
        ),
      ),
    );
  }

  void _showAllFilters() {
    _searchController.clear();
    _answerController.clear();
    setState(() {
      _query = '';
      _typeFilters = <EventTypeId>{};
      _tagFilters = <String>{};
      _answerQuestionId = null;
      _answerQuery = '';
    });
  }

  bool _matchesFilters(EventRecord event) {
    if (_typeFilters.isNotEmpty && !_typeFilters.contains(event.typeId)) {
      return false;
    }
    final details = _details[event.id];
    final tags = details?.tags ?? const <Tag>[];
    if (_tagFilters.isNotEmpty) {
      final names = <String>{
        for (final tag in tags) tag.name.toLowerCase(),
      };
      for (final wanted in _tagFilters) {
        if (!names.contains(wanted.toLowerCase())) {
          return false;
        }
      }
    }
    if (_answerQuestionId != null) {
      final answer = details?.answers[_answerQuestionId];
      if (answer == null || answer.trim().isEmpty) {
        return false;
      }
      final wanted = _answerQuery.trim().toLowerCase();
      if (wanted.isNotEmpty && !answer.toLowerCase().contains(wanted)) {
        return false;
      }
    }
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) {
      return true;
    }
    final type = _typeFor(event.typeId);
    final buffer = StringBuffer()
      ..write(type?.name ?? '')
      ..write(' ')
      ..write(widget.person.displayName)
      ..write(' ')
      ..write(event.note)
      ..write(' ')
      ..write(_timeLine(event));
    for (final tag in tags) {
      buffer.write(' ${tag.name}');
    }
    if (details != null) {
      for (final answer in details.answers.values) {
        buffer.write(' $answer');
      }
    }
    return buffer.toString().toLowerCase().contains(query);
  }

  List<EventRecord> _visibleEvents() {
    return <EventRecord>[
      for (final event in _events)
        if (_matchesFilters(event)) event,
    ];
  }

  String _dateKey(EventRecord event) {
    final local = event.start.local;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  String _dateHeader(EventRecord event) {
    final local = event.start.local;
    return '${shortDateLabel(local)} ${local.year}';
  }

  Widget _buildList(bool wide) {
    final visible = _visibleEvents();
    if (_events.isEmpty) {
      return const Center(child: Text(CircalogStrings.emptyHistory));
    }
    if (visible.isEmpty) {
      return const Center(
        child: Text(CircalogStrings.noMatchingEntries),
      );
    }
    final items = <Object>[];
    String? lastDate;
    for (final event in visible) {
      final key = _dateKey(event);
      if (key != lastDate) {
        items.add(_DateHeaderItem(event: event, label: _dateHeader(event)));
        lastDate = key;
      }
      items.add(event);
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        if (item is _DateHeaderItem) {
          final key = _dateKey(item.event);
          return Padding(
            key: Key('history-date-$key'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              item.label,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          );
        }
        return _buildRow(item as EventRecord, wide);
      },
    );
  }

  Widget _buildRow(EventRecord event, bool wide) {
    final type = _typeFor(event.typeId);
    final details = _details[event.id];
    final incomplete = _incomplete.contains(event.id);
    final deleted = event.isDeleted;
    return ListTile(
      key: Key('history-${event.id.value}'),
      selected: wide && event.id == _selectedId,
      title: Text(
        '${widget.person.displayName} · '
        '${type?.name ?? 'Entry'}'
        '${deleted ? ' · ${CircalogStrings.deleted}' : ''}',
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(_timeLine(event)),
          if (_disputed.contains(event.id))
            const Text('Disputed · Review in More → Data & devices'),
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
          if (deleted)
            IconButton(
              key: Key('history-restore-${event.id.value}'),
              tooltip: CircalogStrings.restore,
              icon: const Icon(Icons.restore_from_trash),
              onPressed: () => _restore(event),
            )
          else ...<Widget>[
            if (incomplete)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Badge(
                  key: Key('history-incomplete-${event.id.value}'),
                  label: const Text(CircalogStrings.incomplete),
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
      // Wide History selects the row and shows its details beside the
      // list. Narrow History opens the full editor directly.
      onTap: deleted
          ? null
          : wide
          ? () => setState(() => _selectedId = event.id)
          : () => _openEditor(event, type),
    );
  }

  /// The detail pane. It reads the same loaded rows and details as the list, so
  /// no second query can disagree with what is selected.
  Widget _buildDetail(BuildContext context) {
    EventRecord? selected;
    for (final event in _events) {
      if (event.id == _selectedId) {
        selected = event;
        break;
      }
    }
    if (selected == null) {
      return const Center(
        key: Key('history-detail-empty'),
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(CircalogStrings.selectEntry),
        ),
      );
    }
    final event = selected;
    final type = _typeFor(event.typeId);
    final details = _details[event.id];
    final incomplete = _incomplete.contains(event.id);
    final deleted = event.isDeleted;
    return Container(
      key: const Key('history-detail'),
      child: ListView(
        key: Key('history-detail-${event.id.value}'),
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Text(
            '${widget.person.displayName} · '
            '${type?.name ?? CircalogStrings.entry}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(_timeLine(event)),
          if (details != null && details.tags.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              CircalogStrings.tagsLine(
                details.tags.map((tag) => tag.name).join(', '),
              ),
            ),
          ],
          if (event.note.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              CircalogStrings.note,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(event.note),
          ],
          if (incomplete) ...<Widget>[
            const SizedBox(height: 12),
            const Badge(label: Text(CircalogStrings.incomplete)),
          ],
          if (deleted) ...<Widget>[
            const SizedBox(height: 12),
            const Text(CircalogStrings.deleted),
          ],
          const SizedBox(height: 20),
          if (!deleted)
            FilledButton(
              key: const Key('history-detail-edit'),
              onPressed: type == null ? null : () => _openEditor(event, type),
              child: const Text(CircalogStrings.editEntry),
            ),
          const SizedBox(height: 8),
          if (deleted)
            OutlinedButton(
              key: const Key('history-detail-restore'),
              onPressed: () => _restore(event),
              child: const Text(CircalogStrings.restore),
            )
          else
            OutlinedButton(
              key: const Key('history-detail-delete'),
              onPressed: () => _delete(event),
              child: const Text(CircalogStrings.deleteEntry),
            ),
        ],
      ),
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

final class _DateHeaderItem {
  const _DateHeaderItem({required this.event, required this.label});

  final EventRecord event;
  final String label;
}
