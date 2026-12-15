import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/features/graph/graph_screen.dart';

import '../../support/delegating_store.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

final class BlockingDetailsStore extends DelegatingLocalStore {
  BlockingDetailsStore(super.delegate);

  Completer<void>? gate;

  @override
  Future<EventDetails> detailsFor(EventRecord event) async {
    final currentGate = gate;
    if (currentGate != null) {
      await currentGate.future;
    }
    return super.detailsFor(event);
  }
}

/// Review finding: switching the selected event in the wide Graphs editor must
/// reload tags, links, answers, stages and dated interruptions for the new
/// controller before any save, so anchoring works and child details are never
/// wiped.
void main() {
  final clock = fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60));

  testWidgets('switching between plotted events reloads details and saves without losing gaps, tags, links or answers', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final person = await store.ensureDefaultPerson();
    await store.ensureDefaultTypes();
    final question = Question(
      id: const QuestionId('q-switch-mood'),
      prompt: 'How was it?',
      kind: QuestionKind.text,
      askTiming: AskTiming.onEdit,
    );
    await store.saveQuestion(question);

    Future<EventRecord> closedNight({
      required String prefix,
      required DateTime start,
      required DateTime end,
      required String tag,
      required String linkLabel,
      required String linkUrl,
      required String answer,
    }) async {
      final opened = (await store.apply(
        StartEvent(
          operationId: OperationId('op-$prefix-start'),
          personId: person.id,
          requestedAt: start.toUtc(),
          typeId: const EventTypeId('t-sleep'),
          start: atUtc(
            start.year,
            start.month,
            start.day,
            start.hour,
            start.minute,
            60,
          ),
        ),
      ) as Committed).event;
      var closed = (await store.apply(
        EndEvent(
          operationId: OperationId('op-$prefix-end'),
          personId: person.id,
          requestedAt: end.toUtc(),
          eventId: opened.id,
          end: atUtc(end.year, end.month, end.day, end.hour, end.minute, 60),
          expectedRevision: opened.revisionId,
        ),
      ) as Committed).event;
      closed = (await store.apply(
        SetEventTags(
          operationId: OperationId('op-$prefix-tags'),
          personId: person.id,
          requestedAt: end.toUtc(),
          eventId: closed.id,
          tagNames: <String>[tag],
          expectedRevision: closed.revisionId,
        ),
      ) as Committed).event;
      closed = (await store.apply(
        SetEventLinks(
          operationId: OperationId('op-$prefix-links'),
          personId: person.id,
          requestedAt: end.toUtc(),
          eventId: closed.id,
          links: <EventLinkDraft>[
            EventLinkDraft(label: linkLabel, url: linkUrl),
          ],
          expectedRevision: closed.revisionId,
        ),
      ) as Committed).event;
      closed = (await store.apply(
        AnswerQuestion(
          operationId: OperationId('op-$prefix-answer'),
          personId: person.id,
          requestedAt: end.toUtc(),
          eventId: closed.id,
          questionId: question.id,
          value: answer,
        ),
      ) as Committed).event;
      return closed;
    }

    final eventA = await closedNight(
      prefix: 'switch-a',
      start: DateTime.utc(2026, 12, 11, 23, 10),
      end: DateTime.utc(2026, 12, 12, 7, 10),
      tag: 'Alpha',
      linkLabel: 'Alpha link',
      linkUrl: 'https://example.test/alpha',
      answer: 'first',
    );
    final eventB = await closedNight(
      prefix: 'switch-b',
      start: DateTime.utc(2026, 12, 10, 22, 30),
      end: DateTime.utc(2026, 12, 11, 6, 30),
      tag: 'Beta',
      linkLabel: 'Beta link',
      linkUrl: 'https://example.test/beta',
      answer: 'second',
    );
    // Event B carries a dated interruption so CorrectStart requires the
    // editor to have loaded interruptions and pass anchorDatedGaps.
    final withGap = (await store.apply(
      AddInterruption.known(
        operationId: const OperationId('op-switch-b-gap'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 11, 7, 0),
        eventId: eventB.id,
        start: atUtc(2026, 12, 11, 1, 0, 60),
        end: atUtc(2026, 12, 11, 1, 20, 60),
        expectedRevision: eventB.revisionId,
      ),
    ) as Committed).event;

    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: await store.types(),
            clock: clock,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<GraphScreenState>(find.byType(GraphScreen));
    final controller = state.controller;

    controller.selectEvent(eventA.id);
    await tester.pumpAndSettle();
    expect(controller.editor!.interruptions, isEmpty);
    expect(
      controller.editor!.selectedTags.map((tag) => tag.name),
      <String>['Alpha'],
    );

    // Switch to B: the editor widget stays mounted and must reload details on
    // the replacement controller.
    controller.selectEvent(withGap.id);
    await tester.pumpAndSettle();
    final editorB = controller.editor!;
    expect(editorB.detailsLoading, isFalse);
    expect(
      editorB.interruptions,
      hasLength(1),
      reason: 'dated gaps must load before anchorDatedGaps is decided',
    );
    expect(
      editorB.selectedTags.map((tag) => tag.name),
      <String>['Beta'],
    );
    expect(
      editorB.links.map((link) => link.label),
      <String>['Beta link'],
    );
    expect(editorB.answers[question.id], 'second');
    expect(find.textContaining('Beta link'), findsWidgets);

    controller.nudgeStart(-5);
    expect(editorB.canSave, isTrue);
    expect(await controller.saveSelected(), isTrue);
    await tester.pumpAndSettle();

    final storedB = await store.eventById(withGap.id);
    expect(storedB!.start.local.hour, 22);
    expect(storedB.start.local.minute, 25);
    expect(storedB.end!.utc, withGap.end!.utc);
    final detailsB = await store.detailsFor(storedB);
    expect(detailsB.tags.map((tag) => tag.name), <String>['Beta']);
    expect(detailsB.links.map((link) => link.label), <String>['Beta link']);
    expect(detailsB.links.single.url, 'https://example.test/beta');
    expect(detailsB.answers[question.id], 'second');
    final gapsB = await store.interruptionsFor(withGap.id);
    expect(gapsB, hasLength(1));
    expect(gapsB.single.start!.utc, atUtc(2026, 12, 11, 1, 0, 60).utc);
    expect(gapsB.single.end!.utc, atUtc(2026, 12, 11, 1, 20, 60).utc);

    // Switch back to A and confirm its details reload too, then edit and save
    // without losing Alpha data.
    controller.selectEvent(eventA.id);
    await tester.pumpAndSettle();
    final editorA = controller.editor!;
    expect(editorA.selectedTags.map((tag) => tag.name), <String>['Alpha']);
    expect(editorA.links.map((link) => link.label), <String>['Alpha link']);
    expect(editorA.answers[question.id], 'first');
    controller.nudgeStart(-5);
    expect(await controller.saveSelected(), isTrue);
    await tester.pumpAndSettle();
    final storedA = await store.eventById(eventA.id);
    expect(storedA!.start.local.minute, 5);
    final detailsA = await store.detailsFor(storedA);
    expect(detailsA.tags.map((tag) => tag.name), <String>['Alpha']);
    expect(detailsA.links.map((link) => link.label), <String>['Alpha link']);
    expect(detailsA.answers[question.id], 'first');

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('saving is blocked while the switched controller reloads details', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final raw = await SqliteStore.open(path);
    addTearDown(() async {
      await raw.close();
      await removeDatabaseFiles(path);
    });
    final person = await raw.ensureDefaultPerson();
    await raw.ensureDefaultTypes();
    final eventA = night(
      atUtc(2026, 12, 11, 23, 10, 60),
      atUtc(2026, 12, 12, 7, 10, 60),
    );
    final eventB = night(
      atUtc(2026, 12, 10, 22, 30, 60),
      atUtc(2026, 12, 11, 6, 30, 60),
    );
    final savedA = (await raw.apply(
      CreateEvent(
        operationId: const OperationId('op-block-a'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        typeId: eventA.typeId,
        start: eventA.start,
        end: eventA.end,
      ),
    ) as Committed).event;
    final savedB = (await raw.apply(
      CreateEvent(
        operationId: const OperationId('op-block-b'),
        personId: person.id,
        requestedAt: DateTime.utc(2026, 12, 12, 8, 0),
        typeId: eventB.typeId,
        start: eventB.start,
        end: eventB.end,
      ),
    ) as Committed).event;
    final store = BlockingDetailsStore(raw);
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(
          body: GraphScreen(
            store: store,
            person: person,
            types: await raw.types(),
            clock: clock,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<GraphScreenState>(find.byType(GraphScreen));
    final controller = state.controller;
    controller.selectEvent(savedA.id);
    await tester.pumpAndSettle();

    store.gate = Completer<void>();
    controller.selectEvent(savedB.id);
    await tester.pump();
    final editorB = controller.editor!;
    expect(editorB.detailsLoading, isTrue);
    controller.nudgeStart(-5);
    expect(editorB.canSave, isFalse);
    expect(await controller.saveSelected(), isFalse);
    expect(
      (await raw.eventById(savedB.id))!.start.local.minute,
      30,
      reason: 'no write may happen before details finish loading',
    );

    store.gate!.complete();
    store.gate = null;
    await tester.pumpAndSettle();
    expect(editorB.detailsLoading, isFalse);
    expect(editorB.canSave, isTrue);
    expect(await controller.saveSelected(), isTrue);
    expect((await raw.eventById(savedB.id))!.start.local.minute, 25);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
