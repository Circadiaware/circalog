/// Decisions depend on identity and ancestry only. A clock is not evidence that an edit saw another edit.
enum MergeDecision { apply, ignore, conflict, resolve }

/// A complete history can contain multiple independent roots. Missing links inside a file are corruption, whereas unrelated roots are valid and require comparison.
final class RevisionGraph {
  RevisionGraph(Map<String, List<String>> links)
    : _parents = {
        for (final entry in links.entries)
          entry.key: List<String>.unmodifiable(entry.value),
      } {
    // Peel leaves iteratively. Very long histories and diamonds must not exhaust the stack or revisit every possible path.
    final children = {for (final id in links.keys) id: 0};
    for (final parents in links.values) {
      if (parents.length > 2 || parents.toSet().length != parents.length) {
        throw const FormatException('Invalid revision parents.');
      }
      for (final parent in parents) {
        if (!children.containsKey(parent)) {
          throw const FormatException('Incomplete revision history.');
        }
        children[parent] = children[parent]! + 1;
      }
    }
    leaves = Set.unmodifiable(children.keys.where((id) => children[id] == 0));
    final pending = leaves.toList();
    var visited = 0;
    while (pending.isNotEmpty) {
      visited++;
      for (final parent in _parents[pending.removeLast()]!) {
        final remaining = children[parent]! - 1;
        children[parent] = remaining;
        if (remaining == 0) pending.add(parent);
      }
    }
    if (visited != links.length) {
      throw const FormatException('Circular revision history.');
    }
  }

  final Map<String, List<String>> _parents;
  late final Set<String> leaves;

  /// Breadth first, including the tip itself. A shared definition may be held for consent even when it is a linear successor.
  Iterable<String> ancestry(String tip, {bool Function(String)? stopAt}) sync* {
    final seen = {tip};
    final queue = [tip];
    for (var index = 0; index < queue.length; index++) {
      final id = queue[index];
      if (stopAt != null && stopAt(id)) continue;
      yield id;
      for (final parent in _parents[id] ?? const <String>[]) {
        if (seen.add(parent)) queue.add(parent);
      }
    }
  }

  String? commonAncestor(String local, String incoming) {
    final saved = ancestry(local).toSet();
    return ancestry(incoming).where(saved.contains).firstOrNull;
  }

  // Only a live choice between this exact deletion and a live alternative can restore the entry. Later edits carry that decision, but an ordinary undo must not borrow a decision from before another deletion.
  bool resolvesDeletion(
    String deletion,
    String incoming,
    bool Function(String) isDeleted,
  ) {
    for (final id in ancestry(incoming, stopAt: isDeleted)) {
      final parents = _parents[id]!;
      if (parents.length == 2 && parents.contains(deletion)) {
        final other = parents.first == deletion ? parents.last : parents.first;
        if (!isDeleted(other)) return true;
      }
    }
    return false;
  }

  MergeDecision decide(
    String? local,
    String incoming, {
    bool restoring = false,
  }) {
    if (local == null) return MergeDecision.apply;
    if (ancestry(local).contains(incoming)) return MergeDecision.ignore;
    if (restoring || !ancestry(incoming).contains(local)) {
      return MergeDecision.conflict;
    }
    return _parents[incoming]?.length == 2
        ? MergeDecision.resolve
        : MergeDecision.apply;
  }
}
