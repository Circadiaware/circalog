/// Centralized English copy. Screens and tests refer to these values instead of
/// scattering literals.
abstract final class CircalogStrings {
  static const String appTitle = 'Circalog';
  static const String autoLightOn = 'Auto lux: on';
  static const String autoLightOff = 'Auto lux: off';
  static const String autoLightHint = 'Measure ambient light when logging now on this device';
  static const String lightSettingError = 'Auto lux off for now. Could not save setting.';
  static const String lightSaveError = 'Light reading not saved';
  static const String lightObservations = 'Ambient light at recorded taps';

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

  /// Lower-case spoken phrase; it follows the person name inside a sentence.
  static const String switchPersonSpoken = 'switch person';
  static const String managePeople = 'Manage people…';
  static const String addPerson = 'Add person';
  static const String renamePerson = 'Rename person';
  static const String personName = 'Name';
  static const String create = 'Create';
  static const String selected = 'Selected on this device';
  static const String personNotSaved =
      'The person was not saved. Try again.';
  static const String profilesExplanation =
      'Each person keeps their own entries. Switching is not a security lock: '
      'anyone using this device can open another diary. Definitions such as '
      'event types are shared; entries are never copied by switching.';

  static const String typesTitle = 'Event types';
  static const String typesSubtitle =
      'Pins, order, usage window, day milestones and stage labels.';
  static const String addType = 'Add type';
  static const String editType = 'Edit type';
  static const String typeNotSaved = 'The type was not saved. Try again.';
  static const String usageWindow = 'Usage window';
  static const String usageWindowDays = 'Days';
  static const String usageWindowHelp =
      'Recent entries rank unpinned types; pinned types never move.';
  static const String interval = 'Interval';
  static const String instant = 'Instant';
  static const String dayMilestone = 'Day milestone';
  static const String pin = 'Pinned';
  static const String unpin = 'Unpin';
  static const String moveUp = 'Move up';
  static const String moveDown = 'Move down';
  static const String name = 'Name';
  static const String kind = 'Kind';
  static const String stageLabels = 'Stage labels';
  static const String stageLabelsHelp =
      'Comma-separated labels such as In bed, Sleep start, Woke up, Out of bed.';
  static const String nameRequired = 'Enter a name.';

  static String typeExplanation(int days) {
    return 'Pinned types keep their configured order. Unpinned types use '
        'entries from the last $days days, then their name. Stage labels '
        'describe optional stages; changing a definition never rewrites '
        'stored stage rows.';
  }


  static const String saving = 'Saving…';
  static const String retrying = 'Retrying…';
  static const String retry = 'Retry';
  static const String edit = 'Edit';
  static const String undo = 'Undo';
  static const String oneTap = 'One tap';
  static const String entries = 'Entries';
  static const String recentEntries = 'Recent entries';
  static String entriesTitle(String typeName) => '$typeName · $historyTitle';
  static const String selectEntry =
      'Select an entry to see its details.';

  static const String editEntry = 'Edit entry';
  static const String entry = 'Entry';
  static const String discardDraftTitle = 'Discard changes?';
  static const String discardDraftBody =
      'The changes to this entry have not been saved.';
  static const String keepEditing = 'Keep editing';
  static const String discard = 'Discard';
  static String personLabel(String name) => 'Person: $name';
  static const String save = 'Save';
  static const String cancel = 'Cancel';
  static const String start = 'Start';
  static const String end = 'End';
  static const String open = 'Open';
  static const String endStaysFixed = 'The end stays fixed.';
  static const String endDate = 'End date';
  static const String endTime = 'End time';
  static const String noMatchingEntries = 'No entries match.';
  static const String draftFormat = 'Use YYYY-MM-DD HH:MM.';
  static const String startBeforeEnd =
      'The start must be before the end.';
  static const String sleepStages = 'Sleep stages';
  static const String sleepStagesHelp =
      'Optional. Each stage is recorded only when you enter it; bedtime never '
      'creates a sleep start.';
  static const String stageFormat = 'Use YYYY-MM-DD HH:MM.';
  static const String startInterruption = 'Start interruption';
  static const String resumeSleep = 'Resume sleep';
  static const String endAtWake = 'End at wake';
  static const String addInterruption = 'Add interruption';
  static const String independentStart = 'Independent start';
  static const String interruptionStart = 'Interruption start';
  static const String interruptionEnd = 'Interruption end';
  static const String interruptionUnknown = 'Placement unknown';
  static const String interruptionMinutes = 'Minutes';
  static const String interruptionHelp =
      'A dated gap keeps its own times. A gap with unknown placement is stored '
      'as a labelled duration and is not drawn as a fictional time.';
  static const String interruptionInvalidOrder =
      'The interruption must end after it starts.';
  static const String uncertainGap = 'Uncertain gap';
  static const String gapFlagsTitle = 'Gap flags';

