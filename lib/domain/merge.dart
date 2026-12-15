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
  Iterable<String> ancestry(String tip) sync* {
    final seen = {tip};
    final queue = [tip];
    for (var index = 0; index < queue.length; index++) {
      final id = queue[index];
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
