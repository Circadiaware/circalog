import 'dart:convert';
import 'dart:io';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/reset_service.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/merge.dart';
import 'package:circalog/domain/operation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/conflict_fixture.dart';
import '../support/exchange_fixture.dart';
import '../support/fixtures.dart';
import '../support/temp_database.dart';

void main() {
  final owner = inezPerson().id;
  test('an unreadable interruption in a competing revision is refused before it can disable comparison', () async {
    final home = await diary(), remote = await diary(), third = await diary();
    await forkFriday(home, remote);
    previewFile(home, personFile(remote)).importApply();
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    File(path).writeAsBytesSync(personFile(home).bytes);
    final raw = sqlite3.open(path);
    raw.execute(
      "UPDATE event_revisions SET details_json=json_set(details_json,'\$.event_interruptions[0].start_utc','not a time') WHERE revision_id=?",
      [home.imports.conflicts.single.incomingId],
    );
    raw.close();
    expect(
      () => third.imports.stage(File(path).readAsBytesSync()),
      throwsFormatException,
    );
    expect(await third.people(), isEmpty);
    expect(third.imports.hasRecovery, isFalse);
  });
  test('a third diary that still holds a prompt conflict can accept retirement without stranding a held answer', () async {
    final home = await diary(), remote = await diary(), third = await diary();
    final event = await fridayNight(home);
    await home.saveQuestion(mood);
    previewFile(remote, personFile(home), first: true).importApply();
    await home.deleteQuestion(mood.id);
    await remote.apply(
      AnswerQuestion(
        operationId: const OperationId('away-answer'),
        personId: owner,
        requestedAt: fixedEnd.utc,
        eventId: event.id,
        questionId: mood.id,
        value: 'Retained',
      ),
    );
    previewFile(home, personFile(remote)).importApply();
    previewFile(third, personFile(home), first: true).importApply();
    expect(third.imports.conflicts, hasLength(1));
    home.imports
        .review(home.imports.conflicts.single)
        .resolve(VersionChoice.local, approveShared: true);
    final file = personFile(home);
    previewFile(third, file).importApply();
    expect(third.imports.conflicts, isEmpty);
    expect(previewFile(third, file).counts.hasChanges, isFalse);
    personFile(third).read((raw) {
      expect(
        raw.select('SELECT value FROM held_answers').single['value'],
        'Retained',
      );
    });
  });
  test('an unresolved draft survives a resolution from elsewhere, then one local choice reconciles all three parents', () async {
    final a = await diary(), b = await diary();
    await forkFriday(a, b);
    final left = personFile(a), right = personFile(b);
    previewFile(a, right).importApply();
    previewFile(b, left).importApply();
    a.imports.review(a.imports.conflicts.single).saveDraft('2026-12-12 00:05');
    b.imports.review(b.imports.conflicts.single).resolve(VersionChoice.local);
    final resolution = personFile(b);
    previewFile(a, resolution).importApply();
    expect((await a.history(owner)).single.start, laptopStart);
    final comparison = a.imports.review(a.imports.conflicts.single);
    expect(comparison.draft, '2026-12-12 00:05');
    expect(comparison.incomingEvent!.start, phoneStart);
    comparison.resolve(VersionChoice.local, start: saturdayStart);
    previewFile(b, personFile(a)).importApply();
    expect(b.imports.conflicts, isEmpty);
    expect((await b.history(owner)).single.start, saturdayStart);
  });
  final graph = RevisionGraph({
    'previous': [],
    'laptop': ['previous'],
    'phone': ['previous'],
    'resolved': ['laptop', 'phone'],
    'later': ['resolved'],
    'unknown': [],
  });
  test('new record, known successor and repeat', () {
    expect(graph.decide(null, 'previous'), MergeDecision.apply);
    expect(graph.decide('previous', 'phone'), MergeDecision.apply);
    expect(graph.decide('phone', 'phone'), MergeDecision.ignore);
    expect(graph.decide('later', 'laptop'), MergeDecision.ignore);
  });
  test('two divergent edits and an edit versus delete require review', () {
    expect(graph.decide('phone', 'laptop'), MergeDecision.conflict);
    expect(
      graph.decide('phone', 'laptop', restoring: true),
      MergeDecision.conflict,
    );
    expect(
      graph.decide('previous', 'laptop', restoring: true),
      MergeDecision.conflict,
    );
  });
  test('both-parent resolution travels through subsequent edits', () {
    for (final side in ['phone', 'laptop']) {
      expect(graph.decide(side, 'resolved'), MergeDecision.resolve);
      expect(graph.decide(side, 'later'), MergeDecision.apply);
    }
    expect(graph.commonAncestor('phone', 'laptop'), 'previous');
  });
  test('unknown ancestry with a misleading clock never wins', () {
    expect(graph.decide('phone', 'unknown'), MergeDecision.conflict);
    expect(graph.commonAncestor('phone', 'unknown'), isNull);
    expect(
      () => RevisionGraph({
        'cycle': ['cycle'],
      }),
      throwsFormatException,
    );
  });
  test('two complete but unrelated roots with a misleading future modification require comparison in the real file route', () async {
    final a = await diary(), b = await diary();
    await a.createPerson(inezPerson());
    final original = await closedSleep(a, owner, 'unknown-root');
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final base = personFile(a);
    previewFile(b, base, first: true).importApply();
    File(path).writeAsBytesSync(base.bytes);
    final raw = sqlite3.open(path);
    const unknown = 'unknown-origin';
    const future = '2099-12-11T22:00:00.000Z';
    final data = original.toJson()
      ..['revisionId'] = unknown
      ..['modifiedAtUtc'] = future
      ..['note'] = 'From a different root';
    raw.execute('UPDATE events SET modified_at_utc=?,revision_id=?,note=?', [
      future,
      unknown,
      data['note'],
    ]);
    raw.execute(
      'UPDATE event_revisions SET created_at_utc=?,revision_id=?,snapshot_json=?',
      [future, unknown, jsonEncode(data)],
    );
    raw.close();
    final incoming = PortableSnapshot.verify(File(path).readAsBytesSync());
    final review = previewFile(b, incoming);
    expect(review.counts.updatedEvents, 0);
    expect(review.counts.conflicts, 1);
    review.importApply();
    final conflict = b.imports.review(b.imports.conflicts.single);
    expect(conflict.previousId, isNull);
    expect(conflict.incomingEvent!.note, 'From a different root');
    expect((await b.history(owner)).single.revisionId, original.revisionId);
    conflict.resolve(VersionChoice.local);
    expect(previewFile(b, incoming).counts.hasChanges, isFalse);
    expect(b.imports.conflicts, isEmpty);
  });
  test('two divergent edits retain both parents in a subsequent scoped file', () async {
    final left = await tempDatabasePath(), right = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(left));
    addTearDown(() => removeDatabaseFiles(right));
    final laptop = await diary(path: left);
    final phone = await diary(path: right);
    final original = await forkFriday(laptop, phone);
    final oldLaptop = personFile(laptop), oldPhone = personFile(phone);
    final review = previewFile(laptop, oldPhone);
    expect(review.counts.conflicts, 1);
    review.importApply();
    previewFile(phone, oldLaptop).importApply();
    expect((await laptop.history(inezPerson().id)).single.start, laptopStart);
    expect(await laptop.disputedEventIds(inezPerson().id), {original.id});
    final pending = laptop.imports.review(laptop.imports.conflicts.single);
    expect(pending.previousEvent!.start, fridayOriginal);
    pending.saveDraft('2026-12-12 00:05');
    expect(
      latin1.decode(personFile(laptop).bytes),
      isNot(contains('2026-12-12 00:05')),
    );
    final before = laptop.imports.recovery!.bytes;
    expect(
      () => pending.resolve(
        VersionChoice.local,
        start: saturdayStart,
        beforeCommit: () => throw StateError('interrupted'),
      ),
      throwsStateError,
    );
    expect(laptop.imports.recovery!.bytes, before);
    expect(laptop.imports.conflicts, hasLength(1));
    final reopened = laptop.imports.review(laptop.imports.conflicts.single);
    expect(reopened.draft, '2026-12-12 00:05');
    reopened.resolve(VersionChoice.local, start: saturdayStart);
    final snapshot = personFile(laptop);
    snapshot.read((db) {
      final resolution = db
          .select(
            'SELECT * FROM event_revisions WHERE second_parent_id IS NOT NULL',
          )
          .single;
      expect(
        {resolution['parent_revision_id'], resolution['second_parent_id']},
        {
          pending.localEvent!.revisionId.value,
          pending.incomingEvent!.revisionId.value,
        },
      );
      expect(
        db.select(
          "SELECT name FROM sqlite_master WHERE name='conflict_drafts'",
        ),
        isEmpty,
      );
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    });
    final merged = (await laptop.history(owner)).single;
    final next = await annotate(laptop, merged, 'After resolution');
    final latest = personFile(laptop);
    previewFile(phone, latest).importApply();
    await laptop.close();
    await phone.close();
    for (final path in [left, right]) {
      final db = await diary(path: path);
      for (final file in [oldPhone, oldLaptop, snapshot, latest]) {
        expect(previewFile(db, file).counts.hasChanges, isFalse);
      }
      expect(db.imports.conflicts, isEmpty);
      expect(await db.disputedEventIds(owner), isEmpty);
      final saved = (await db.history(owner)).single;
      expect(saved.revisionId, next.revisionId);
      expect(saved.start, saturdayStart);
      expect(saved.end, fixedEnd);
      expect((await db.interruptionsFor(original.id)).single.start, gapStart);
      expect((await db.interruptionsFor(original.id)).single.end, gapEnd);
    }
  });
  for (final deletionFirst in [false, true]) {
    test(
      'return a kept edit over the exact deletion (deletion first: $deletionFirst)',
      () async {
        final left = await tempDatabasePath(), right = await tempDatabasePath();
        addTearDown(() => removeDatabaseFiles(left));
        addTearDown(() => removeDatabaseFiles(right));
        final editor = await diary(path: left),
            receiver = await diary(path: right);
        final night = await fridayNight(editor);
        final base = personFile(editor);
        previewFile(receiver, base, first: true).importApply();
        final edit = await annotate(editor, night, 'Keep this correction');
        final deletion = await deleteNight(receiver, night);
        final edited = personFile(editor), deleted = personFile(receiver);
        // Resolve on a copy of the deleting diary to reverse the parent order without changing the receiver.
        final deciding = deletionFirst ? await diary() : editor;
        if (deletionFirst) {
          previewFile(deciding, deleted, first: true).importApply();
        }
        final first = previewFile(deciding, deletionFirst ? edited : deleted);
        expect(first.counts.conflicts, 1);
        first.importApply();
        final comparison = deciding.imports.review(
          deciding.imports.conflicts.single,
        );
        expect(comparison.previousEvent!.revisionId, night.revisionId);
        comparison.resolve(
          deletionFirst ? VersionChoice.incoming : VersionChoice.local,
        );
        final kept = (await deciding.history(owner)).single;
        final decision = personFile(deciding);
        final before = receiver.imports.recovery!.bytes;
        final plan = previewFile(receiver, decision);
        expect((plan.counts.updatedEvents, plan.counts.conflicts), (1, 0));
        expect(plan.restored, {night.id.value});
        expect(plan.differences, isEmpty);
        plan.cancel();
        expect(await receiver.history(owner), isEmpty);
        expect(receiver.imports.recovery!.bytes, before);
        expect(receiver.imports.conflicts, isEmpty);
        previewFile(receiver, decision).importApply();
        if (deletionFirst) previewFile(editor, decision).importApply();
        await editor.close();
        await receiver.close();
        for (final path in [left, right]) {
          final db = await diary(path: path);
          final recovery = db.imports.recovery!.bytes;
          for (final file in [base, edited, deleted, decision]) {
            final repeat = previewFile(db, file);
            expect(repeat.counts.hasChanges, isFalse);
            expect(repeat.restored, isEmpty);
            repeat.importApply();
          }
          expect(db.imports.recovery!.bytes, recovery);
          expect(db.imports.conflicts, isEmpty);
          final entry = (await db.history(owner)).single;
          expect(entry.id, night.id);
          expect(entry.revisionId, kept.revisionId);
          expect(entry.note, 'Keep this correction');
          expect(entry.end, fixedEnd);
          final gap = (await db.interruptionsFor(entry.id)).single;
          expect((gap.start, gap.end), (gapStart, gapEnd));
          personFile(db).read((raw) {
            final row = raw.select(
              'SELECT * FROM event_revisions WHERE revision_id=?',
              [entry.revisionId.value],
            ).single;
            final ids = [edit.revisionId.value, deletion.revisionId.value];
            expect([
              row['parent_revision_id'],
              row['second_parent_id'],
            ], deletionFirst ? ids.reversed : ids);
          });
        }
      },
    );
  }
  test(
    'a later edit carries the decision but cannot undo a new deletion',
    () async {
      final a = await diary(), b = await diary();
      final night = await fridayNight(a);
      previewFile(b, personFile(a), first: true).importApply();
      await annotate(a, night, 'Edited');
      await deleteNight(b, night);
      previewFile(a, personFile(b)).importApply();
      a.imports.review(a.imports.conflicts.single).resolve(VersionChoice.local);
      final kept = (await a.history(owner)).single;
      final decision = personFile(a);
      final next = await annotate(a, kept, 'Later');
      final plan = previewFile(b, personFile(a));
      expect((plan.counts.updatedEvents, plan.counts.conflicts), (1, 0));
      plan.importApply();
      expect((await b.history(owner)).single.revisionId, next.revisionId);
      await deleteNight(b, next);
      expect(previewFile(b, decision).counts.hasChanges, isFalse);
      await annotate(a, next, 'Independent correction');
      final newer = previewFile(b, personFile(a));
      expect((newer.counts.updatedEvents, newer.counts.conflicts), (0, 1));
      newer.importApply();
      expect(await b.history(owner), isEmpty);
      expect(b.imports.conflicts, hasLength(1));
    },
  );
  test('a merge of edits after an unreviewed restore does not approve the deletion', () async {
    final a = await diary(), b = await diary(), c = await diary();
    final night = await fridayNight(a);
    final deleted = await deleteNight(a, night);
    previewFile(b, personFile(a), first: true).importApply();
    final restored = (await a.apply(
      RestoreEvent(
        operationId: const OperationId('restore'),
        personId: owner,
        requestedAt: fixedEnd.utc,
        eventId: night.id,
        expectedRevision: deleted.revisionId,
      ),
    ) as Committed).event;
    previewFile(c, personFile(a), first: true).importApply();
    await annotate(a, restored, 'Left');
    await annotate(c, restored, 'Right');
    previewFile(a, personFile(c)).importApply();
    a.imports.review(a.imports.conflicts.single).resolve(VersionChoice.local);
    final plan = previewFile(b, personFile(a));
    expect((plan.counts.updatedEvents, plan.counts.conflicts), (0, 1));
    plan.importApply();
    expect(await b.history(owner), isEmpty);
    expect(b.imports.conflicts, hasLength(1));
  });
  test(
    'an ordinary undo after keeping a deletion still needs review',
    () async {
      final a = await diary(), b = await diary();
      final night = await fridayNight(a);
      previewFile(b, personFile(a), first: true).importApply();
      await annotate(a, night, 'Edited');
      await deleteNight(b, night);
      previewFile(a, personFile(b)).importApply();
      a.imports
          .review(a.imports.conflicts.single)
          .resolve(VersionChoice.incoming);
      final kept = (await a.history(owner, includeDeleted: true)).single;
      await a.apply(
        RestoreEvent(
          operationId: const OperationId('ordinary-undo'),
          personId: owner,
          requestedAt: fixedEnd.utc,
          eventId: night.id,
          expectedRevision: kept.revisionId,
        ),
      );
      expect(await a.history(owner), hasLength(1));
      final plan = previewFile(b, personFile(a));
      expect((plan.counts.updatedEvents, plan.counts.conflicts), (0, 1));
      plan.importApply();
      expect(await b.history(owner), isEmpty);
      expect(b.imports.conflicts, hasLength(1));
    },
  );
  test('edit versus delete: keep the deletion without resurrection or losing the edited note', () async {
    final a = await diary(), b = await diary();
    final event = await fridayNight(a);
    final base = personFile(a);
    previewFile(b, base, first: true).importApply();
    await annotate(a, event, 'Competing note');
    final edit = personFile(a);
    await deleteNight(b, event);
    previewFile(a, personFile(b)).importApply();
    final conflict = a.imports.review(a.imports.conflicts.single);
    expect(conflict.incomingEvent!.isDeleted, isTrue);
    conflict.resolve(VersionChoice.incoming);
    previewFile(b, personFile(a)).importApply();
    for (final db in [a, b]) {
      expect(await db.history(owner), isEmpty);
      expect(previewFile(db, edit).counts.hasChanges, isFalse);
      expect(previewFile(db, base).counts.hasChanges, isFalse);
      expect(db.imports.conflicts, isEmpty);
      expect(latin1.decode(personFile(db).bytes), contains('Competing note'));
    }
  });
  test('stale comparison refuses an intervening correction and reset removes the draft', () async {
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final a = await diary(path: path), b = await diary();
    await forkFriday(a, b);
    previewFile(a, personFile(b)).importApply();
    final review = a.imports.review(a.imports.conflicts.single);
    review.saveDraft('local draft');
    await annotate(a, (await a.history(owner)).single, 'Keep me');
    expect(
      () => review.resolve(VersionChoice.incoming),
      throwsA(isA<ReviewRequired>()),
    );
    expect((await a.history(owner)).single.note, 'Keep me');
    a.reset.review(ResetPersonOnDevice(owner)).confirm();
    await a.close();
    final raw = sqlite3.open(path);
    try {
      expect(raw.select('SELECT * FROM conflict_drafts'), isEmpty);
      expect(raw.select('PRAGMA integrity_check').single.values.single, 'ok');
    } finally {
      raw.close();
    }
    expect(
      latin1.decode(File(path).readAsBytesSync()),
      isNot(contains('local draft')),
    );
  });
  test('shared definitions need explicit consent; both parents travel and dismiss the competing head', () async {
    final a = await diary(), b = await diary();
    await fridayNight(a);
    previewFile(b, personFile(a), first: true).importApply();
    await a.createPerson(leoPerson());
    await a.updateEventType(sleepType().copyWith(name: 'Local night'));
    await b.updateEventType(sleepType().copyWith(name: 'Other night'));
    final other = personFile(b);
    previewFile(a, other).importApply();
    final review = a.imports.review(a.imports.conflicts.single);
    expect(
      () => review.resolve(VersionChoice.local),
      throwsA(isA<ReviewRequired>()),
    );
    review.resolve(VersionChoice.local, approveShared: true);
    final resolution = personFile(a);
    previewFile(b, resolution).importApply();
    for (final db in [a, b]) {
      expect(db.imports.conflicts, isEmpty);
      expect((await db.eventTypeById(sleepType().id))!.name, 'Local night');
      expect(previewFile(db, other).counts.hasChanges, isFalse);
      expect(previewFile(db, resolution).counts.hasChanges, isFalse);
    }
  });

  for (final choice in VersionChoice.values) {
    test(
      'a held answer survives choosing ${choice.name} for its deleted prompt, forwarding and replay',
      () async {
        final a = await diary(), b = await diary();
        final event = await fridayNight(a);
        await a.saveQuestion(mood);
        previewFile(b, personFile(a), first: true).importApply();
        await a.deleteQuestion(mood.id);
        await b.apply(
          AnswerQuestion(
            operationId: const OperationId('friday-answer'),
            personId: owner,
            requestedAt: fixedEnd.utc,
            eventId: event.id,
            questionId: mood.id,
            value: 'Rested',
          ),
        );
        final old = personFile(b);
        previewFile(a, old).importApply();
        a.imports
            .review(a.imports.conflicts.single)
            .resolve(choice, approveShared: true);
        final file = personFile(a);
        final retired = choice == VersionChoice.local;
        file.read((raw) {
          expect(
            raw
                .select(
                  'SELECT value FROM ${retired ? 'held_answers' : 'question_answers'}',
                )
                .single['value'],
            'Rested',
          );
          expect(
            raw.select(
              "SELECT * FROM definition_revisions WHERE second_parent_id IS NOT NULL",
            ),
            hasLength(1),
          );
        });
        final c = await diary();
        previewFile(c, file, first: true).importApply();
        final returned = previewFile(b, file);
        final deletions = returned.stage.warnings.where(
          (line) => line.contains('Mood?'),
        );
        expect(deletions, retired ? hasLength(1) : isEmpty);
        returned.importApply();
        for (final db in [a, b, c]) {
          expect(db.imports.conflicts, isEmpty);
          expect(await db.questions(), hasLength(retired ? 0 : 1));
          expect(
            (await db.answersFor(event.id)).map((r) => r.value),
            retired ? isEmpty : ['Rested'],
          );
          expect(previewFile(db, old).counts.hasChanges, isFalse);
          expect(previewFile(db, file).counts.hasChanges, isFalse);
          expect(latin1.decode(personFile(db).bytes), contains('Rested'));
        }
      },
    );
  }
  test('an updated fork carries the local draft; resolving it leaves a third independent edit open', () async {
    final a = await diary(), b = await diary(), c = await diary();
    final original = await fridayNight(a);
    for (final db in [b, c]) {
      previewFile(db, personFile(a), first: true).importApply();
    }
    await reviseStart(a, original, laptopStart);
    final phone = await reviseStart(b, original, phoneStart);
    await annotate(c, original, 'Third diary');
    previewFile(a, personFile(b)).importApply();
    a.imports.review(a.imports.conflicts.single).saveDraft('00:05');
    await annotate(b, phone, 'Phone note');
    previewFile(a, personFile(b)).importApply();
    previewFile(a, personFile(c)).importApply();
    final current = a.imports.conflicts;
    expect(current, hasLength(2));
    final phoneReview = a.imports.review(
      current.singleWhere((r) => r.incoming.contains('Phone note')),
    );
    expect(phoneReview.draft, '00:05');
    phoneReview.resolve(VersionChoice.incoming);
    expect((await a.history(owner)).single.note, 'Phone note');
    expect(a.imports.conflicts.single.incoming, contains('Third diary'));
    expect(await a.disputedEventIds(owner), {original.id});
    a.imports.review(a.imports.conflicts.single).resolve(VersionChoice.local);
    final merged = personFile(a);
    for (final db in [b, c]) {
      previewFile(db, merged).importApply();
      expect(db.imports.conflicts, isEmpty);
      expect((await db.history(owner)).single.note, 'Phone note');
    }
  });
  test('version 12 snapshots still apply; a second link cannot cross entries or make a cycle', () async {
    final a = await diary(), b = await diary();
    final event = await fridayNight(a);
    final extra = await closedSleep(a, owner, 'unrelated-entry');
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final fresh = personFile(a);
    for (final other in [extra.revisionId.value, event.revisionId.value]) {
      File(path).writeAsBytesSync(fresh.bytes);
      final raw = sqlite3.open(path);
      raw.execute(
        'UPDATE event_revisions SET second_parent_id=? WHERE revision_id=?',
        [other, event.revisionId.value],
      );
      raw.close();
      expect(
        () => b.imports.stage(File(path).readAsBytesSync()),
        throwsFormatException,
      );
    }
    File(path).writeAsBytesSync(fresh.bytes);
    final raw = sqlite3.open(path);
    raw.execute('''
      DROP INDEX revision_second_parent;
      ALTER TABLE event_revisions DROP COLUMN second_parent_id;
      ALTER TABLE definition_revisions DROP COLUMN second_parent_id;
      PRAGMA user_version=12;
    ''');
    raw.close();
    final old = PortableSnapshot.verify(File(path).readAsBytesSync());
    previewFile(b, old, first: true).importApply();
    expect(previewFile(b, old).counts.hasChanges, isFalse);
    expect(previewFile(b, fresh).counts.hasChanges, isFalse);
  });

  test('reviewing the prompt deletion first does not strand a competing answer or discard its original details', () async {
    final a = await diary(), b = await diary();
    final event = await richNight(a);
    previewFile(b, personFile(a), first: true).importApply();
    await a.deleteQuestion(mood.id);
    await b.apply(
      AnswerQuestion(
        operationId: const OperationId('changed-answer'),
        personId: owner,
        requestedAt: morning.utc,
        eventId: event.id,
        questionId: mood.id,
        value: 'New value',
      ),
    );
    previewFile(a, personFile(b)).importApply();
    final prompt = a.imports.conflicts.singleWhere(
      (r) => r.family == 'questions',
    );
    a.imports.review(prompt).resolve(VersionChoice.local, approveShared: true);
    a.imports
        .review(a.imports.conflicts.single)
        .resolve(VersionChoice.incoming);
    final resolved = personFile(a);
    previewFile(b, resolved).importApply();
    for (final db in [a, b]) {
      expect(db.imports.conflicts, isEmpty);
      expect(await db.questions(), isEmpty);
      expect(await db.answersFor(event.id), isEmpty);
      personFile(db).read((raw) {
        expect(
          raw.select('SELECT value FROM held_answers').single['value'],
          'New value',
        );
        expect(raw.select('SELECT * FROM event_links'), hasLength(1));
        expect(raw.select('SELECT * FROM light_observations'), hasLength(1));
      });
    }
  });
  test('approval for the same shared value does not create an endless sequence of new conflicts', () async {
    final a = await diary(), b = await diary();
    await fridayNight(a);
    previewFile(b, personFile(a), first: true).importApply();
    for (final db in [a, b]) {
      await db.createPerson(leoPerson());
    }
    await a.updateEventType(sleepType().copyWith(name: 'Rest overnight'));
    final incoming = personFile(a);
    previewFile(b, incoming).importApply();
    b.imports
        .review(b.imports.conflicts.single)
        .resolve(VersionChoice.incoming, approveShared: true);
    previewFile(a, personFile(b)).importApply();
    expect(a.imports.conflicts, isEmpty);
    expect(previewFile(b, personFile(a)).counts.hasChanges, isFalse);
  });
}