  static String interruptionStarted(String time) =>
      'Interruption started $time';
  static String interruptionResumed(String time) => 'Sleep resumed $time';
  static String interruptionSaved(String start, String end) =>
      'Interruption saved $start–$end';
  static String interruptionUnknownSaved(int minutes) =>
      'About $minutes min saved · placement unknown';
  static String interruptionNotSaved(String time) =>
      'Interruption not saved · Retry $time';
  static String endedAtWakeReceipt(String person, String type, String time) {
    return '$person · $type ended at wake $time';
  }
  static String knownGapLabel(String duration) => 'Gap $duration';
  static String uncertainGapLabel(int minutes) =>
      'About $minutes min · placement unknown';
  static const String changedElsewhere =
      'This entry changed. Reopen it and try again.';
  static const String changeNotSaved = 'The change was not saved. Try again.';
  static const String loading = 'Loading…';
  static const String detailsUnavailable = 'Details could not be loaded.';
  static const String tagNotSaved = 'The tag was not saved.';
  static const String tags = 'Tags';
  static const String searchTags = 'Search tags';
  static const String addTag = 'Add tag';
  static const String note = 'Note';
  static const String links = 'Links';
  static const String addLink = 'Add link';
  static const String linkLabel = 'Label';
  static const String linkUrl = 'URL';
  static const String removeLink = 'Remove link';
  static const String questions = 'Questions';
  static const String required = 'Required';
  static const String incompleteWarning =
      'The entry is saved first. Missing required answers keep it Incomplete.';
  static const String incomplete = 'Incomplete';
  static const String answerQuestions = 'Answer questions';
  static const String skip = 'Skip';
  static const String questionsTitle = 'Questions';
  static const String questionsSubtitle =
      'Ordered rating, Yes or No, or text prompts, asked when you choose.';
  static const String addQuestion = 'Add question';
  static const String editQuestion = 'Edit question';
  static const String prompt = 'Prompt';
  static const String questionKind = 'Answer kind';
  static const String askTiming = 'Ask';
  static const String rating = 'Rating';
  static const String yesNo = 'Yes or No';
  static const String text = 'Text';
  static const String onEdit = 'On edit';
  static const String afterStart = 'After start';
  static const String afterEnd = 'After end';
  static const String nextStart = 'At the next start';
  static const String delete = 'Delete';
  static const String questionNotSaved =
      'The question was not saved. Try again.';
  static const String questionDeleteConfirm =
      'Delete this question? Answers already stored remain with their entries.';

  static String previousEntryQuestions(String typeName) =>
      'About the previous $typeName entry';
  static String promptEntryLine(String typeName, String date, String time) =>
      '$typeName · $date $time';

  static String tagsLine(String tags) => 'Tags: $tags';

  static const String nothingToUndo = 'Nothing to undo.';
  static const String undoAnyway = 'Undo anyway';
  static const String undoChangedTitle = 'This entry changed';
  static String undoEnded(String typeName) =>
      'Undo · $typeName end removed; entry is open again';
  static String undoStarted(String typeName) =>
      'Undo · $typeName start retracted';
  static const String showDeleted = 'Show deleted';
  static const String deleted = 'Deleted';
  static const String restore = 'Restore';
  static const String deleteEntry = 'Delete entry';
  static const String deleteEntryConfirm =
      'Delete this entry? It is kept as a recoverable row and can be restored '
      'from Show deleted.';
  static const String entryDeleted = 'Entry deleted · recoverable';
  static const String entryRestored = 'Entry restored';
  static const String undoWindow = 'Undo window';
  static const String undoWindowHelp =
      'The grace period for Undo last step on a start or an end.';
  static const String saveHapticsTitle = 'Vibrate after save';
  static const String saveHapticsHelp =
      'Optional vibration once a local save succeeds on this device.';
  static const String saveHapticsNotSaved =
      'The vibration setting was not saved. Try again.';
  static const String saveHapticsUnavailable =
      'Vibration is not available on this device.';
  static const String sleepLinksTitle = 'Sleep links';
  static const String sleepLinksSubtitle =
      'Link sleep sessions into a chain or remove a link';
  static const String sleepLinksExplanation =
      'Explicit links connect closed sleep sessions and preserve the gap between them. Select two or more sessions to build a chain.';
  static const String sleepLinksSessionsTitle = 'Sleep sessions';
  static const String sleepLinksChainsTitle = 'Linked chains';
  static const String sleepLinksNone = 'No linked sleep sessions yet.';
  static const String sleepLinksSelectHelp =
      'Select at least two closed sleep sessions.';
  static const String sleepLinksInvalid =
      'Select closed, non-overlapping sessions in time order. Overlapping or open sessions cannot be linked.';
  static const String sleepLinksOpen = 'Open · end before linking';
  static const String sleepLinksLink = 'Link selected sessions';
  static const String sleepLinksUnlink = 'Unlink';
  static const String sleepLinksLinked = 'Linked sessions into a chain.';
  static const String sleepLinksUnlinked = 'Link removed.';
  static const String sleepLinksGapPreserved = 'Gap preserved';
  static const String sleepLinksConflict = 'The session changed. Try again.';
  static const String sleepLinksNotSaved =
      'The sleep link was not saved. Try again.';
  static String sleepLinksChainTitle(int count) =>
      'Sleep chain · $count sessions';

