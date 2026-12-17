import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/night_mode.dart';
import '../../app/responsive.dart';
import '../../app/semantics.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/interruption.dart';
import '../../domain/person.dart';
import '../../domain/question.dart';
import '../graph/graph_controller.dart';
import '../graph/graph_screen.dart' show GraphDraftPane;
import '../history/history_screen.dart';
import '../light/light_capture.dart';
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
    this.nightMode,
  });

  final LogController controller;

  /// Wired when the shared editor is available. Null hides the action instead
  /// of showing a button that cannot act.
  final void Function(EventRecord event)? onEditEvent;
  final void Function(EventRecord event)? onUndoEvent;

  /// Opens local people management. The header switcher changes only the
  /// device-local selection; this action opens the management screen.
  final VoidCallback? onManagePeople;

  /// The device-local Night setting. Null keeps the day presentation, which is
  /// what a standalone test or a platform without the setting sees.
  final NightMode? nightMode;

  @override
  State<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends State<LogScreen> {
  QuestionPrompt? _shownPrompt;
  final _receiptAnchor = GlobalKey();
  LogReceipt? _shownReceipt;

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
      listenable: Listenable.merge(<Listenable?>[
        widget.controller,
        widget.nightMode,
      ]),
      builder: (context, _) {
        final controller = widget.controller;
        final person = controller.person;
        final hideTime = widget.nightMode?.hidesTime ?? false;
        if (_shownReceipt != controller.receipt) {
          _shownReceipt = controller.receipt;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final anchor = _receiptAnchor.currentContext;
            if (anchor != null) {
              Scrollable.ensureVisible(anchor, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
            }
          });
        }
        if (person == null) {
          if (controller.loadError != null) {
            return _LoadFailure(controller: controller);
          }
          return const Center(child: CircularProgressIndicator());
        }
        final prompt = controller.pendingPrompt;
        if (prompt != null && !identical(prompt, _shownPrompt)) {
          _shownPrompt = prompt;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              unawaited(_openPrompt(prompt));
            }
          });
        }
        return CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            // Escape cancels the pending Undo confirmation before it can write.
            // Dialogs keep their own Escape handling through the route above.
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (controller.pendingUndoDifference != null) {
                controller.cancelUndo();
              }
            },
          },
          child: LayoutBuilder(builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Keep the tiles reachable in short landscape windows, including with enlarged text and an additional measurement line.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (constraints.maxHeight - 120).clamp(
                    constraints.maxHeight * 0.42,
                    constraints.maxHeight * 0.8,
                  ),
                ),
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _PersonHeader(
                        controller: controller,
                        nightMode: widget.nightMode,
                        onManagePeople: widget.onManagePeople,
                      ),
                      if (controller.receipt != null)
                        _Receipt(
                          statusKey: _receiptAnchor,
                          controller: controller,
                          hideTime: hideTime,
                          onEditEvent: widget.onEditEvent,
                          onUndoEvent: widget.onUndoEvent,
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: ResponsivePanes(
                  secondaryWidth: 320,
                  primary: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: RovingFocusGroup(
                      id: 'tiles',
                      count: controller.types.length,
                      itemBuilder: (context, index, node) => _TypeTile(
                        controller: controller,
                        type: controller.types[index],
                        focusNode: node,
                        hideTime: hideTime,
                      ),
                    ),
                  ),
                  secondary: _RecentEntries(
                    controller: controller,
                    hideTime: hideTime,
                    onEditEvent: widget.onEditEvent,
                  ),
                ),
              ),
            ],
          )),
        );
      },
    );
  }

  Future<void> _openPrompt(QuestionPrompt prompt) async {
    final answers = await showDialog<Map<QuestionId, String?>>(
      context: context,
      barrierDismissible: true,
      builder: (context) => _QuestionPromptDialog(prompt: prompt),
    );
    if (!mounted) {
      return;
    }
    final controller = widget.controller;
    if (answers != null) {
      await controller.submitPrompt(answers);
    } else {
      controller.skipPrompt();
    }
    _shownPrompt = null;
  }
}
class _PersonHeader extends StatelessWidget {
  const _PersonHeader({
    required this.controller,
    this.onManagePeople,
    this.nightMode,
  });

  static const String _managePeople = 'manage-people';

  final LogController controller;
  final VoidCallback? onManagePeople;
  final NightMode? nightMode;

