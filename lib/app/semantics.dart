import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Spoken labels shared by touch, keyboard and screen-reader use.
///
/// The design spells one spoken tile label exactly:
/// `Inez, Sleep, started Friday 23:10, End sleep.` Every part is separated by
/// a comma and the sentence ends with a full stop, so a person hears the person
/// name, the type, the recorded start and the next action in that order.
String formatSemanticsLabel(Iterable<String> parts) {
  final segments = <String>[
    for (final part in parts)
      if (part.trim().isNotEmpty) part.trim(),
  ];
  return '${segments.join(', ')}.';
}

/// The spoken tile label. [startedAt] is a short weekday and clock reading
/// such as `Friday 23:10`; omitting it leaves a shorter but still complete
/// person/type/action sentence.
String tileSemanticsLabel({
  required String person,
  required String type,
  String? startedAt,
  String? lastAt,
  required String action,
}) {
  return formatSemanticsLabel(<String>[
    person,
    type,
    if (startedAt != null) 'started $startedAt' else if (lastAt != null)
      'last $lastAt',
    action,
  ]);
}

/// A roving focus group: Tab enters at the active member, arrow keys move
/// between members, and Tab leaves the group. Only the active member is
/// traversable, so a screen with several actions does not turn Tab into a long
/// crawl. Every member paints a visible focus ring while it holds focus.
///
/// The group never owns the action callbacks; the caller builds each member with
/// the supplied [FocusNode] so the node is attached to the real button.
class RovingFocusGroup extends StatefulWidget {
  const RovingFocusGroup({
    super.key,
    required this.id,
    required this.count,
    required this.itemBuilder,
    this.spacing = 12,
    this.runSpacing = 12,
    this.alignment = WrapAlignment.start,
  });

  /// Stable identifier used for focus ring keys and node labels.
  final String id;

  /// Number of members. A caller that hides an action must remove it from the
  /// list and pass the new count.
  final int count;

  final Widget Function(BuildContext context, int index, FocusNode node)
  itemBuilder;

  final double spacing;
  final double runSpacing;
  final WrapAlignment alignment;

  @override
  State<RovingFocusGroup> createState() => _RovingFocusGroupState();
}

class _RovingFocusGroupState extends State<RovingFocusGroup> {
  final List<FocusNode> _nodes = <FocusNode>[];
  int _active = 0;

  @override
  void initState() {
    super.initState();
    _resizeNodes();
  }

  @override
  void didUpdateWidget(covariant RovingFocusGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.count != widget.count) {
      _resizeNodes();
    }
  }

  /// Creates or removes nodes without ever dropping the focused one. A sleep
  /// tile can gain or lose Resume sleep between rebuilds; the group keeps a
  /// valid active member and a stable Tab stop.
  void _resizeNodes() {
    while (_nodes.length < widget.count) {
      final index = _nodes.length;
      final node = FocusNode(
        debugLabel: '${widget.id}-$index',
        skipTraversal: index != _active,
      );
      node.addListener(() => _onMemberFocus(node));
      _nodes.add(node);
    }
    while (_nodes.length > widget.count) {
      final removed = _nodes.removeLast();
      removed.dispose();
    }
    if (_nodes.isEmpty) {
      _active = 0;
    } else {
      _active = _active.clamp(0, _nodes.length - 1);
    }
    _applyTabStops();
  }

  @override
  void dispose() {
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _onMemberFocus(FocusNode node) {
    final index = _nodes.indexOf(node);
    if (index < 0 || !node.hasPrimaryFocus || index == _active) {
      return;
    }
    // Focus may also arrive by Tab or by a programmatic request. Keep the
    // single Tab stop on the member the person actually reached.
    setState(() {
      _active = index;
    });
    _applyTabStops();
  }

  void _applyTabStops() {
    for (var index = 0; index < _nodes.length; index++) {
      _nodes[index].skipTraversal = index != _active;
    }
  }

  void _move(int next) {
    if (_nodes.isEmpty) {
      return;
    }
    final clamped = next.clamp(0, _nodes.length - 1);
    _active = clamped;
    _applyTabStops();
    _nodes[clamped].requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final current = _nodes.indexWhere((candidate) => candidate.hasPrimaryFocus);
    if (current < 0) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown) {
      _move(current + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      _move(current - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      _move(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      _move(_nodes.length - 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final members = <Widget>[];
    for (var index = 0; index < widget.count; index++) {
      members.add(
        VisibleFocus(
          key: ValueKey<String>('${widget.id}-ring-$index'),
          node: _nodes[index],
          ringKey: Key('focus-ring-${widget.id}-$index'),
          borderRadius: 18,
          child: widget.itemBuilder(context, index, _nodes[index]),
        ),
      );
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Wrap(
        spacing: widget.spacing,
        runSpacing: widget.runSpacing,
        alignment: widget.alignment,
        children: members,
      ),
    );
  }
}

/// Paints a three-pixel ring over [child] while [node] or one of its
/// descendants holds focus. The ring is painted, not laid out, so a focused
/// control never changes size or pushes surrounding content.
class VisibleFocus extends StatefulWidget {
  const VisibleFocus({
    super.key,
    required this.node,
    required this.child,
    this.ringKey,
    this.borderRadius = 8,
  });

  final FocusNode node;
  final Widget child;
  final Key? ringKey;
  final double borderRadius;

  @override
  State<VisibleFocus> createState() => _VisibleFocusState();
}

class _VisibleFocusState extends State<VisibleFocus> {
  late bool _focused;

  @override
  void initState() {
    super.initState();
    _focused = widget.node.hasFocus;
    widget.node.addListener(_handleFocus);
  }

  @override
  void didUpdateWidget(covariant VisibleFocus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.node != widget.node) {
      oldWidget.node.removeListener(_handleFocus);
      _focused = widget.node.hasFocus;
      widget.node.addListener(_handleFocus);
    }
  }

  @override
  void dispose() {
    widget.node.removeListener(_handleFocus);
    super.dispose();
  }

  void _handleFocus() {
    if (!mounted) {
      return;
    }
    setState(() {
      _focused = widget.node.hasFocus;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        widget.child,
        if (_focused)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: widget.ringKey,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary,
                    width: 3,
                  ),
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The same visible ring for a control that owns its internal focus node, such
/// as a popup menu. The wrapper never takes focus; it listens to its own
/// non-traversable [FocusNode], whose [FocusNode.hasFocus] is true while a
/// descendant holds focus.
class VisibleFocusScope extends StatefulWidget {
  const VisibleFocusScope({
    super.key,
    required this.child,
    this.ringKey,
    this.borderRadius = 8,
  });

  final Widget child;
  final Key? ringKey;
  final double borderRadius;

  @override
  State<VisibleFocusScope> createState() => _VisibleFocusScopeState();
}

class _VisibleFocusScopeState extends State<VisibleFocusScope> {
  final FocusNode _node = FocusNode(
    debugLabel: 'focus-scope',
    canRequestFocus: false,
    skipTraversal: true,
  );
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(_handleFocus);
  }

  @override
  void dispose() {
    _node
      ..removeListener(_handleFocus)
      ..dispose();
    super.dispose();
  }

  void _handleFocus() {
    if (!mounted) {
      return;
    }
    setState(() {
      _focused = _node.hasFocus;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _node,
      canRequestFocus: false,
      skipTraversal: true,
      child: Stack(
        children: <Widget>[
          widget.child,
          if (_focused)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  key: widget.ringKey,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary,
                      width: 3,
                    ),
                    borderRadius: BorderRadius.circular(widget.borderRadius),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
