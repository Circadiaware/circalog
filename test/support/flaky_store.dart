import 'package:circalog/domain/operation.dart';

import 'delegating_store.dart';

/// A test double that can lose the acknowledgement of an End write, either
/// before or after the delegate committed it.
final class FlakyStore extends DelegatingLocalStore {
  FlakyStore(super.delegate);

  bool failNextEndBeforeCommit = false;
  bool failNextEndAfterCommit = false;

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    final isEnd = operation is EndEvent;
    if (isEnd && failNextEndBeforeCommit) {
      failNextEndBeforeCommit = false;
      throw StateError('offline before commit');
    }
    final result = await delegate.apply(operation);
    if (isEnd && failNextEndAfterCommit) {
      failNextEndAfterCommit = false;
      throw StateError('acknowledgement lost after commit');
    }
    return result;
  }
}