  @override
  Widget build(BuildContext context) {
    final person = controller.person;
    if (person == null) {
      return const SizedBox.shrink();
    }
    final night = nightMode;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      // A Wrap lets an enlarged person name, the Night badge and the reveal
      // action move to another line instead of forcing a horizontal overflow.
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Icon(
            Icons.person_outline,
            color: Theme.of(context).colorScheme.primary,
          ),
          VisibleFocusScope(
            ringKey: const Key('focus-ring-person'),
            child: Builder(
              builder: (buttonContext) => TextButton(
                key: const Key('person-switcher'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(48, 48),
                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                ),
                onPressed: controller.isSaving
                    ? null
                    : () => _openPersonMenu(buttonContext, person),
                // The visible name and arrow are replaced by one complete
                // spoken label. Keep the label on the bounded button node
                // itself: a container here would split it into an unlabeled
                // button plus a non-clickable child view.
                child: Semantics(
                  label: formatSemanticsLabel(<String>[
                    controller.ownerLabel(person),
                    CircalogStrings.switchPersonSpoken,
                  ]),
                  child: ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Flexible(child: Text(
                            controller.ownerLabel(person),
                            key: const Key('log-person'),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                          )),
                          const Icon(Icons.arrow_drop_down),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          for (final other in controller.people)
            if (other.id != person.id && controller.needsRetry(other.id))
              TextButton(
                onPressed: controller.isSaving
                    ? null
                    : () => controller.switchPerson(other.id),
                child: Text(
                  '${other.displayName} · ${CircalogStrings.notSavedNoTime}',
                  semanticsLabel: formatSemanticsLabel([
                    other.displayName,
                    CircalogStrings.notSavedNoTime,
                    CircalogStrings.switchPersonSpoken,
                  ]),
                ),
              ),
          if (night != null) ...<Widget>[
            if (night.enabled)
              // The badge is visual only. The Night toggle already exposes the
              // mode and its state; a separate semantics node here merged into
              // a body-sized label on Android.
              ExcludeSemantics(
                child: Container(
                  key: const Key('night-badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(CircalogStrings.night),
                ),
              ),
            IconButton(
              key: const Key('night-toggle'),
              tooltip: CircalogStrings.nightMode,
              isSelected: night.enabled,
              icon: const Icon(Icons.dark_mode_outlined),
              selectedIcon: const Icon(Icons.dark_mode),
              onPressed: () => night.setEnabled(!night.enabled),
            ),
            if (night.hidesTime)
              TextButton(
                key: const Key('night-reveal'),
                onPressed: night.reveal,
                child: const Text(CircalogStrings.revealTime),
              )
            else if (night.enabled)
              TextButton(
                key: const Key('night-conceal'),
                onPressed: night.conceal,
                child: const Text(CircalogStrings.hideTime),
              ),
          ],
          if (controller.supportsLightSetting)
            Semantics(
              toggled: controller.lightEnabled,
              label: CircalogStrings.autoLightHint,
              child: TextButton(
                key: const Key('light-toggle'),
                onPressed: () => controller.setLightEnabled(!controller.lightEnabled),
                child: Text(controller.lightEnabled
                    ? CircalogStrings.autoLightOn
                    : CircalogStrings.autoLightOff),
              ),
            ),
          if (controller.lightSettingNotSaved)
            const Text(CircalogStrings.lightSettingError),
        ],
      ),
    );
  }

  /// Opens the person menu from a bounded button. Using showMenu keeps the
  /// button's semantics node limited to the switcher control; a PopupMenuButton
  /// here produced a body-sized button node that contained the Night controls
  /// and the tiles.
  Future<void> _openPersonMenu(BuildContext context, Person person) async {
    final box = context.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) {
      return;
    }
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        box.localToGlobal(Offset.zero, ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );
    final selected = await showMenu<Object>(
      context: context,
      position: position,
      items: _personMenuItems(person),
    );
    if (selected == null) {
      return;
    }
    if (selected == _managePeople) {
      onManagePeople?.call();
    } else {
      controller.switchPerson(selected as PersonId);
    }
  }

  List<PopupMenuEntry<Object>> _personMenuItems(Person person) {
    return <PopupMenuEntry<Object>>[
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
              Flexible(child: Text(controller.ownerLabel(candidate))),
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
    ];
  }
}

class _Receipt extends StatelessWidget {
  const _Receipt({
    required this.statusKey,
    required this.controller,
    required this.hideTime,
    this.onEditEvent,
    this.onUndoEvent,
  });

