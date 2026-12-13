import 'package:flutter/foundation.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/ids.dart';
import '../../domain/instant.dart';
import '../../domain/operation.dart';
import '../../domain/person.dart';
import '../../domain/question.dart';

/// The shared editor draft. It owns an independent start and a fixed end, and
/// its save issues CorrectStart only for the start: no end field is ever
/// written. Tags, note, links and answers are saved after the entry exists;
/// a missing required answer never blocks the entry and leaves it Incomplete.
class EditorController extends ChangeNotifier {
  EditorController({
    required this.store,
    required this.event,
    required this.type,
    required this.person,
    required this.clock,
  }) : start = event.start,
       end = event.end,
       note = event.note,
       _initialNote = event.note,
       _initialStart = event.start;

  final LocalStore store;
  final EventRecord event;
  final EventType type;
  final Person person;
  final Clock clock;

  Instant start;
  final Instant? end;
  DiaryIssue? issue;
  bool saving = false;
  EventRecord? updatedEvent;

  String note;
  List<Tag> allTags = const <Tag>[];
  Set<TagId> selectedTagIds = <TagId>{};
  List<EventLinkDraft> links = <EventLinkDraft>[];
  List<Question> questions = const <Question>[];
  Map<QuestionId, String> answers = <QuestionId, String>{};
  bool detailsLoading = false;
  String? detailsError;

  late Instant _initialStart;
  late String _initialNote;
  Set<TagId> _initialTagIds = <TagId>{};
  List<EventLinkDraft> _initialLinks = <EventLinkDraft>[];
  Map<QuestionId, String> _initialAnswers = <QuestionId, String>{};

  EventRecord get current => updatedEvent ?? event;

  bool get changed =>
      start != _initialStart ||
      note != _initialNote ||
      !_sameTagIds(selectedTagIds, _initialTagIds) ||
      !_sameLinks(links, _initialLinks) ||
      !_sameAnswers(answers, _initialAnswers);

  bool get canSave => changed && issue == null && !saving && !detailsLoading;

  List<Tag> get selectedTags {
    final selected = <Tag>[
      for (final tag in allTags)
        if (selectedTagIds.contains(tag.id)) tag,
    ];
    return selected;
  }

  bool get hasMissingRequired {
    for (final question in questions) {
      if (question.required &&
          isAnswerMissing(question, answers[question.id])) {
        return true;
      }
    }
    return false;
  }

  Future<void> loadDetails() async {
    detailsLoading = true;
    detailsError = null;
    notifyListeners();
    try {
      allTags = await store.tags();
      final details = await store.detailsFor(current);
      note = current.note;
      _initialNote = note;
      selectedTagIds = <TagId>{for (final tag in details.tags) tag.id};
      _initialTagIds = <TagId>{...selectedTagIds};
      links = <EventLinkDraft>[
        for (final link in details.links)
          EventLinkDraft(label: link.label, url: link.url),
      ];
      _initialLinks = <EventLinkDraft>[...links];
      questions = await store.questions();
      answers = <QuestionId, String>{...details.answers};
      _initialAnswers = <QuestionId, String>{...answers};
    } catch (_) {
      detailsError = CircalogStrings.detailsUnavailable;
    }
    detailsLoading = false;
    notifyListeners();
  }

  /// [wallClock] carries the intended local reading in its year, month, day,
  /// hour and minute fields. The recorded offset and zone are preserved.
  void setStartWallClock(DateTime wallClock) {
    start = Instant(
      utc: DateTime.utc(
        wallClock.year,
        wallClock.month,
        wallClock.day,
        wallClock.hour,
        wallClock.minute,
      ).subtract(Duration(minutes: event.start.offsetMinutes)),
      offsetMinutes: event.start.offsetMinutes,
      zoneName: event.start.zoneName,
    );
    _validate();
    notifyListeners();
  }

  void setParseIssue(String message) {
    issue = DiaryIssue('start', message);
    notifyListeners();
  }

  void setNote(String value) {
    note = value;
    notifyListeners();
  }

  void toggleTag(TagId tagId) {
    if (!selectedTagIds.add(tagId)) {
      selectedTagIds.remove(tagId);
    }
    notifyListeners();
  }

  Future<void> addTag(String name) async {
    try {
      final tag = await store.ensureTag(name);
      allTags = await store.tags();
      selectedTagIds.add(tag.id);
      notifyListeners();
    } catch (_) {
      issue = const DiaryIssue('tag', CircalogStrings.tagNotSaved);
      notifyListeners();
    }
  }

