/// One validation or data problem shown to the person without changing any
/// recorded endpoint or silently repairing it.
final class DiaryIssue {
  const DiaryIssue(this.field, this.message);

  final String field;
  final String message;

  @override
  String toString() => 'DiaryIssue($field: $message)';
}