  final LogController controller;
  final Key statusKey;
  final bool hideTime;
  final void Function(EventRecord event)? onEditEvent;
  final void Function(EventRecord event)? onUndoEvent;

  @override
  Widget build(BuildContext context) {
    final receipt = controller.receipt!;
    final person = controller.displayedPerson?.displayName ?? '';
    final status = _statusText(receipt, person, hideTime);
    final label = controller.pendingLabel;
    final text = label == null ? status : '$label · $status';
    final busy = controller.isSaving;
    final undoDifference = controller.pendingUndoDifference;
    final actions = _actions(context, receipt, person);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        key: const Key('log-receipt'),
        color: Theme.of(context).colorScheme.surface,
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
              // Touch users can duplicate Edit by long-pressing the receipt
              // content. The action buttons stay outside this gesture so their
              // own tap/long-hold paths are never intercepted by the parent.
              GestureDetector(
                key: const Key('log-receipt-longpress'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onLongPress: receipt is Saved && onEditEvent != null
                    ? () => onEditEvent!(receipt.event)
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
              Row(
                key: statusKey,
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
                    // One live region carries the committed status; it never
                    // contains the action buttons, so their labels stay whole.
                    child: Semantics(
                      key: const Key('log-receipt-status'),
                      container: true,
                      liveRegion: true,
                      label: text,
                      child: ExcludeSemantics(
                        child: Text(
                          text,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (receipt is Saved &&
                  controller.types.any(
                    (type) =>
                        type.id == receipt.event.typeId && type.isDayMilestone,
                  ))
                Text(
                  CircalogStrings.dayMilestone,
                  key: const Key('receipt-day-milestone'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (receipt is Saved || receipt is Noted)
                if (controller.lightNotSaved)
                  const Text(CircalogStrings.lightSaveError)
                else if (controller.receiptLight case final reading?)
                  Text(
                    lightLabel(reading, hideTime: hideTime),
                    key: const Key('receipt-light'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              if (undoDifference != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  '${CircalogStrings.undoChangedTitle}: $undoDifference',
                  key: const Key('undo-difference'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
                  ],
                ),
              ),
              if (actions.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: RovingFocusGroup(
                    id: 'receipt-actions',
                    count: actions.length,
                    spacing: 4,
                    alignment: WrapAlignment.end,
                    itemBuilder: (context, index, node) {
                      final action = actions[index];
                      return TextButton(
                        key: action.key,
                        focusNode: node,
                        onPressed: action.onPressed,
                        child: Text(
                          action.label,
                          semanticsLabel: action.spoken,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The receipt keeps its meaning in Night without any clock reading. The
  /// person, the type and the save outcome remain; only time is withheld.
  String _statusText(LogReceipt receipt, String person, bool hideTime) {
    if (!hideTime) {
      return switch (receipt) {
        Saving() => CircalogStrings.saving,
        Saved() => receipt.text,
        Failed() => receipt.text,
        RetryPending() => receipt.text,
        Undone() => receipt.text,
        Noted() => receipt.text,
      };
    }
    return switch (receipt) {
      Saving() => CircalogStrings.saving,
      Saved() => CircalogStrings.savedReceiptNoTime(
        person,
        _typeNameFor(receipt.event.typeId),
      ),
      Failed() => CircalogStrings.notSavedNoTime,
      RetryPending() => CircalogStrings.retryingNoTime,
      Undone() => receipt.text,
      Noted() => CircalogStrings.interruptionStatus,
    };
  }

  /// Builds only the actions that can actually act. A null callback removes the
  /// action instead of showing a dead button.
  List<_SpokenAction> _actions(
    BuildContext context,
    LogReceipt receipt,
    String person,
  ) {
    final actions = <_SpokenAction>[];
    final difference = controller.pendingUndoDifference;
    if (difference != null) {
      actions
        ..add(
          _SpokenAction(
            key: const Key('undo-cancel'),
            label: CircalogStrings.cancel,
            spoken: formatSemanticsLabel(<String>[
              person,
              CircalogStrings.undoChangedTitle,
              CircalogStrings.cancel,
            ]),
            onPressed: controller.cancelUndo,
          ),
        )
        ..add(
          _SpokenAction(
            key: const Key('undo-confirm'),
            label: CircalogStrings.undoAnyway,
            spoken: formatSemanticsLabel(<String>[
              person,
              CircalogStrings.undoChangedTitle,
              CircalogStrings.undoAnyway,
            ]),
            onPressed: controller.confirmUndo,
          ),
        );
      return actions;
    }
    if (receipt is Saved) {
      final typeName = _typeNameFor(receipt.event.typeId);
      if (onEditEvent != null) {
        actions.add(
          _SpokenAction(
            key: const Key('receipt-edit'),
            label: CircalogStrings.edit,
            spoken: formatSemanticsLabel(<String>[
              person,
              typeName,
              CircalogStrings.edit,
            ]),
            onPressed: () => onEditEvent!(receipt.event),
          ),
        );
      }
      actions.add(
        _SpokenAction(
          key: const Key('receipt-undo'),
          label: CircalogStrings.undo,
          spoken: formatSemanticsLabel(<String>[
            person,
            typeName,
            CircalogStrings.undo,
          ]),
          onPressed: () {
            if (onUndoEvent != null) {
              onUndoEvent!(receipt.event);
            } else {
              controller.undoLastStep();
            }
          },
        ),
      );
      return actions;
    }
    if (receipt is Failed && controller.pendingOperation != null) {
      actions.add(
        _SpokenAction(
          key: const Key('receipt-retry'),
          label: CircalogStrings.retry,
          spoken: formatSemanticsLabel(<String>[
            person,
            CircalogStrings.retry,
          ]),
          onPressed: controller.retry,
        ),
      );
    }
    return actions;
  }

  String _typeNameFor(EventTypeId typeId) {
    for (final type in controller.types) {
      if (type.id == typeId) {
        return type.name;
      }
    }
    return CircalogStrings.entry;
  }
}

/// One visible receipt action plus its complete spoken sentence.
class _SpokenAction {
  const _SpokenAction({
    required this.key,
    required this.label,
    required this.spoken,
    required this.onPressed,
  });

  final Key key;
  final String label;
  final String spoken;
  final VoidCallback? onPressed;
}

class _TypeTile extends StatelessWidget {
  const _TypeTile({
    required this.controller,
    required this.type,
    required this.focusNode,
    required this.hideTime,
  });

  final LogController controller;
  final EventType type;
  final FocusNode focusNode;
  final bool hideTime;

  @override
  Widget build(BuildContext context) {
    final activeEvents = <EventRecord>[
      for (final event in controller.activeEvents)
        if (event.typeId == type.id) event,
    ];
    final active = activeEvents.isEmpty ? null : activeEvents.first;
    final additional = activeEvents.length > 1
        ? activeEvents.sublist(1)
        : const <EventRecord>[];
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
    if (type.isDayMilestone) {
      subtitle = subtitle == null
          ? CircalogStrings.dayMilestone
          : '${CircalogStrings.dayMilestone} · $subtitle';
    }
    final openGap = active == null ? null : _openInterruption(active);
    final person = controller.displayedPerson?.displayName ?? '';
    final lastClosed = controller.lastClosed;
    final spoken = tileSemanticsLabel(
      person: person,
      type: type.name,
      startedAt: active == null || hideTime
          ? null
          : spokenClockLabel(active.start),
      lastAt: active == null &&
              !hideTime &&
              lastClosed?.typeId == type.id &&
              lastClosed?.end != null
          ? spokenClockLabel(lastClosed!.end!)
          : null,
      action: label,
    );
    final actions = <_SpokenAction>[
      if (isInterval && active != null) ...<_SpokenAction>[
        _SpokenAction(
          key: Key('interruption-${type.id.value}'),
          label: CircalogStrings.startInterruption,
          spoken: formatSemanticsLabel(<String>[
            person,
            type.name,
            CircalogStrings.startInterruption,
          ]),
          onPressed: () => controller.startInterruption(active.id),
        ),
        if (openGap != null)
          _SpokenAction(
            key: Key('resume-${type.id.value}'),
            label: CircalogStrings.resumeSleep,
            spoken: formatSemanticsLabel(<String>[
              person,
              type.name,
              CircalogStrings.resumeSleep,
            ]),
            onPressed: () => controller.resumeSleep(active.id, openGap.id),
          ),
        _SpokenAction(
          key: Key('add-interruption-${type.id.value}'),
          label: CircalogStrings.addInterruption,
          spoken: formatSemanticsLabel(<String>[
            person,
            type.name,
            CircalogStrings.addInterruption,
          ]),
          onPressed: () => _addInterruption(context, active),
        ),
        _SpokenAction(
          key: Key('end-at-wake-${type.id.value}'),
          label: CircalogStrings.endAtWake,
          spoken: formatSemanticsLabel(<String>[
            person,
            type.name,
            CircalogStrings.endAtWake,
          ]),
          onPressed: () => controller.endAtWake(active.id),
        ),
      ],
    ];
    final addButton = TextButton(
      key: Key('add-${type.id.value}'),
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      onPressed: controller.canSubmit
          ? () => _openMissedEntry(context)
          : null,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          CircalogStrings.add,
          semanticsLabel: formatSemanticsLabel(<String>[
            person,
            type.name,
            CircalogStrings.add,
          ]),
        ),
      ),
    );
    final entriesButton = TextButton(
      key: Key('entries-${type.id.value}'),
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      onPressed: () => _openEntries(context),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          CircalogStrings.entries,
          semanticsLabel: formatSemanticsLabel(<String>[
            person,
            type.name,
            CircalogStrings.entries,
          ]),
        ),
      ),
    );
    // The mock-up puts the shortcut row below the tile face. At enlarged text
    // scale, place the same 48 by 48 controls beside the face instead so the
    // tile does not grow taller and push the next tile out of a narrow view.
    final highScale = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final mainTile = SizedBox(
      width: 220,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 112),
        child: FilledButton.tonal(
          key: Key('tile-${type.id.value}'),
          focusNode: focusNode,
          onPressed: controller.canSubmit
              ? () => controller.onTapType(type.id)
              : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size(220, 112),
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          // One complete spoken sentence replaces the visible split of
          // title and subtitle; the button keeps its own tap action.
          child: Semantics(
            label: spoken,
            child: ExcludeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (subtitle != null && !hideTime) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final shortcutColumn = SizedBox(
      width: 104,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          addButton,
          const SizedBox(height: 4),
          entriesButton,
        ],
      ),
    );
    final tileBody = <Widget>[
      mainTile,
      if (isInterval && active != null) ...<Widget>[
        _GapLine(controller: controller, event: active),
        RovingFocusGroup(
          id: 'sleep-actions',
          count: actions.length,
          spacing: 4,
          itemBuilder: (context, index, node) {
            final action = actions[index];
            return TextButton(
              key: action.key,
              focusNode: node,
              onPressed: controller.canSubmit ? action.onPressed : null,
              child: Text(action.label, semanticsLabel: action.spoken),
            );
          },
        ),
      ],
    ];
    final trailingTiles = <Widget>[
      for (final event in additional)
        _AdditionalActiveTile(
          controller: controller,
          event: event,
          hideTime: hideTime,
          personName: person,
          typeName: type.name,
        ),
    ];
    return SizedBox(
      width: highScale ? 328 : 220,
      key: active == null ? null : Key('active-${active.id.value}'),
      child: highScale
          // Keep focus traversal in the same order as the normal layout:
          // primary tile, active actions, then the shortcut controls.
          ? Stack(
              children: <Widget>[
                SizedBox(
                  width: 328,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[...tileBody, ...trailingTiles],
                  ),
                ),
                Positioned(top: 0, right: 0, child: shortcutColumn),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                ...tileBody,
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: <Widget>[addButton, entriesButton],
                ),
                ...trailingTiles,
              ],
            ),
    );
  }

  Future<void> _openMissedEntry(BuildContext context) async {
    final person = controller.displayedPerson;
    if (person == null) {
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _LogDraftScreen(
          store: controller.store,
          person: person,
          types: controller.types,
          clock: controller.clock,
          type: type,
        ),
      ),
    );
    if (saved == true) {
      await controller.load();
    }
  }

  Future<void> _openEntries(BuildContext context) async {
    final person = controller.displayedPerson;
    if (person == null) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text(
              CircalogStrings.entriesTitle(type.name),
              key: const Key('entries-title'),
            ),
          ),
          body: HistoryScreen(
            store: controller.store,
            person: person,
            types: controller.types,
            clock: controller.clock,
            initialTypeId: type.id,
            onChanged: () {
              controller.load();
            },
          ),
        ),
      ),
    );
  }

  Interruption? _openInterruption(EventRecord event) {
    for (final interruption in controller.interruptionsFor(event)) {
      if (interruption.isOpen) {
        return interruption;
      }
    }
    return null;
  }

  Future<void> _addInterruption(
    BuildContext context,
    EventRecord event,
  ) async {
    final now = controller.clock.now();
    final input = await showDialog<_InterruptionInput>(
      context: context,
      builder: (context) => _InterruptionDialog(
        now: now,
        initialEnd: dateTimeLabel(now),
        initialStart: dateTimeLabel(
          Instant(
            utc: now.utc.subtract(const Duration(minutes: 20)),
            offsetMinutes: now.offsetMinutes,
            zoneName: now.zoneName,
          ),
        ),
      ),
    );
    if (input == null) {
      return;
    }
    if (input.unknownMinutes != null) {
      await controller.addUnknownInterruption(event.id, input.unknownMinutes!);
    } else {
      await controller.addInterruption(
        event.id,
        start: input.start!,
        end: input.end!,
      );
    }
  }
}

/// Log's missed-entry draft route. It reuses the shared dated draft and editor
/// controls, opens with the tapped tile's type and current local date/time, and
/// collects Save or Cancel without any extra type-selection or confirmation.
class _LogDraftScreen extends StatefulWidget {
  const _LogDraftScreen({
    required this.store,
    required this.person,
    required this.types,
    required this.clock,
    required this.type,
  });

  final LocalStore store;
  final Person person;
  final List<EventType> types;
  final Clock clock;
  final EventType type;

  @override
  State<_LogDraftScreen> createState() => _LogDraftScreenState();
}

class _LogDraftScreenState extends State<_LogDraftScreen> {
  GraphController? _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    final controller = GraphController(
      store: widget.store,
      person: widget.person,
      types: widget.types,
      clock: widget.clock,
    );
    try {
      await controller.load();
      if (!mounted) {
        controller.dispose();
        return;
      }
      final now = widget.clock.now().local;
      controller.openDraft(
        date: DateTime.utc(now.year, now.month, now.day),
        hour: now.hour,
        minute: now.minute,
        typeId: widget.type.id,
      );
      _controller = controller;
      setState(() {});
    } catch (_) {
      if (!mounted) {
        controller.dispose();
        return;
      }
      controller.dispose();
      setState(() {
        _error = CircalogStrings.changeNotSaved;
      });
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${CircalogStrings.newEntry} · ${widget.type.name}',
          key: const Key('log-draft-title'),
        ),
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : controller == null
          ? const Center(child: CircularProgressIndicator())
          : GraphDraftPane(
              controller: controller,
              typeLocked: true,
              onSaved: () {
                if (mounted) {
                  Navigator.of(context).pop(true);
                }
              },
              onCancel: () {
                if (mounted) {
                  Navigator.of(context).pop(false);
                }
              },
            ),
    );
  }
}

/// One compact tile for every additional independent open start. Ending it
/// targets only its own event ID; the first tile and the other starts remain.
/// Night applies the same rule as the primary tile: no clock, no elapsed time
/// and no time in speech, while the person, type and End action stay.
class _AdditionalActiveTile extends StatelessWidget {
  const _AdditionalActiveTile({
    required this.controller,
    required this.event,
    required this.hideTime,
    required this.personName,
    required this.typeName,
  });

  final LogController controller;
  final EventRecord event;
  final bool hideTime;
  final String personName;
  final String typeName;

  @override
  Widget build(BuildContext context) {
    final endLabel = CircalogStrings.endType(typeName);
    return Card(
      key: Key('active-${event.id.value}'),
      elevation: 0,
      margin: const EdgeInsets.only(top: 8),
      child: ListTile(
        dense: true,
        title: Text(
          hideTime
              ? endLabel
              : CircalogStrings.elapsedSince(
                  durationLabel(controller.elapsedFor(event)),
                  clockLabel(event.start),
                ),
        ),
        subtitle: const Text(CircalogStrings.independentStart),
        trailing: TextButton(
          key: Key('end-active-${event.id.value}'),
          onPressed: controller.canSubmit
              ? () => controller.endActive(event.id)
              : null,
          child: Text(
            CircalogStrings.end,
            semanticsLabel: formatSemanticsLabel(<String>[
              personName,
              typeName,
              endLabel,
            ]),
          ),
        ),
      ),
    );
  }
}

/// The wide Log secondary pane. It shows the same committed entries that
/// History reads, newest first, and each row opens the shared editor. Night
/// hides the clock reading here too, keeping the person, type and date.
class _RecentEntries extends StatelessWidget {
  const _RecentEntries({
    required this.controller,
    required this.hideTime,
    this.onEditEvent,
  });

  final LogController controller;
  final bool hideTime;
  final void Function(EventRecord event)? onEditEvent;

  @override
  Widget build(BuildContext context) {
    final person = controller.person;
    if (person == null) {
      return const SizedBox.shrink();
    }
    final events = controller.recentEvents;
    return Container(
      key: const Key('log-recent-entries'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text(
              CircalogStrings.recentEntries,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: events.isEmpty
                ? const Center(child: Text(CircalogStrings.emptyHistory))
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: events.length,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final event = events[index];
                      final type = _typeFor(event.typeId);
                      final end = event.end;
                      String timeLine;
                      if (end == null) {
                        timeLine = hideTime
                            ? dateLabel(event.start)
                            : '${dateLabel(event.start)} '
                                  '${clockLabel(event.start)}';
                      } else {
                        final duration = end.utc.difference(event.start.utc);
                        timeLine = hideTime
                            ? dateLabel(event.start)
                            : '${dateLabel(event.start)} '
                                  '${clockLabel(event.start)} · '
                                  '${durationLabel(duration)}';
                      }
                      return ListTile(
                        key: Key('recent-${event.id.value}'),
                        title: Text(
                          '${person.displayName} · '
                          '${type?.name ?? CircalogStrings.entry}',
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(timeLine),
                            if (type?.isDayMilestone ?? false)
                              Text(
                                CircalogStrings.dayMilestone,
                                key: Key('recent-milestone-${event.id.value}'),
                              ),
                          ],
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: onEditEvent == null
                            ? null
                            : () => onEditEvent!(event),
                        // Long-press duplicates Edit on saved Log entries; taps,
                        // keyboard activation and the ListTile semantics remain.
                        onLongPress: onEditEvent == null
                            ? null
                            : () => onEditEvent!(event),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  EventType? _typeFor(EventTypeId typeId) {
    for (final type in controller.types) {
      if (type.id == typeId) {
        return type;
      }
    }
    return null;
  }
}

class _GapLine extends StatelessWidget {
  const _GapLine({required this.controller, required this.event});

  final LogController controller;
  final EventRecord event;

  @override
  Widget build(BuildContext context) {
    final gaps = controller.interruptionsFor(event);
    if (gaps.isEmpty) {
      return const SizedBox.shrink();
    }
    final parts = <String>[];
    final known = knownInterruptionTotal(gaps);
    if (known > Duration.zero) {
      parts.add(CircalogStrings.knownGapLabel(durationLabel(known)));
    }
    final uncertain = uncertainInterruptionTotal(gaps);
    if (uncertain > Duration.zero) {
      parts.add(
        CircalogStrings.uncertainGapLabel(uncertain.inMinutes),
      );
    }
    if (parts.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        parts.join(' · '),
        key: Key('gaps-${event.id.value}'),
        style: Theme.of(context).textTheme.bodySmall,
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

/// What the interruption dialog returns: either a dated span or a labelled
/// duration whose placement is unknown.
final class _InterruptionInput {
  const _InterruptionInput.known({required this.start, required this.end})
    : unknownMinutes = null;

  const _InterruptionInput.unknown(this.unknownMinutes)
    : start = null,
      end = null;

  final Instant? start;
  final Instant? end;
  final int? unknownMinutes;
}

class _InterruptionDialog extends StatefulWidget {
  const _InterruptionDialog({
    required this.now,
    required this.initialStart,
    required this.initialEnd,
  });

  final Instant now;
  final String initialStart;
  final String initialEnd;

  @override
  State<_InterruptionDialog> createState() => _InterruptionDialogState();
}

class _InterruptionDialogState extends State<_InterruptionDialog> {
  late final TextEditingController _start;
  late final TextEditingController _end;
  late final TextEditingController _minutes;
  bool _unknown = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start = TextEditingController(text: widget.initialStart);
    _end = TextEditingController(text: widget.initialEnd);
    _minutes = TextEditingController(text: '20');
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    _minutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('interruption-dialog'),
      title: const Text(CircalogStrings.addInterruption),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(CircalogStrings.interruptionHelp),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('interruption-unknown'),
              contentPadding: EdgeInsets.zero,
              title: const Text(CircalogStrings.interruptionUnknown),
              value: _unknown,
              onChanged: (value) {
                setState(() {
                  _unknown = value;
                  _error = null;
                });
              },
            ),
            if (_unknown)
              TextField(
                key: const Key('interruption-minutes'),
                controller: _minutes,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: CircalogStrings.interruptionMinutes,
                  border: OutlineInputBorder(),
                ),
              )
            else ...<Widget>[
              TextField(
                key: const Key('interruption-start'),
                controller: _start,
                decoration: const InputDecoration(
                  labelText: CircalogStrings.interruptionStart,
                  border: OutlineInputBorder(),
                  helperText: CircalogStrings.stageFormat,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('interruption-end'),
                controller: _end,
                decoration: const InputDecoration(
                  labelText: CircalogStrings.interruptionEnd,
                  border: OutlineInputBorder(),
                  helperText: CircalogStrings.stageFormat,
                ),
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const Key('interruption-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('interruption-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(CircalogStrings.cancel),
        ),
        FilledButton(
          key: const Key('interruption-save'),
          onPressed: _save,
          child: const Text(CircalogStrings.save),
        ),
      ],
    );
  }

  void _save() {
    if (_unknown) {
      final minutes = int.tryParse(_minutes.text.trim());
      if (minutes == null || minutes <= 0) {
        setState(() {
          _error = CircalogStrings.interruptionInvalidOrder;
        });
        return;
      }
      Navigator.of(
        context,
      ).pop(_InterruptionInput.unknown(minutes));
      return;
    }
    final startWall = parseWallClock(_start.text);
    final endWall = parseWallClock(_end.text);
    if (startWall == null || endWall == null) {
      setState(() {
        _error = CircalogStrings.stageFormat;
      });
      return;
    }
    final start = Instant(
      utc: startWall.subtract(Duration(minutes: widget.now.offsetMinutes)),
      offsetMinutes: widget.now.offsetMinutes,
      zoneName: widget.now.zoneName,
    );
    final end = Instant(
      utc: endWall.subtract(Duration(minutes: widget.now.offsetMinutes)),
      offsetMinutes: widget.now.offsetMinutes,
      zoneName: widget.now.zoneName,
    );
    if (!end.utc.isAfter(start.utc)) {
      setState(() {
        _error = CircalogStrings.interruptionInvalidOrder;
      });
      return;
    }
    Navigator.of(context).pop(
      _InterruptionInput.known(start: start, end: end),
    );
  }
}

class _QuestionPromptDialog extends StatefulWidget {  const _QuestionPromptDialog({required this.prompt});

  final QuestionPrompt prompt;

  @override
  State<_QuestionPromptDialog> createState() => _QuestionPromptDialogState();
}

class _QuestionPromptDialogState extends State<_QuestionPromptDialog> {
  final Map<QuestionId, String?> _answers = <QuestionId, String?>{};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('question-prompt'),
      title: Text(widget.prompt.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(widget.prompt.subtitle),
            for (final question in widget.prompt.questions) ...<Widget>[
              const SizedBox(height: 16),
              Text(
                question.required
                    ? '${question.prompt} · ${CircalogStrings.required}'
                    : question.prompt,
              ),
              const SizedBox(height: 8),
              _answerField(question),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('prompt-skip'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(CircalogStrings.skip),
        ),
        FilledButton(
          key: const Key('prompt-save'),
          onPressed: () {
            Navigator.of(
              context,
            ).pop(<QuestionId, String?>{..._answers});
          },
          child: const Text(CircalogStrings.save),
        ),
      ],
    );
  }

  Widget _answerField(Question question) {
    final answer = _answers[question.id];
    return switch (question.kind) {
      QuestionKind.rating => Wrap(
        spacing: 8,
        children: <Widget>[
          for (var rating = 1; rating <= 5; rating++)
            ChoiceChip(
              key: Key('prompt-${question.id.value}-$rating'),
              label: Text('$rating'),
              selected: answer == '$rating',
              onSelected: (selected) {
                setState(() {
                  _answers[question.id] = selected ? '$rating' : null;
                });
              },
            ),
        ],
      ),
      QuestionKind.yesNo => SegmentedButton<String>(
        key: Key('prompt-${question.id.value}'),
        segments: const <ButtonSegment<String>>[
          ButtonSegment<String>(value: 'yes', label: Text('Yes')),
          ButtonSegment<String>(value: 'no', label: Text('No')),
        ],
        selected: <String>{?answer},
        emptySelectionAllowed: true,
        onSelectionChanged: (selection) {
          setState(() {
            _answers[question.id] = selection.isEmpty
                ? null
                : selection.first;
          });
        },
      ),
      QuestionKind.text => TextField(
        key: Key('prompt-${question.id.value}'),
        decoration: const InputDecoration(border: OutlineInputBorder()),
        onChanged: (value) {
          _answers[question.id] = value;
        },
      ),
    };
  }
}
