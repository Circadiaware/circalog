import 'event.dart';
import 'ids.dart';

/// A shared tag definition. Tags are alphabetical and case-insensitive for
/// lookup; the stored spelling is the one first used.
final class Tag {
  const Tag({required this.id, required this.name});

  final TagId id;
  final String name;
}

/// One link stored on an event. M2 stores the label and URL only; it never
/// opens a URL automatically.
final class EventLink {
  const EventLink({
    required this.id,
    required this.label,
    required this.url,
    required this.position,
  });

  final EventLinkId id;
  final String label;
  final String url;
  final int position;

  DiaryIssue? validate() {
    if (label.trim().isEmpty) {
      return const DiaryIssue('link', 'A link needs a label.');
    }
    if (url.trim().isEmpty) {
      return const DiaryIssue('link', 'A link needs a URL.');
    }
    return null;
  }
}

/// A link as typed in a draft before it is stored.
final class EventLinkDraft {
  const EventLinkDraft({required this.label, required this.url});

  final String label;
  final String url;
}

enum QuestionKind { rating, yesNo, text }

enum AskTiming { onEdit, afterStart, afterEnd, nextStart }

/// A shared ordered question. Answers are always per event.
final class Question {
  const Question({
    required this.id,
    required this.prompt,
    required this.kind,
    required this.askTiming,
    this.required = false,
    this.position = 0,
  });

  final QuestionId id;
  final String prompt;
  final QuestionKind kind;
  final AskTiming askTiming;
  final bool required;
  final int position;

  Question copyWith({
    String? prompt,
    QuestionKind? kind,
    AskTiming? askTiming,
    bool? required,
    int? position,
  }) {
    return Question(
      id: id,
      prompt: prompt ?? this.prompt,
      kind: kind ?? this.kind,
      askTiming: askTiming ?? this.askTiming,
      required: required ?? this.required,
      position: position ?? this.position,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id.value,
      'prompt': prompt,
      'kind': kind.name,
      'askTiming': askTiming.name,
      'required': required,
      'position': position,
    };
  }

  static Question fromJson(Map<String, Object?> json) {
    return Question(
      id: QuestionId(json['id']! as String),
      prompt: json['prompt']! as String,
      kind: QuestionKind.values.firstWhere(
        (kind) => kind.name == json['kind'],
        orElse: () => QuestionKind.text,
      ),
      askTiming: AskTiming.values.firstWhere(
        (timing) => timing.name == json['askTiming'],
        orElse: () => AskTiming.afterEnd,
      ),
      required: json['required'] == true,
      position: json['position'] as int? ?? 0,
    );
  }

  DiaryIssue? validate() {
    if (prompt.trim().isEmpty) {
      return const DiaryIssue('prompt', 'A question needs a prompt.');
    }
    if (position < 0) {
      return const DiaryIssue('position', 'A position cannot be negative.');
    }
    return null;
  }
}

final class QuestionAnswer {
  const QuestionAnswer({
    required this.questionId,
    required this.eventId,
    required this.value,
  });

  final QuestionId questionId;
  final EventId eventId;
  final String value;
}

/// Tags, links and answers stored beside one event. Note text lives on the
/// event itself so it travels with the event revision.
final class EventDetails {
  const EventDetails({
    this.tags = const <Tag>[],
    this.links = const <EventLink>[],
    this.answers = const <QuestionId, String>{},
    this.importedSource,
  });

  final List<Tag> tags;
  final List<EventLink> links;
  final Map<QuestionId, String> answers;
  final Map<String, Object?>? importedSource;

  String? answerFor(QuestionId questionId) => answers[questionId];
}

bool isAnswerMissing(Question question, String? value) {
  if (value == null) {
    return true;
  }
  return value.trim().isEmpty;
}

/// A prompt attaches to the named event, which may be the previous entry for
/// a next-start question rather than the entry just saved.
final class QuestionPrompt {
  const QuestionPrompt({
    required this.event,
    required this.questions,
    required this.title,
    required this.subtitle,
  });

  final EventRecord event;
  final List<Question> questions;
  final String title;
  final String subtitle;
}