  static String undoExpired(int minutes) =>
      'The $minutes min Undo window has passed.';
  static String undoWindowValue(int minutes) => '$minutes min';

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

  // Night keeps the person, action and status but drops every clock reading.
  static const String nightMode = 'Night mode';
  static const String night = 'Night';
  static const String revealTime = 'Reveal time';
  static const String hideTime = 'Hide time';
  static const String notSavedNoTime = 'Not saved';
  static const String retryingNoTime = 'Retrying…';
  static const String interruptionStatus = 'Interruption saved';

  static String savedReceiptNoTime(String person, String type) {
    return '$person · $type saved';
  }

  static String endFailedReceipt(String time) {
    return 'End not saved · Retry $time';
  }

  static String retryingReceipt(String time) => 'Retrying… $time';

  // Graphs: the 24-hour diary as editor (M5).
  static const String noon = 'Noon';
  static const String midnight = 'Midnight';
  static const String custom = 'Custom';
  static const String customBoundary = 'Custom day boundary';
  static const String hour = 'Hour';
  static const String minute = 'Minute';
  static const String apply = 'Apply';
  static const String previous = 'Previous';
  static const String next = 'Next';
  static const String fit = 'Fit';
  static const String zoom = 'Zoom';
  static const String zoomOut = 'Zoom out';
  static const String add = '+ Add';
  static const String plot = 'Plot';
  static const String list = 'List';
  static const String filter = 'Filter';
  static const String chooseRecord = 'Choose record';
  static const String graphEditTitle = 'Edit entry';
  static const String startMinusFive = 'Start −5 min';
  static const String startPlusFive = 'Start +5 min';
  static const String showAll = 'Show all';
  static const String noBreaks = 'no breaks';
  static const String hasBreaks = 'breaks';
  static const String neighbourDays = 'Neighbouring days';
  static const String saveView = 'Save view';
  static const String viewName = 'View name';
  static const String endpointMarkers = 'Endpoint markers';
  static const String durationsLabel = 'Durations';
  static const String pointsLabel = 'Points';
  static const String labelsLabel = 'Labels';
  static const String colourLabel = 'Colour';
  static const String highlightTagLabel = 'Highlight tag';
  static const String legendSettings = 'Legend settings';
  static const String showAllFilters = 'Filter types, tags or answers';
  static const String historySearch = 'Search entries';
  static const String answerFilter = 'Answer';
  static const String dateAndTime = 'Date and time';
  static const String startDate = 'Start date';
  static const String startTime = 'Start time';
  static const String now = 'Now';
  static const String redo = 'Redo';
  static const String invalidDate = 'Use YYYY-MM-DD.';
  static const String invalidTime = 'Use HH:MM.';
  static const String chooseOccurrence =
      'This local time happens twice. Choose which occurrence to keep.';
  static const String firstOccurrence = 'First occurrence';
  static const String secondOccurrence = 'Second occurrence';
  static const String missingLocalTime =
      'This local time is skipped by the zone change.';
  static const String newEntry = 'New entry';
  static const String entryType = 'Entry type';
  static const String suggestionOneHour = 'One-hour suggestion';
  static const String saveDraft = 'Save entry';
  static const String gapsLabel = 'Gaps';
  static const String editEntryShort = 'Edit';
  static const String personalView = 'Personal view';
  static const String wakeTimeAndLight = 'Wake time + light';

  static String graphPlotSemantics(String person) => '$person diary graph';

  // Analysis: wake views and statistics (M6).
  static const String analysisTitle = 'Analysis';
  static const String dayMilestonesTitle = 'Day milestones';
  static const String statsNoDayMilestones = 'No day milestones in this range.';
  static const String analysisGraphZone = 'Graph zone';
  static const String statisticsTitle = 'Statistics';
  static const String statsDurationsTitle = 'Durations';
  static const String statsUnitHours = 'Hours';
  static const String statsUnitClockChange = 'Clock change';
  static const String statsWakeChangeTitle = 'Wake-time change';
  static const String statsNoClockChanges = 'No clock changes yet.';
  static const String statsByTypeTitle = 'By type';
  static const String statsByTagTitle = 'By tag';
  static const String statsNoExclusions = 'No exclusions.';
  static const String statsExclusionOpen =
      'Open interval — not counted as complete';
  static const String statsExclusionDisputed =
      'Disputed night — excluded from settled totals';
  static const String statsExcludedCount = 'Excluded';
  static const String statsNoEntries = 'No entries to summarise yet.';
  static const String statsNoDurationData = 'No completed intervals yet.';

