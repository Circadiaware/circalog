import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/correction.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../../domain/operation.dart';
import '../../domain/person.dart';

/// Explicitly links two or more closed sleep sessions into a chain, shows the
/// resulting chains and removes individual links without filling the recorded
/// gap or changing either session's endpoints.
class SessionLinksScreen extends StatefulWidget {
  const SessionLinksScreen({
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
  State<SessionLinksScreen> createState() => _SessionLinksScreenState();
}

final class _LinkChain {
  const _LinkChain({required this.sessions, required this.links});

  final List<EventRecord> sessions;
  final List<EventSessionLink> links;
}

class _SessionLinksScreenState extends State<SessionLinksScreen> {
  List<EventRecord> _sessions = const <EventRecord>[];
  Map<EventId, EventRecord> _byId = const <EventId, EventRecord>{};
  List<EventSessionLink> _links = const <EventSessionLink>[];
  final Set<EventId> _selected = <EventId>{};
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SessionLinksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.person.id != widget.person.id ||
        oldWidget.store != widget.store) {
      _selected.clear();
      _error = null;
      _message = null;
      _load();
    }
  }

  EventTypeId? get _sleepTypeId {
    for (final type in widget.types) {
      if (type.id == const EventTypeId('t-sleep')) {
        return type.id;
      }
    }
    for (final type in widget.types) {
      if (type.name.toLowerCase() == 'sleep') {
        return type.id;
      }
    }
    return null;
  }

