import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/features/editor/editor_controller.dart';
import 'package:circalog/features/log/log_controller.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  test('the tap is saved before a required answer is prompted', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final clock = fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60));
    final controller = LogController(store: store, clock: clock);
    addTearDown(controller.dispose);
    await controller.load();
    final person = controller.person!;
    final question = Question(
      id: const QuestionId('q-coffee-text'),
      prompt: 'Who joined?',
      kind: QuestionKind.text,
      askTiming: AskTiming.afterStart,
      required: true,
    );
    await store.saveQuestion(question);
    await controller.reloadTypes();

    await controller.onTapType(const EventTypeId('t-coffee'));

    expect(controller.receipt, isA<Saved>());
    final saved = (controller.receipt as Saved).event;
    expect(await store.eventById(saved.id), isNotNull);
    expect(
      await store.incompleteEventIds(person.id),
      <EventId>{saved.id},
    );
    final prompt = controller.pendingPrompt;
    expect(prompt, isNotNull);
    expect(prompt!.event.id, saved.id);
    expect(prompt.questions.single.id, question.id);

    await controller.submitPrompt(<QuestionId, String?>{
      question.id: 'Inez',
    });

    expect(controller.pendingPrompt, isNull);
    expect(await store.incompleteEventIds(person.id), isEmpty);
    expect((await store.answersFor(saved.id)).single.value, 'Inez');
    final answered = (await store.eventById(saved.id))!;
    expect(answered.parentRevisionId, saved.revisionId);
    expect((controller.receipt as Saved).event.revisionId, answered.revisionId);

    await controller.onTapType(sleepType().id);
    await controller.submitPrompt({question.id: 'Alone'});
    final active = controller.activeEventFor(sleepType().id)!;
    expect(active.revisionId, (await store.eventById(active.id))!.revisionId);
  });

  test('a next-start question names and attaches to the previous entry', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    await store.createEventType(mealType());
    final question = Question(
      id: const QuestionId('q-previous-meal'),
      prompt: 'Rate the previous meal',
      kind: QuestionKind.rating,
      askTiming: AskTiming.nextStart,
      required: true,
      position: 0,
    );
    await store.saveQuestion(question);
    final first = await store.apply(
      StartEvent(
        operationId: OperationId('op-meal-first-start'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 11, 0),
        typeId: const EventTypeId('t-meal'),
        start: atUtc(2026, 12, 11, 12, 0, 60),
      ),
    );
    final firstEvent = (first as Committed).event;
    await store.apply(
      EndEvent(
        operationId: OperationId('op-meal-first-end'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 11, 30),
        eventId: firstEvent.id,
        end: atUtc(2026, 12, 11, 12, 30, 60),
        expectedRevision: firstEvent.revisionId,
      ),
    );

    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 12, 12, 0, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    await controller.onTapType(const EventTypeId('t-meal'));

    final prompt = controller.pendingPrompt;
    expect(prompt, isNotNull);
    expect(prompt!.event.id, firstEvent.id);
    expect(prompt.title, contains('previous Meal'));
    expect(prompt.questions.single.id, question.id);

    await controller.submitPrompt(<QuestionId, String?>{
      question.id: '4',
    });

    final previousAnswers = await store.answersFor(firstEvent.id);
    expect(previousAnswers.single.value, '4');
    final newEvent = controller.activeEventFor(const EventTypeId('t-meal'))!;
    expect(newEvent.id, isNot(firstEvent.id));
    expect(await store.answersFor(newEvent.id), isEmpty);
    expect(await store.incompleteEventIds(person.id), isEmpty);
  });

  test('the editor saves the entry even when a required answer is missing', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final question = Question(
      id: const QuestionId('q-editor-text'),
      prompt: 'Notes for the day',
      kind: QuestionKind.text,
      askTiming: AskTiming.afterStart,
      required: true,
    );
    await store.saveQuestion(question);
    final event = (await store.apply(
      StartEvent(
        operationId: OperationId('op-editor-coffee'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
        typeId: const EventTypeId('t-coffee'),
        start: atUtc(2026, 12, 11, 16, 5, 60),
      ),
    ) as Committed).event;

    final editor = EditorController(
      store: store,
      event: event,
      type: coffeeType(),
      person: person,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 10, 60)),
    );
    addTearDown(editor.dispose);
    await editor.loadDetails();
    editor.setNote('Saved first');
    expect(editor.hasMissingRequired, isTrue);
    expect(await editor.save(), isTrue);

    expect(await store.incompleteEventIds(person.id), <EventId>{event.id});
    final stored = await store.eventById(event.id);
    expect(stored!.note, 'Saved first');

    editor.setAnswer(question.id, 'Answered later');
    expect(await editor.save(), isTrue);
    expect(await store.incompleteEventIds(person.id), isEmpty);
    expect((await store.answersFor(event.id)).single.value, 'Answered later');
  });

  test('one shared question serves two people without sharing answers', () async {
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
    final question = Question(
      id: const QuestionId('q-shared'),
      prompt: 'How was it?',
      kind: QuestionKind.yesNo,
      askTiming: AskTiming.afterStart,
      required: true,
    );
    await store.saveQuestion(question);

    for (final person in <String>[inez.id.value, leo.id.value]) {
      final result = await store.apply(
        StartEvent(
          operationId: OperationId('op-$person'),
          personId: PersonId(person),
          requestedAt: DateTime.utc(2026, 12, 11, 15, 5),
          typeId: const EventTypeId('t-coffee'),
          start: atUtc(2026, 12, 11, 16, 5, 60),
        ),
      );
      final event = (result as Committed).event;
      expect(
        (await store.dueQuestionsFor(PersonId(person), event))
            .map((due) => due.id),
        <QuestionId>[question.id],
      );
    }
    expect(await store.incompleteEventIds(inez.id), hasLength(1));
    expect(await store.incompleteEventIds(leo.id), hasLength(1));
  });
}