  void addLink(EventLinkDraft draft) {
    links = <EventLinkDraft>[...links, draft];
    notifyListeners();
  }

  void removeLink(int index) {
    if (index < 0 || index >= links.length) {
      return;
    }
    links = <EventLinkDraft>[
      for (var i = 0; i < links.length; i++)
        if (i != index) links[i],
    ];
    notifyListeners();
  }

  void setAnswer(QuestionId questionId, String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      answers.remove(questionId);
    } else {
      answers[questionId] = value!;
    }
    notifyListeners();
  }

  String get previewText {
    final fixedEnd = end;
    if (fixedEnd == null) {
      return '${dateLabel(start)} ${clockLabel(start)} · ${CircalogStrings.open}';
    }
    final duration = fixedEnd.utc.difference(start.utc);
    return '${dateLabel(start)} ${clockLabel(start)} → '
        '${dateLabel(fixedEnd)} ${clockLabel(fixedEnd)} · '
        '${durationLabel(duration)} · End unchanged';
  }

  Future<bool> save() async {
    if (!canSave) {
      return false;
    }
    saving = true;
    issue = null;
    notifyListeners();
    var currentEvent = current;
    try {
      if (start != _initialStart) {
        final result = await store.apply(
          CorrectStart(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            start: start,
            expectedRevision: currentEvent.revisionId,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      if (note != _initialNote) {
        final result = await store.apply(
          SetEventNote(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            note: note,
            expectedRevision: currentEvent.revisionId,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      if (!_sameTagIds(selectedTagIds, _initialTagIds)) {
        final names = <String>[
          for (final tag in selectedTags) tag.name,
        ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        final result = await store.apply(
          SetEventTags(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            tagNames: names,
            expectedRevision: currentEvent.revisionId,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      if (!_sameLinks(links, _initialLinks)) {
        final result = await store.apply(
          SetEventLinks(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            links: links,
            expectedRevision: currentEvent.revisionId,
          ),
        );
        final updated = _committedEvent(result);
        if (updated == null) {
          return _stopAfterFailure(result);
        }
        currentEvent = updated;
      }
      for (final question in questions) {
        final value = answers[question.id];
        if (_sameAnswer(value, _initialAnswers[question.id])) {
          continue;
        }
        final result = await store.apply(
          AnswerQuestion(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: clock.now().utc,
            eventId: currentEvent.id,
            questionId: question.id,
            value: value,
          ),
        );
        if (result is! Committed && result is! AlreadyApplied) {
          return _stopAfterFailure(result);
        }
      }
      updatedEvent = currentEvent;
      _initialStart = start;
      _initialNote = note;
      _initialTagIds = <TagId>{...selectedTagIds};
      _initialLinks = <EventLinkDraft>[...links];
      _initialAnswers = <QuestionId, String>{...answers};
      saving = false;
      notifyListeners();
      return true;
    } catch (_) {
      issue = const DiaryIssue('store', CircalogStrings.changeNotSaved);
      saving = false;
      notifyListeners();
      return false;
    }
  }

  EventRecord? _committedEvent(CommitResult result) {
    return switch (result) {
      Committed(:final event) => event,
      AlreadyApplied(:final event) => event,
      _ => null,
    };
  }

  bool _stopAfterFailure(CommitResult result) {
    switch (result) {
      case RevisionConflict():
        issue = const DiaryIssue(
          'revision',
          CircalogStrings.changedElsewhere,
        );
        break;
      case Rejected(:final issue):
        this.issue = issue;
        break;
      case Committed():
      case AlreadyApplied():
        issue = const DiaryIssue('store', CircalogStrings.changeNotSaved);
        break;
    }
    saving = false;
    notifyListeners();
    return false;
  }
  bool _sameTagIds(Set<TagId> a, Set<TagId> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final id in a) {
      if (!b.contains(id)) {
        return false;
      }
    }
    return true;
  }

  bool _sameLinks(List<EventLinkDraft> a, List<EventLinkDraft> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i].label != b[i].label || a[i].url != b[i].url) {
        return false;
      }
    }
    return true;
  }

  bool _sameAnswers(Map<QuestionId, String> a, Map<QuestionId, String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }

  bool _sameAnswer(String? a, String? b) {
    return (a?.trim() ?? '') == (b?.trim() ?? '');
  }

  void _validate() {
    final fixedEnd = end;
    if (fixedEnd != null && !fixedEnd.utc.isAfter(start.utc)) {
      issue = const DiaryIssue('start', CircalogStrings.startBeforeEnd);
      return;
    }
    issue = null;
  }
}
