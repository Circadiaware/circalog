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

  static const String saving = 'Saving…';
  static const String retrying = 'Retrying…';
  static const String retry = 'Retry';
  static const String edit = 'Edit';
  static const String undo = 'Undo';
  static const String oneTap = 'One tap';

  static const String localStoreUnavailable =
      'The local diary could not be opened.';

  static String logType(String typeName) => 'Log ${typeName.toLowerCase()}';
  static String startType(String typeName) =>
      'Start ${typeName.toLowerCase()}';
  static String endType(String typeName) => 'End ${typeName.toLowerCase()}';

  static String since(String time) => 'since $time';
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