  static String statsExcludedTitle(int count) => '$statsExcludedCount ($count)';

  static String statsEntryCount(String name, int count) =>
      '$name · $count ${count == 1 ? 'entry' : 'entries'}';

  static String formatHours(double value) => '${_trimNumber(value)} h';

  static String _trimNumber(double value) {
    final rounded = (value * 100).round() / 100;
    var text = rounded.toStringAsFixed(2);
    while (text.endsWith('0') && !text.endsWith('.0')) {
      text = text.substring(0, text.length - 1);
    }
    return text;
  }

  static String formatSignedMinutes(double value) {
    return '${value > 0 ? '+' : ''}${formatMinutes(value)}';
  }

  static String formatMinutes(double value) {
    if (value == value.truncate()) return '${value.truncate()} min';
    final sign = value < 0 ? '-' : '';
    final seconds = value.abs() * 60;
    final minutes = seconds ~/ 60;
    final remainder = seconds - minutes * 60;
    final prefix = minutes == 0 ? '' : '$minutes min ';
    return '$sign$prefix${formatSeconds(remainder)} s';
  }

  static String formatSeconds(double seconds) {
    final fixed = seconds.toStringAsFixed(6);
    if (seconds > 0 && fixed == '0.000000') return '<0.000001';
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  static String hoursSummary(double mean, double median, double iqr) {
    return 'Mean ${formatHours(mean)} · Median ${formatHours(median)} · '
        'IQR ${formatHours(iqr)}';
  }

  static String clockChangeSummary(double mean, double median, double iqr) {
    return 'Mean ${formatSignedMinutes(mean)} · '
        'Median ${formatSignedMinutes(median)} · '
        'IQR ${formatMinutes(iqr)}';
  }

  // Wake and analysis views (M6).
  static const String analysisViewsTitle = 'Views';
  static const String viewSleepClock = 'Sleep clock';
  static const String viewWakeChange = 'Wake change';
  static const String viewDurationTrend = 'Duration trend';
  static const String viewLightSessions = 'Light sessions';
  static const String wakeSeriesDaily = 'Daily';
  static const String wakeSeriesEpisodes = 'Episodes';
  static const String sleepClockTitle = 'Sleep clock';
  static const String sleepClockEmpty = 'No completed sleep sessions yet.';
  static const String sleepClockLocalTime = 'Local time';
  static const String wakeChangeTitle = 'Wake-time change';
  static const String wakeChangeNoData = 'No wake times yet.';
  static const String wakeChangeNoComparison = 'No comparable clear wake yet.';
  static const String wakeChangeAwaitingChoice = 'Awaiting choice';
  static const String wakeChangeNoComparisonLabel = 'No comparison';
  static const String chartAxisDiaryDay = 'Diary day';
  static const String chartAxisWakeEpisode = 'Wake episode';
  static const String chartAxisDate = 'Date';
  static const String chartAxisStartTime = 'Start time';
  static const String durationTrendTitle = 'Duration trend';
  static const String durationTrendEmpty = 'No completed intervals yet.';
  static const String lightSessionsTitle = 'Light sessions';
  static const String lightSessionsEmpty = 'No light sessions yet.';
  static const String lightSessionsOpenExcluded =
      'Open light session excluded — no completed duration.';
  static const String lightReadingEmpty =
      'No light readings recorded for these sessions at last load. This chart shows duration against start time only.';
  static const String lightReadingHint =
      'This chart shows duration against start time only. Open an entry to check its ambient light readings.';

  static String sleepClockSemantics(int count) =>
      'Sleep clock, $count completed ${count == 1 ? 'session' : 'sessions'}';

  static String wakeChangeGapMissing(String day) =>
      '$day: no wake recorded — line broken.';

  static String wakeChangeGapAmbiguous(String day) =>
      '$day: unlinked wakes — choose one to connect the line.';

  static String wakeChangeChoose(String time) => 'Choose $time';

  static String wakeChangeOpenExcluded(int count) =>
      '$count open ${count == 1 ? 'sleep' : 'sleeps'} excluded — no completed '
      'wake recorded.';

  static String durationTrendOpenExcluded(int count) =>
      '$count open ${count == 1 ? 'interval' : 'intervals'} excluded — no '
      'completed duration.';
}