  EventType? _typeFor(EventTypeId id) {
    for (final type in widget.types) {
      if (type.id == id) {
        return type;
      }
    }
    return null;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
    });
    try {
      final all = await widget.store.history(
        widget.person.id,
        includeDeleted: true,
      );
      final byId = <EventId, EventRecord>{for (final event in all) event.id: event};
      final sleepId = _sleepTypeId;
      final sessions = <EventRecord>[
        for (final event in all)
          if (!event.isDeleted &&
              sleepId != null &&
              event.typeId == sleepId &&
              event.personId == widget.person.id)
            event,
      ]..sort((a, b) {
          final byStart = a.start.utc.compareTo(b.start.utc);
          return byStart != 0 ? byStart : a.id.value.compareTo(b.id.value);
        });
      final linkMap = <SessionLinkId, EventSessionLink>{};
      for (final event in all) {
        for (final link in await widget.store.sessionLinksFor(event.id)) {
          if (byId.containsKey(link.earlierId) &&
              byId.containsKey(link.laterId)) {
            linkMap[link.id] = link;
          }
        }
      }
      final links = linkMap.values.toList()
        ..sort((a, b) {
          final byEarlier = byId[a.earlierId]!.start.utc.compareTo(
            byId[b.earlierId]!.start.utc,
          );
          if (byEarlier != 0) {
            return byEarlier;
          }
          final byLater = byId[a.laterId]!.start.utc.compareTo(
            byId[b.laterId]!.start.utc,
          );
          return byLater != 0 ? byLater : a.id.value.compareTo(b.id.value);
        });
      if (!mounted) {
        return;
      }
      setState(() {
        _byId = byId;
        _sessions = sessions;
        _links = links;
        _selected.removeWhere((id) => !sessions.any((event) => event.id == id && event.end != null));
        _loading = false;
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

  bool _isValidSelection(List<EventRecord> sorted) {
    if (sorted.length < 2) {
      return false;
    }
    for (var index = 0; index < sorted.length - 1; index++) {
      final earlier = sorted[index];
      final later = sorted[index + 1];
      final end = earlier.end;
      if (end == null ||
          !earlier.start.utc.isBefore(later.start.utc) ||
          later.start.utc.isBefore(end.utc)) {
        return false;
      }
    }
    return true;
  }

  List<EventRecord> _selectedSessions() {
    return <EventRecord>[
      for (final event in _sessions)
        if (_selected.contains(event.id)) event,
    ]..sort((a, b) => a.start.utc.compareTo(b.start.utc));
  }

  void _toggle(EventRecord event, bool selected) {
    if (_busy || event.end == null) {
      return;
    }
    setState(() {
      if (selected) {
        _selected.add(event.id);
      } else {
        _selected.remove(event.id);
      }
      _error = null;
      _message = null;
    });
  }

  Future<void> _applyLinks() async {
    final sorted = _selectedSessions();
    if (!_isValidSelection(sorted)) {
      setState(() {
        _error = CircalogStrings.sleepLinksInvalid;
        _message = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    var changed = false;
    String? failure;
    for (var index = 0; index < sorted.length - 1; index++) {
      final earlier = sorted[index];
      final later = sorted[index + 1];
      final result = await widget.store.apply(
        LinkSessions(
          operationId: OperationId(newId()),
          personId: widget.person.id,
          requestedAt: widget.clock.now().utc,
          earlierId: earlier.id,
          laterId: later.id,
          expectedEarlierRevision: earlier.revisionId,
          expectedLaterRevision: later.revisionId,
        ),
      );
      switch (result) {
        case Committed():
        case AlreadyApplied():
          changed = true;
        case RevisionConflict():
          failure = CircalogStrings.sleepLinksConflict;
        case Rejected(:final issue):
          failure = issue.message;
      }
      if (failure != null) {
        break;
      }
    }
    await _load();
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = false;
      if (failure == null) {
        _selected.clear();
        _message = CircalogStrings.sleepLinksLinked;
      } else {
        _error = failure;
      }
    });
    if (changed) {
      widget.onChanged?.call();
    }
  }

  Future<void> _unlink(EventSessionLink link) async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    final result = await widget.store.apply(
      UnlinkSessions(
        operationId: OperationId(newId()),
        personId: widget.person.id,
        requestedAt: widget.clock.now().utc,
        earlierId: link.earlierId,
        laterId: link.laterId,
      ),
    );
    final failure = switch (result) {
      Committed() || AlreadyApplied() => null,
      RevisionConflict() => CircalogStrings.sleepLinksConflict,
      Rejected(:final issue) => issue.message,
    };
    await _load();
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = false;
      if (failure == null) {
        _message = CircalogStrings.sleepLinksUnlinked;
      } else {
        _error = failure;
      }
    });
    if (failure == null) {
      widget.onChanged?.call();
    }
  }

  List<_LinkChain> _chains() {
    final parent = <EventId, EventId>{};
    EventId find(EventId id) {
      var root = id;
      while (parent[root] != null && parent[root] != root) {
        root = parent[root]!;
      }
      return root;
    }

    void union(EventId a, EventId b) {
      parent.putIfAbsent(a, () => a);
      parent.putIfAbsent(b, () => b);
      final rootA = find(a);
      final rootB = find(b);
      if (rootA != rootB) {
        parent[rootB] = rootA;
      }
    }

    for (final link in _links) {
      union(link.earlierId, link.laterId);
    }
    final groups = <EventId, List<EventSessionLink>>{};
    for (final link in _links) {
      groups.putIfAbsent(find(link.earlierId), () => <EventSessionLink>[]).add(link);
    }
    final chains = <_LinkChain>[];
    for (final links in groups.values) {
      final sessionIds = <EventId>{
        for (final link in links) ...<EventId>[link.earlierId, link.laterId],
      };
      final sessions = <EventRecord>[
        for (final id in sessionIds)
          if (_byId[id] != null) _byId[id]!,
      ]..sort((a, b) => a.start.utc.compareTo(b.start.utc));
      chains.add(_LinkChain(sessions: sessions, links: links));
    }
    chains.sort((a, b) {
      final aStart = a.sessions.isEmpty ? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true) : a.sessions.first.start.utc;
      final bStart = b.sessions.isEmpty ? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true) : b.sessions.first.start.utc;
      return aStart.compareTo(bStart);
    });
    return chains;
  }

  String _sessionRange(EventRecord event) {
    final start = '${dateLabel(event.start)} ${clockLabel(event.start)}';
    final end = event.end;
    if (end == null) {
      return '$start · ${CircalogStrings.sleepLinksOpen}';
    }
    return '$start → ${dateLabel(end)} ${clockLabel(end)}';
  }

  String _eventLabel(EventRecord event) {
    final type = _typeFor(event.typeId);
    return '${type?.name ?? CircalogStrings.entry} · '
        '${dateLabel(event.start)} ${clockLabel(event.start)}';
  }

  @override
  Widget build(BuildContext context) {
    final chains = _chains();
    final selectedValid = _isValidSelection(_selectedSessions());
    final showInvalid = _selected.length >= 2 && !selectedValid;
    return Scaffold(
      appBar: AppBar(title: const Text(CircalogStrings.sleepLinksTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Text(CircalogStrings.sleepLinksExplanation),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _error!,
              key: const Key('session-links-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_message != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _message!,
              key: const Key('session-links-message'),
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            CircalogStrings.sleepLinksSessionsTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(CircalogStrings.sleepLinksSelectHelp),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text(CircalogStrings.loading)),
            )
          else if (_sessions.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(CircalogStrings.emptyHistory),
            )
          else
            for (final event in _sessions)
              CheckboxListTile(
                key: Key('session-link-select-${event.id.value}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _selected.contains(event.id) && event.end != null,
                onChanged: _busy || event.end == null
                    ? null
                    : (value) => _toggle(event, value == true),
                title: Text(
                  '${widget.person.displayName} · '
                  '${_typeFor(event.typeId)?.name ?? CircalogStrings.entry}',
                ),
                subtitle: Text(_sessionRange(event)),
              ),
          if (showInvalid) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              CircalogStrings.sleepLinksInvalid,
              key: const Key('session-links-invalid'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(
              key: const Key('session-link-apply'),
              onPressed: _busy || _selected.length < 2 ? null : _applyLinks,
              child: const Text(CircalogStrings.sleepLinksLink),
            ),
          ),
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 8),
          Text(
            CircalogStrings.sleepLinksChainsTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          if (_links.isEmpty)
            const Text(
              CircalogStrings.sleepLinksNone,
              key: Key('session-links-empty'),
            )
          else
            for (var index = 0; index < chains.length; index++)
              _ChainCard(
                index: index,
                chain: chains[index],
                byId: _byId,
                sessionText: _sessionRange,
                eventLabel: _eventLabel,
                busy: _busy,
                onUnlink: _unlink,
              ),
        ],
      ),
    );
  }
}

