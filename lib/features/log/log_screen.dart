import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../app/theme.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../log/log_controller.dart';

/// The Log destination. A tap becomes an operation, the receipt appears only
/// after the committed result, and every action is at least 48 logical pixels.
class LogScreen extends StatefulWidget {
  const LogScreen({
    super.key,
    required this.controller,
    this.onEditEvent,
    this.onUndoEvent,
    this.onManagePeople,
  });

  final LogController controller;

  /// Wired when the shared editor is available. Null hides the action instead
  /// of showing a button that cannot act.
  final void Function(EventRecord event)? onEditEvent;
  final void Function(EventRecord event)? onUndoEvent;

  /// Opens local people management. The header switcher changes only the
  /// device-local selection; this action opens the management screen.
  final VoidCallback? onManagePeople;

  @override
  State<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends State<LogScreen> {
  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    if (controller.person == null &&
        !controller.isLoading &&
        controller.loadError == null) {
      unawaited(controller.load());
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final person = controller.person;
        if (person == null) {
          if (controller.loadError != null) {
            return _LoadFailure(controller: controller);
          }
          return const Center(child: CircularProgressIndicator());
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _PersonHeader(
              controller: controller,
              onManagePeople: widget.onManagePeople,
            ),
            if (controller.receipt != null)
              _Receipt(
                controller: controller,
                onEditEvent: widget.onEditEvent,
                onUndoEvent: widget.onUndoEvent,
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: <Widget>[
                    for (final type in controller.types)
                      _TypeTile(controller: controller, type: type),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PersonHeader extends StatelessWidget {
  const _PersonHeader({required this.controller, this.onManagePeople});

  static const String _managePeople = 'manage-people';

  final LogController controller;
  final VoidCallback? onManagePeople;

  @override
  Widget build(BuildContext context) {
    final person = controller.person;
    if (person == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.person_outline,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 8),
          PopupMenuButton<Object>(
            key: const Key('person-switcher'),
            tooltip: CircalogStrings.switchPerson,
            onSelected: (value) {
              if (value == _managePeople) {
                onManagePeople?.call();
              } else {
                controller.switchPerson(value as PersonId);
              }
            },
            itemBuilder: (context) => <PopupMenuEntry<Object>>[
              for (final candidate in controller.people)
                PopupMenuItem<Object>(
                  key: Key('switch-${candidate.id.value}'),
                  value: candidate.id,
                  child: Row(
                    children: <Widget>[
                      if (candidate.id == person.id) ...<Widget>[
                        const Icon(Icons.check, size: 18),
                        const SizedBox(width: 8),
                      ],
                      Text(candidate.displayName),
                    ],
                  ),
                ),
              const PopupMenuDivider(),
              if (onManagePeople != null)
                const PopupMenuItem<Object>(
                  key: Key('manage-people'),
                  value: _managePeople,
                  child: Text(CircalogStrings.managePeople),
                ),
            ],
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  person.displayName,
                  key: const Key('log-person'),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: CircalogColors.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Icon(Icons.arrow_drop_down),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Receipt extends StatelessWidget {
  const _Receipt({
    required this.controller,
    this.onEditEvent,
    this.onUndoEvent,
  });

  final LogController controller;
  final void Function(EventRecord event)? onEditEvent;
  final void Function(EventRecord event)? onUndoEvent;

  @override
  Widget build(BuildContext context) {
    final receipt = controller.receipt!;
    final text = switch (receipt) {
      Saving() => CircalogStrings.saving,
      Saved() => receipt.text,
      Failed() => receipt.text,
      RetryPending() => receipt.text,
    };
    final busy = receipt is Saving || receipt is RetryPending;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        key: const Key('log-receipt'),
        color: CircalogColors.paper,
        elevation: 0,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  if (busy) ...<Widget>[
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      text,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ),
                ],
              ),
              if (receipt is Saved)
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    if (onEditEvent != null)
                      TextButton(
                        onPressed: () => onEditEvent!(receipt.event),
                        child: const Text(CircalogStrings.edit),
                      ),
                    if (onUndoEvent != null)
                      TextButton(
                        onPressed: () => onUndoEvent!(receipt.event),
                        child: const Text(CircalogStrings.undo),
                      ),
                  ],
                ),
              if (receipt is Failed)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: controller.retry,
                    child: const Text(CircalogStrings.retry),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypeTile extends StatelessWidget {
  const _TypeTile({required this.controller, required this.type});

  final LogController controller;
  final EventType type;

  @override
  Widget build(BuildContext context) {
    final active = controller.activeEventFor(type.id);
    final isInterval = type.kind == EventTypeKind.interval;
    final String label;
    if (isInterval) {
      label = active == null
          ? CircalogStrings.startType(type.name)
          : CircalogStrings.endType(type.name);
    } else {
      label = CircalogStrings.logType(type.name);
    }
    String? subtitle;
    if (active != null) {
      subtitle = CircalogStrings.elapsedSince(
        durationLabel(controller.elapsedFor(active)),
        clockLabel(active.start),
      );
    } else if (isInterval && controller.lastClosed?.typeId == type.id) {
      subtitle = CircalogStrings.closedAt(
        clockLabel(controller.lastClosed!.end!),
      );
    } else if (!isInterval) {
      subtitle = CircalogStrings.oneTap;
    }
    return SizedBox(
      width: 220,
      height: 112,
      child: FilledButton.tonal(
        key: Key('tile-${type.id.value}'),
        onPressed: () => controller.onTapType(type.id),
        style: FilledButton.styleFrom(
          minimumSize: const Size(220, 112),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Text(
              label,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (subtitle != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LoadFailure extends StatelessWidget {
  const _LoadFailure({required this.controller});

  final LogController controller;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.error_outline, size: 32),
            const SizedBox(height: 12),
            Text(
              controller.loadError ?? CircalogStrings.localStoreUnavailable,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: controller.load,
              child: const Text(CircalogStrings.retry),
            ),
          ],
        ),
      ),
    );
  }
}
