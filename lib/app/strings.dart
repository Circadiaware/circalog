/// Centralized English copy. Screens and tests refer to these values instead of
/// scattering literals.
abstract final class CircalogStrings {
  static const String appTitle = 'Circalog';

  static const String log = 'Log';
  static const String history = 'History';
  static const String graphs = 'Graphs';
  static const String more = 'More';

  static const String logTitle = 'Log';
  static const String historyTitle = 'History';
  static const String graphsTitle = 'Graphs';
  static const String moreTitle = 'More';

  static const String emptyHistory = 'No entries yet.';
  static const String emptyGraphs = 'No entries yet.';
  static const String moreLocalOnly = 'Local diary · No account required.';

  static const String peopleTitle = 'People';
  static const String switchPerson = 'Switch person';
  static const String managePeople = 'Manage people…';
  static const String addPerson = 'Add person';
  static const String renamePerson = 'Rename person';
  static const String personName = 'Name';
  static const String create = 'Create';
  static const String selected = 'Selected on this device';
  static const String nameRequired = 'Enter a name.';
  static const String personNotSaved =
      'The person was not saved. Try again.';
  static const String profilesExplanation =
      'Each person keeps their own entries. Switching is not a security lock: '
      'anyone using this device can open another diary. Definitions such as '
      'event types are shared; entries are never copied by switching.';

  static const String saving = 'Saving…';
  static const String retrying = 'Retrying…';
  static const String retry = 'Retry';
  static const String edit = 'Edit';
  static const String undo = 'Undo';
  static const String oneTap = 'One tap';

  static const String editEntry = 'Edit entry';
  static const String save = 'Save';
  static const String cancel = 'Cancel';
  static const String start = 'Start';
  static const String end = 'End';
  static const String open = 'Open';
  static const String endStaysFixed = 'The end stays fixed.';
  static const String draftFormat = 'Use YYYY-MM-DD HH:MM.';
  static const String startBeforeEnd =
      'The start must be before the end.';
  static const String changedElsewhere =
      'This entry changed. Reopen it and try again.';
  static const String changeNotSaved = 'The change was not saved. Try again.';
  static const String loading = 'Loading…';

  static const String localStoreUnavailable =
      'The local diary could not be opened.';

  static String logType(String typeName) => 'Log ${typeName.toLowerCase()}';
  static String startType(String typeName) =>
      'Start ${typeName.toLowerCase()}';
  static String endType(String typeName) => 'End ${typeName.toLowerCase()}';

  static String since(String time) => 'since $time';
  static String elapsedSince(String elapsed, String time) =>
      '$elapsed since $time';
  static String closedAt(String time) => 'Closed $time';

  static String savedReceipt(String person, String type, String time) {
    return '$person · $type saved $time';
  }

  static String endedReceipt(String person, String type, String time) {
    return '$person · $type ended $time';
  }

  static String failedReceipt(String time) {
    return 'Not saved · Retry $time';
  }

  static String endFailedReceipt(String time) {
    return 'End not saved · Retry $time';
  }

  static String retryingReceipt(String time) => 'Retrying… $time';
}
