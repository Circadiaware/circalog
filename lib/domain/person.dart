import 'diary_issue.dart';
import 'ids.dart';

/// A local person whose diary is kept on this device. Switching people is a
/// view selection, not a security lock.
final class Person {
  const Person({required this.id, required this.displayName});

  final PersonId id;
  final String displayName;

  DiaryIssue? validate() {
    if (displayName.trim().isEmpty) {
      return const DiaryIssue('displayName', 'A person needs a display name.');
    }
    return null;
  }
}
