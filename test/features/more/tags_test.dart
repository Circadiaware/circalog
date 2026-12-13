import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  test('tags are alphabetical, case-insensitive and shared', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final inez = await store.createPerson(inezPerson());
    final leo = await store.createPerson(leoPerson());

    final tags = await store.ensureTags(<String>[
      'Dinner',
      'coffee',
      'Coffee',
      'Breakfast',
    ]);
    expect(tags.map((tag) => tag.name), <String>[
      'Breakfast',
      'coffee',
      'Dinner',
    ]);
    expect((await store.tags()).map((tag) => tag.name), <String>[
      'Breakfast',
      'coffee',
      'Dinner',
    ]);

    final inezCoffee = await _coffee(store, inez.id, 'op-inez-coffee');
    final leoTags = await store.ensureTags(<String>['Breakfast']);
    final result = await store.apply(
      SetEventTags(
        operationId: OperationId('op-leo-tags'),
        personId: leo.id,
        requestedAt: DateTime.utc(2026, 12, 11, 16, 10),
        eventId: (await _coffee(store, leo.id, 'op-leo-coffee')).id,
        tagNames: leoTags.map((tag) => tag.name).toList(),
        expectedRevision: (await store.history(leo.id)).single.revisionId,
      ),
    );
    expect(result, isA<Committed>());

    final inezDetails = await store.detailsFor(inezCoffee);
    expect(inezDetails.tags, isEmpty);
    final leoDetails = await store.detailsFor(
      (await store.history(leo.id)).single,
    );
    expect(leoDetails.tags.single.name, 'Breakfast');
    expect(await store.tags(), hasLength(3));
  });

  test('note and labelled links persist and never open a URL', () async {
    final path = await tempDatabasePath();
    final first = await SqliteStore.open(path);
    final person = await first.ensureDefaultPerson();
    await first.ensureDefaultTypes();
    final event = await _coffee(first, person.id, 'op-coffee-details');

    await first.apply(
      SetEventNote(
        operationId: OperationId('op-note'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 16, 10),
        eventId: event.id,
        note: 'With Inez',
        expectedRevision: event.revisionId,
      ),
    );
    final noted = await first.eventById(event.id);
    await first.apply(
      SetEventLinks(
        operationId: OperationId('op-links'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 16, 11),
        eventId: event.id,
        links: const <EventLinkDraft>[
          EventLinkDraft(label: 'Menu', url: 'https://example.test/menu'),
        ],
        expectedRevision: noted!.revisionId,
      ),
    );
    await first.close();

    final second = await SqliteStore.open(path);
    addTearDown(() async {
      await second.close();
      await removeDatabaseFiles(path);
    });
    final stored = await second.eventById(event.id);
    expect(stored!.note, 'With Inez');
    final details = await second.detailsFor(stored);
    expect(details.links.single.label, 'Menu');
    expect(details.links.single.url, 'https://example.test/menu');
  });

  test('a clearable rating and a required text answer drive Incomplete', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final rating = Question(
      id: const QuestionId('q-rating'),
      prompt: 'Rate the coffee',
      kind: QuestionKind.rating,
      askTiming: AskTiming.afterStart,
      required: true,
      position: 0,
    );
    final text = Question(
      id: const QuestionId('q-text'),
      prompt: 'Who joined?',
      kind: QuestionKind.text,
      askTiming: AskTiming.afterStart,
      required: true,
      position: 1,
    );
    await store.saveQuestion(rating);
    await store.saveQuestion(text);
    final event = await _coffee(store, person.id, 'op-question-coffee');

    expect(await store.incompleteEventIds(person.id), <EventId>{event.id});

    await _answer(store, person.id, event.id, rating.id, '4');
    expect(await store.incompleteEventIds(person.id), <EventId>{event.id});

    await _answer(store, person.id, event.id, text.id, '  ');
    expect(await store.incompleteEventIds(person.id), <EventId>{event.id});

    await _answer(store, person.id, event.id, text.id, 'Inez');
    expect(await store.incompleteEventIds(person.id), isEmpty);

    await _answer(store, person.id, event.id, rating.id, null);
    expect(await store.incompleteEventIds(person.id), <EventId>{event.id});
    final answers = await store.answersFor(event.id);
    expect(answers.map((answer) => answer.questionId), <QuestionId>{
      text.id,
    });
  });
}

Future<EventRecord> _coffee(
  SqliteStore store,
  PersonId personId,
  String operationId,
) async {
  final result = await store.apply(
    StartEvent(
      operationId: OperationId(operationId),
      personId: personId,
      requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
      typeId: const EventTypeId('t-coffee'),
      start: atUtc(2026, 12, 11, 16, 5, 60),
    ),
  );
  return (result as Committed).event;
}

Future<void> _answer(
  SqliteStore store,
  PersonId personId,
  EventId eventId,
  QuestionId questionId,
  String? value,
) async {
  final result = await store.apply(
    AnswerQuestion(
      operationId: OperationId('op-${questionId.value}-${value ?? 'clear'}'),
      personId: personId,
      requestedAt: DateTime.utc(2026, 12, 11, 16, 20),
      eventId: eventId,
      questionId: questionId,
      value: value,
    ),
  );
  expect(result, isA<Committed>());
}