class _ChainCard extends StatelessWidget {
  const _ChainCard({
    required this.index,
    required this.chain,
    required this.byId,
    required this.sessionText,
    required this.eventLabel,
    required this.busy,
    required this.onUnlink,
  });

  final int index;
  final _LinkChain chain;
  final Map<EventId, EventRecord> byId;
  final String Function(EventRecord) sessionText;
  final String Function(EventRecord) eventLabel;
  final bool busy;
  final Future<void> Function(EventSessionLink) onUnlink;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: Key('session-links-chain-$index'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              CircalogStrings.sleepLinksChainTitle(chain.sessions.length),
              key: Key('session-links-chain-title-$index'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            for (final session in chain.sessions)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  session.isDeleted
                      ? '${sessionText(session)} · ${CircalogStrings.deleted}'
                      : sessionText(session),
                  key: Key('session-links-chain-session-${session.id.value}'),
                ),
              ),
            const Divider(),
            for (final link in chain.links)
              if (byId[link.earlierId] case final earlier?)
                if (byId[link.laterId] case final later?)
                  ListTile(
                    key: Key(
                      'session-link-${link.earlierId.value}-${link.laterId.value}',
                    ),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('${eventLabel(earlier)} → ${eventLabel(later)}'),
                    subtitle: const Text(CircalogStrings.sleepLinksGapPreserved),
                    trailing: TextButton(
                      key: Key(
                        'session-link-unlink-${link.earlierId.value}-${link.laterId.value}',
                      ),
                      onPressed: busy ? null : () => onUnlink(link),
                      child: const Text(CircalogStrings.sleepLinksUnlink),
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}
