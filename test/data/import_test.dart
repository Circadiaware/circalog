import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/reset_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/domain/wake_series.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/exchange_fixture.dart';
import '../support/fixtures.dart';
import '../support/temp_database.dart';
import '../support/wake_fixtures.dart';

void main() {
  final owner = inezPerson().id;
  final separate = <PersonId, PersonId?>{owner: null};
  final same = {owner: owner};
  PortableSnapshot snapshot(SqliteStore store) =>
      store.exports.exportSnapshot(ExportScope.person, personId: owner);

  group('household to person', () {
    for (final reverse in [false, true]) {
      for (final competing in [false, true]) {
        test(
          '${reverse ? 'mapped recipient' : 'original sender'} retires a prompt ${competing ? 'against an answer' : 'without an answer'}',
          () async {
            final path = await tempDatabasePath();
            addTearDown(() => removeDatabaseFiles(path));
            final first = await diary(path: reverse ? path : null);
            final second = await diary(path: reverse ? null : path);
            await first.createPerson(inezPerson());
            final night = await closedSleep(first, owner, 'household');
            await first.saveQuestion(mood);
            final household = first.exports.exportSnapshot(
              ExportScope.household,
            );
            final local = reverse
                ? (await second.createPerson(leoPerson())).id
                : owner;
            second.imports.stage(household.bytes).importPreview({
              owner: reverse ? local : null,
            }).importApply();
            expect((await second.questions()).single.id, mood.id);
            expect((await second.history(local)).single.id, night.id);

            final sender = reverse ? second : first;
            final receiver = reverse ? first : second;
            await sender.deleteQuestion(mood.id);
            if (competing) {
              await receiver.apply(
                AnswerQuestion(
                  operationId: const OperationId('competing'),
                  personId: owner,
                  requestedAt: night.end!.utc,
                  eventId: night.id,
                  questionId: mood.id,
                  value: 'Rested here',
                ),
              );
              expect(
                (await receiver.answersFor(night.id)).single.value,
                'Rested here',
              );
            }
            final file = sender.exports.exportSnapshot(
              ExportScope.person,
              personId: local,
            );
            ImportPreview preview(SqliteStore db) =>
                db.imports.stage(file.bytes).importPreview({local: owner});
            final review = preview(receiver);
            expect(review.counts.updatedDefinitions, competing ? 0 : 1);
            expect(review.counts.conflicts, competing ? 1 : 0);
            expect(review.stage.warnings.join(), contains('Mood?'));
            if (competing) {
              expect(review.differences.single.local, contains('Rested here'));
              expect(review.differences.single.incoming, 'deleted');
            }
            review.importApply();
            await receiver.close();
            final reopened = await diary(path: path);
            expect(
              await reopened.questions(),
              competing ? hasLength(1) : isEmpty,
            );
            if (competing) {
              expect(
                (await reopened.answersFor(night.id)).single.value,
                'Rested here',
              );
              expect(
                reopened.imports.conflicts.single,
                review.differences.single,
              );
            }
            final recovery = reopened.imports.recovery!;
            expect(recovery.counts['questions'], 1);
            final replay = preview(reopened);
            expect(replay.counts.hasChanges, isFalse);
            replay.importApply();
            expect(reopened.imports.recovery!.bytes, recovery.bytes);
          },
        );
      }
    }

    test('only populated diaries inherit active prompts, never unrelated retired history', () async {
      final db = await diary();
      await startNight(db);
      final other = await db.createPerson(leoPerson());
      await closedSleep(db, other.id, 'other');
      final empty = await db.createPerson(
        const Person(id: PersonId('empty'), displayName: 'Empty'),
      );
      const private = Question(
        id: QuestionId('private-id'),
        prompt: 'PrivateMarker',
        kind: QuestionKind.text,
        askTiming: AskTiming.onEdit,
      );
      await db.saveQuestion(private);
      db.exports.exportSnapshot(ExportScope.person, personId: other.id);
      await db.deleteQuestion(private.id);
      await db.saveQuestion(mood);
      db.exports.exportSnapshot(ExportScope.household);
      await db.deleteQuestion(mood.id);
      await closedSleep(db, empty.id, 'later');
      String labels(PersonId id) => latin1.decode(
        db.exports.exportSnapshot(ExportScope.person, personId: id).bytes,
      );
      final first = labels(owner);
      expect(first, contains('Mood?'));
      expect(first, isNot(contains('PrivateMarker')));
      expect(first, isNot(contains(other.id.value)));
      expect(labels(other.id), contains('Mood?'));
      expect(labels(other.id), contains('PrivateMarker'));
      expect(labels(empty.id), isNot(contains('Mood?')));
      final reset = db.reset.review(ResetPersonOnDevice(other.id));
      expect(reset.historical.join(), contains('Mood?'));
      expect(reset.historical.join(), isNot(contains('PrivateMarker')));
      expect(() => reset.confirm(), throwsA(isA<ReviewRequired>()));
      reset.confirm(approveHistory: true);
      expect(labels(owner), contains('Mood?'));
    });

    test(
      'preview, definitions and internal recovery do not share a protocol',
      () async {
        final db = await diary();
        await startNight(db);
        final other = await db.createPerson(leoPerson());
        await db.saveQuestion(mood);
        db.exports.exportSnapshot(ExportScope.household, preview: true);
        db.exports.exportSnapshot(ExportScope.definitions);
        final extra = await diary();
        await extra.ensureTag('Trigger recovery');
        db.imports
            .stage(extra.exports.exportSnapshot(ExportScope.definitions).bytes)
            .importPreview({})
            .importApply();
        final original = db.imports.recovery!;
        db.reset.review(ResetPersonOnDevice(other.id)).confirm();
        for (final copy in [original, db.imports.recovery!]) {
          final restored = await diary();
          restored.imports.stage(copy.bytes).importPreview({
            owner: null,
            if (copy == original) other.id: null,
          }).importApply();
          expect((await restored.questions()).single.id, mood.id);
          await restored.deleteQuestion(mood.id);
          expect(
            latin1.decode(snapshot(restored).bytes),
            isNot(contains('Mood?')),
          );
        }
        await db.deleteQuestion(mood.id);
        expect(latin1.decode(snapshot(db).bytes), isNot(contains('Mood?')));
      },
    );
  });

  group('unanswered shared question', () {
    late SqliteStore first, second;
    late EventRecord baseline;
    late String path;
    setUp(() async {
      path = await tempDatabasePath();
      addTearDown(() => removeDatabaseFiles(path));
      first = await diary(path: path);
      second = await diary();
      await first.createPerson(inezPerson());
      baseline = await closedSleep(first, owner, 'baseline');
      await first.saveQuestion(mood);
      second.imports
          .stage(snapshot(first).bytes)
          .importPreview(separate)
          .importApply();
      await first.deleteQuestion(mood.id);
    });

    Future<EventRecord> answer(EventRecord event) async => (await second.apply(
      AnswerQuestion(
        operationId: const OperationId('answer-away'),
        personId: owner,
        requestedAt: event.end!.utc,
        eventId: event.id,
        questionId: mood.id,
        value: 'Rested away',
      ),
    ) as Committed).event;

    void replay(SqliteStore db, PortableSnapshot input) {
      final before = db.imports.recovery!.bytes;
      final next = db.imports.stage(input.bytes).importPreview(same);
      expect(next.counts.hasChanges, isFalse);
      next.importApply();
      expect(db.imports.recovery!.bytes, before);
    }

    for (final fresh in [true, false]) {
      test(
        'answer on a ${fresh ? 'new' : 'successor'} sleep stays reviewable after correction and return',
        () async {
          final event = fresh
              ? await closedSleep(second, owner, 'away', hour: 8)
              : baseline;
          final tagged = (await second.apply(
            SetEventTags(
              operationId: const OperationId('tag-away'),
              personId: owner,
              requestedAt: event.end!.utc,
              eventId: event.id,
              expectedRevision: event.revisionId,
              tagNames: const ['Away'],
            ),
          ) as Committed).event;
          final earlier = await annotate(second, tagged, 'Earlier note');
          final answered = await answer(earlier);
          final other = await closedSleep(second, owner, 'unrelated', hour: 14);
          final input = snapshot(second);
          final original = input.read(
            (db) => db.select('SELECT * FROM question_answers').single,
          );
          final review = first.imports.stage(input.bytes).importPreview(same);
          expect(review.counts.newEvents, fresh ? 2 : 1);
          expect(review.counts.updatedEvents, fresh ? 0 : 1);
          expect(review.counts.conflicts, 1);
          final conflict = review.differences.single;
          expect(conflict.title, contains('Mood?'));
          expect(conflict.local, 'deleted');
          expect(conflict.incoming.split('\n').first, contains('Rested away'));
          expect(await first.history(owner), hasLength(1));
          expect(first.imports.hasRecovery, isFalse);
          review.importApply();
          await first.close();
          final db = await diary(path: path);
          expect(await db.questions(), isEmpty);
          expect(await db.answersFor(event.id), isEmpty);
          expect((await db.detailsFor(answered)).tags.single.name, 'Away');
          expect(db.imports.conflicts.single, conflict);
          expect((await db.eventById(event.id))!.toJson(), answered.toJson());
          expect((await db.eventById(other.id))!.toJson(), other.toJson());
          expect(db.imports.recovery!.counts['events'], 1);
          replay(db, input);
          final corrected = await annotate(db, answered, 'Corrected here');
          expect(db.imports.conflicts.single.incoming, contains('Rested away'));
          final check = sqlite3.open(path, mode: OpenMode.readOnly);
          try {
            expect(check.select('PRAGMA foreign_key_check'), isEmpty);
            expect(check.select('SELECT * FROM question_answers'), isEmpty);
          } finally {
            check.close();
          }
          replay(db, input);
          final forwarded = snapshot(db);
          forwarded.read((raw) {
            for (final revision in [answered, corrected]) {
              final row = raw.select(
                'SELECT * FROM event_revisions WHERE revision_id=?',
                [revision.revisionId.value],
              ).single;
              expect(
                row['parent_revision_id'],
                revision.parentRevisionId!.value,
              );
              expect(
                jsonDecode(row['details_json'] as String)['question_answers'],
                [original],
              );
            }
            expect(
              raw.select(
                'SELECT * FROM definition_revisions WHERE snapshot_json IS NULL',
              ),
              hasLength(1),
            );
          });
          final back = second.imports
              .stage(forwarded.bytes)
              .importPreview(same);
          expect(back.counts.updatedEvents, 1);
          expect(back.differences.single.local, contains('Rested away'));
          expect(back.differences.single.incoming, 'deleted');
          back.importApply();
          expect((await second.eventById(event.id))!.note, 'Corrected here');
          expect(
            (await second.answersFor(event.id)).single.value,
            'Rested away',
          );
          replay(second, forwarded);
          replay(db, snapshot(second));
          final third = await diary();
          third.imports
              .stage(forwarded.bytes)
              .importPreview(separate)
              .importApply();
          expect(await third.questions(), isEmpty);
          expect(third.imports.conflicts, db.imports.conflicts);
          expect((await third.history(owner)), hasLength(fresh ? 3 : 2));
          replay(third, forwarded);
        },
      );
    }

    for (final competing in [false, true]) {
      test(
        'retirement travels first ${competing ? 'against an answer' : 'without an answer'}',
        () async {
          if (competing) await answer(baseline);
          final file = snapshot(first);
          final review = second.imports.stage(file.bytes).importPreview(same);
          expect(review.stage.warnings.join(), contains('Mood?'));
          expect(review.counts.updatedDefinitions, competing ? 0 : 1);
          expect(review.counts.conflicts, competing ? 1 : 0);
          if (competing) {
            expect(review.differences.single.local, contains('Rested away'));
            expect(review.differences.single.incoming, 'deleted');
          }
          review.importApply();
          expect(await second.questions(), competing ? hasLength(1) : isEmpty);
          replay(second, file);
          final back = snapshot(second);
          final returned = first.imports.stage(back.bytes).importPreview(same);
          expect(returned.counts.hasChanges, competing);
          returned.importApply();
          expect(await first.questions(), isEmpty);
          if (competing) {
            expect(
              first.imports.conflicts.single.incoming,
              contains('Rested away'),
            );
            replay(first, back);
          }
          replay(second, snapshot(first));
        },
      );
    }

    test('scoped retirement survives mixed recovery without another participant’s private question', () async {
      final other = await first.createPerson(leoPerson());
      await closedSleep(first, other.id, 'private');
      const private = Question(
        id: QuestionId('private-id'),
        prompt: 'PrivateMarker',
        kind: QuestionKind.text,
        askTiming: AskTiming.onEdit,
      );
      await first.saveQuestion(private);
      first.exports.exportSnapshot(ExportScope.person, personId: other.id);
      await first.deleteQuestion(private.id);
      final extra = await diary();
      await extra.ensureTag('Trigger recovery');
      first.imports
          .stage(extra.exports.exportSnapshot(ExportScope.definitions).bytes)
          .importPreview({})
          .importApply();
      final before = snapshot(first);
      final reset = first.reset.review(ResetPersonOnDevice(other.id));
      expect(reset.historical.join(), contains('Mood?'));
      expect(reset.historical.join(), isNot(contains('PrivateMarker')));
      expect(() => reset.confirm(), throwsA(isA<ReviewRequired>()));
      reset.confirm(approveHistory: true);
      for (final file in [
        before,
        snapshot(first),
        first.imports.recovery!,
        first.exports.exportSnapshot(ExportScope.household),
      ]) {
        final text = latin1.decode(file.bytes);
        expect(text, contains('Mood?'));
        for (final marker in ['PrivateMarker', 'private-id', other.id.value]) {
          expect(text, isNot(contains(marker)));
        }
      }
      second.imports
          .stage(first.imports.recovery!.bytes)
          .importPreview(same)
          .importApply();
      expect(await second.questions(), isEmpty);
    });

    test('a v11 person file proves the earlier protocol without inventing other recipients', () async {
      final old = snapshot(second);
      final path11 = File('$path.v11')..writeAsBytesSync(old.bytes);
      final raw = sqlite3.open(path11.path);
      raw.execute('''
        DROP INDEX revision_second_parent;
        ALTER TABLE event_revisions DROP COLUMN second_parent_id;
        ALTER TABLE definition_revisions DROP COLUMN second_parent_id;
        DROP TABLE shared_questions;
        DROP TABLE held_answers;
        PRAGMA user_version=11;
      ''');
      raw.execute('UPDATE manifest SET counts=?', [
        jsonEncode(
          {...old.counts}
            ..remove('shared_questions')
            ..remove('held_answers'),
        ),
      ]);
      raw.close();
      final recipient = await diary();
      final plan = recipient.imports
          .stage(path11.readAsBytesSync())
          .importPreview(separate);
      plan.importApply();
      await recipient.deleteQuestion(mood.id);
      final retired = snapshot(recipient);
      final change = second.imports.stage(retired.bytes).importPreview(same);
      expect(change.counts.updatedDefinitions, 1);
      change.importApply();
      expect(await second.questions(), isEmpty);
      replay(second, retired);
    });

    test('a held answer is verified, isolated and removed with its owner from both copies', () async {
      await answer(baseline);
      first.imports
          .stage(snapshot(second).bytes)
          .importPreview(same)
          .importApply();
      final input = snapshot(first);
      for (final change in [
        "UPDATE held_answers SET value='tampered'",
        "UPDATE held_answers SET prompt_revision_id=(SELECT revision_id FROM definition_revisions WHERE snapshot_json IS NULL)",
        "UPDATE shared_questions SET revision_id=(SELECT revision_id FROM definition_revisions WHERE family='event_types' LIMIT 1)",
      ]) {
        final file = File('$path.invalid')..writeAsBytesSync(input.bytes);
        sqlite3.open(file.path)
          ..execute(change)
          ..close();
        expect(
          () => PortableSnapshot.verify(file.readAsBytesSync()),
          throwsFormatException,
          reason: change,
        );
      }
      final other = await first.createPerson(leoPerson());
      await closedSleep(first, other.id, 'retained');
      final extra = await diary();
      await extra.ensureTag('Trigger recovery');
      first.imports
          .stage(extra.exports.exportSnapshot(ExportScope.definitions).bytes)
          .importPreview({})
          .importApply();
      final onlyOther = first.exports.exportSnapshot(
        ExportScope.person,
        personId: other.id,
      );
      first.reset.review(ResetPersonOnDevice(owner)).confirm();
      for (final file in [
        onlyOther,
        first.imports.recovery!,
        first.exports.exportSnapshot(ExportScope.household),
      ]) {
        expect(file.counts['events'], 1);
        for (final marker in [
          owner.value,
          'Rested away',
          'Mood?',
          baseline.id.value,
        ]) {
          expect(latin1.decode(file.bytes), isNot(contains(marker)));
        }
      }
    });
  });

  test('question deletion and divergent answer stay reviewable on both installations', () async {
    final deleting = await diary();
    final initial = await richNight(deleting);
    final base = snapshot(deleting);
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final editing = await SqliteStore.open(path);
    addTearDown(editing.close);
    editing.imports.stage(base.bytes).importPreview(separate).importApply();
    final edited = (await editing.apply(
      AnswerQuestion(
        operationId: const OperationId('reanswer'),
        personId: owner,
        requestedAt: morning.utc.add(const Duration(seconds: 1)),
        eventId: initial.id,
        questionId: mood.id,
        value: 'Local answer',
      ),
    ) as Committed).event;
    await deleting.deleteQuestion(mood.id);
    final removed = (await deleting.history(owner)).single;
    final extra = await closedSleep(deleting, owner, 'extra-sleep');
    final file = snapshot(deleting);
    final tombstone = file.read(
      (raw) => raw
          .select(
            "SELECT revision_id FROM definition_revisions WHERE family='questions' AND snapshot_json IS NULL",
          )
          .single['revision_id'],
    );
    expect(
      deleting.imports.stage(base.bytes).importPreview(same).counts.hasChanges,
      isFalse,
    );
    final review = editing.imports.stage(file.bytes).importPreview(same);
    expect(review.counts.newEvents, 1);
    expect(review.counts.updatedEvents, 0);
    expect(review.counts.updatedDefinitions, 0);
    expect(review.counts.conflicts, 2);
    expect(review.differences, hasLength(2));
    final entry = review.differences.singleWhere(
      (d) => d.title.contains('Inez'),
    );
    expect(
      entry.local.split('\n').take(2).join(),
      contains('Mood? → Local answer'),
    );
    expect(entry.incoming.split('\n').take(2).join(), contains('No answers'));
    expect(entry.local, contains('Local answer'));
    expect(entry.incoming, contains(removed.revisionId.value));
    final question = review.differences.singleWhere(
      (d) => d.incoming == 'deleted',
    );
    expect(question.title, contains('Mood?'));
    expect(question.local, contains('Mood?'));
    expect(editing.imports.conflicts, isEmpty);
    review.importApply();
    await editing.close();
    final reopened = await diary(path: path);
    expect(reopened.imports.conflicts, unorderedEquals(review.differences));
    expect(
      (await reopened.answersFor(initial.id)).single.value,
      'Local answer',
    );
    expect(
      (await reopened.history(owner)).map((e) => e.id),
      unorderedEquals([extra.id, initial.id]),
    );
    final saved = reopened.imports.recovery!.bytes;
    final replay = reopened.imports.stage(file.bytes).importPreview(same);
    expect(replay.counts.hasChanges, isFalse);
    replay.importApply();
    expect(reopened.imports.recovery!.bytes, saved);
    final back = deleting.imports
        .stage(snapshot(reopened).bytes)
        .importPreview(same);
    expect(back.counts.conflicts, 2);
    expect(
      back.differences.any(
        (d) => d.local == 'deleted' && d.incoming.contains('Mood?'),
      ),
      isTrue,
    );
    expect(
      back.differences.any((d) => d.incoming.contains('Local answer')),
      isTrue,
    );
    back.importApply();
    expect(await deleting.questions(), isEmpty);
    expect(await deleting.answersFor(initial.id), isEmpty);
    for (final (db, peer) in [(reopened, deleting), (deleting, reopened)]) {
      final forwarded = snapshot(db);
      forwarded.read((raw) {
        expect(
          raw.select(
            'SELECT * FROM definition_revisions WHERE revision_id=? AND snapshot_json IS NULL',
            [tombstone],
          ),
          hasLength(1),
        );
        final versions = raw.select(
          'SELECT * FROM event_revisions WHERE parent_revision_id=?',
          [initial.revisionId.value],
        );
        expect(
          versions.map((r) => r['revision_id']),
          unorderedEquals([removed.revisionId.value, edited.revisionId.value]),
        );
        expect(
          versions.singleWhere(
            (r) => r['revision_id'] == edited.revisionId.value,
          )['details_json'],
          contains('Local answer'),
        );
      });
      expect(
        peer.imports
            .stage(forwarded.bytes)
            .importPreview(same)
            .counts
            .hasChanges,
        isFalse,
      );
      final third = await diary();
      third.imports
          .stage(forwarded.bytes)
          .importPreview(separate)
          .importApply();
      expect(third.imports.conflicts, unorderedEquals(db.imports.conflicts));
    }
  });

  test('uncontested question deletion advances the entry and removes its old answer once', () async {
    final source = await diary();
    final night = await richNight(source);
    final target = await diary();
    target.imports
        .stage(snapshot(source).bytes)
        .importPreview(separate)
        .importApply();
    await source.deleteQuestion(mood.id);
    final file = snapshot(source);
    final plan = target.imports.stage(file.bytes).importPreview(same);
    expect(plan.counts.updatedEvents, 1);
    expect(plan.counts.updatedDefinitions, 1);
    expect(plan.counts.conflicts, 0);
    plan.importApply();
    expect(await target.questions(), isEmpty);
    expect(await target.answersFor(night.id), isEmpty);
    expect(
      target.imports.stage(file.bytes).importPreview(same).counts.hasChanges,
      isFalse,
    );
  });

  test(
    'independent links converge without dropping receipts or another sleep',
    () async {
      final first = await diary();
      await first.createPerson(inezPerson());
      final a = await closedSleep(first, owner, 'early');
      final b = await closedSleep(first, owner, 'late', hour: 6);
      final second = await diary();
      second.imports
          .stage(snapshot(first).bytes)
          .importPreview(separate)
          .importApply();
      LinkSessions link(String id, int minute) => LinkSessions(
        operationId: OperationId(id),
        personId: owner,
        requestedAt: b.end!.utc.add(Duration(minutes: minute)),
        earlierId: a.id,
        laterId: b.id,
        expectedEarlierRevision: a.revisionId,
        expectedLaterRevision: b.revisionId,
      );
      final one = link('link-one', 1), two = link('link-two', 5);
      expect(await first.apply(one), isA<Committed>());
      expect(await second.apply(two), isA<Committed>());
      final firstId = (await first.sessionLinksFor(a.id)).single.id;
      final secondId = (await second.sessionLinksFor(a.id)).single.id;
      expect(firstId, isNot(secondId));
      final unrelated = await closedSleep(first, owner, 'next-day', hour: 27);
      final file = snapshot(first);
      final preview = second.imports.stage(file.bytes).importPreview(same);
      expect(preview.counts.newLinks, 0);
      expect(preview.counts.newEvents, 1);
      expect(preview.counts.newOperations, 2);
      expect(preview.counts.conflicts, 0);
      preview.importApply();
      final back = first.imports
          .stage(snapshot(second).bytes)
          .importPreview(same);
      expect(back.counts.newOperations, 1);
      expect(back.counts.newLinks, 0);
      back.importApply();
      for (final (db, peer, id) in [
        (first, second, firstId),
        (second, first, secondId),
      ]) {
        final history = await db.history(owner);
        expect(
          history.map((e) => e.id),
          unorderedEquals([a.id, b.id, unrelated.id]),
        );
        final links = await db.sessionLinksFor(a.id);
        expect(links.single.id, id);
        expect(await db.sessionLinksFor(unrelated.id), isEmpty);
        final daily = dailySeries(
          person: owner,
          events: history,
          links: links,
          zone: wakeZone(),
        );
        final wake = daily.samples.first;
        expect(wake.kind, WakeKind.linked);
        expect(wake.wake, b.end);
        expect(wake.linkedEventIds, [a.id, b.id]);
        expect(wake.clear, isTrue);
        final exported = snapshot(db);
        exported.read((raw) {
          final receipts = raw.select(
            "SELECT * FROM operations WHERE kind='session-link'",
          );
          expect(receipts, hasLength(2));
          for (final op in [one, two]) {
            final row = receipts.singleWhere(
              (r) => r['operation_id'] == op.operationId.value,
            );
            expect(row['event_id'], a.id.value);
            expect(row['requested_at_utc'], op.requestedAt.toIso8601String());
          }
        });
        for (final op in [one, two]) {
          expect((await db.apply(op) as AlreadyApplied).event.id, a.id);
        }
        final replay = peer.imports.stage(exported.bytes).importPreview(same);
        expect(replay.counts.hasChanges, isFalse);
        replay.importApply();
      }
      expect(
        second.imports.stage(file.bytes).importPreview(same).counts.hasChanges,
        isFalse,
      );
      // Sharing just one endpoint is not identity.
      expect(
        await first.apply(
          LinkSessions(
            operationId: const OperationId('different-link'),
            personId: owner,
            requestedAt: unrelated.end!.utc,
            earlierId: b.id,
            laterId: unrelated.id,
            expectedEarlierRevision: b.revisionId,
            expectedLaterRevision: unrelated.revisionId,
          ),
        ),
        isA<Committed>(),
      );
      final other = first.sessionLinksFor(unrelated.id);
      final distinct = second.imports
          .stage(snapshot(first).bytes)
          .importPreview(same);
      expect(distinct.counts.newLinks, 1);
      distinct.importApply();
      expect(
        (await second.sessionLinksFor(unrelated.id)).single.id,
        (await other).single.id,
      );
      expect(await second.sessionLinksFor(b.id), hasLength(2));
    },
  );

  test('explicit same-name separation, immutable review, recovery, then replay after reopening', () async {
    final source = await diary();
    final night = await richNight(source);
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final db = await SqliteStore.open(path);
    await db.ensureDefaultTypes();
    final local = await db.createPerson(
      const Person(id: PersonId('local'), displayName: 'Inez'),
    );
    await db.ensureTag('Rest');
    final bytes = Uint8List.fromList(snapshot(source).bytes);
    final stage = db.imports.stage(bytes);
    expect(stage.owners.single.id, owner);
    expect(() => stage.importPreview({}), throwsA(isA<ReviewRequired>()));
    final choices = {...separate};
    final review = stage.importPreview(choices);
    expect(review.counts.newEvents, 1);
    expect(review.counts.newOwners, 1);
    expect(review.counts.newDefinitions, 2);
    expect(review.counts.conflicts, 0);
    expect(review.counts.newObservations, 1);
    expect(await db.countPersons(), 1);
    expect(db.imports.recovery, isNull);
    choices[owner] = local.id;
    bytes.fillRange(0, bytes.length, 0);
    review.importApply();
    expect(() => review.importApply(), throwsA(isA<ReviewRequired>()));
    await db.close();
    final target = await diary(path: path);
    expect(await target.countPersons(), 2);
    expect(await target.history(local.id), isEmpty);
    final saved = (await target.history(owner)).single;
    expect(saved.toJson(), night.toJson());
    expect((await target.detailsFor(saved)).answerFor(mood.id), 'Calm');
    expect((await target.observationsFor(owner)).single.reading.lux, 0);
    final copy = target.imports.recovery!;
    expect(copy.counts['persons'], 1);
    expect(copy.counts['events'], 0);
    final restored = await diary();
    restored.imports.stage(copy.bytes).importPreview({
      local.id: null,
    }).importApply();
    expect((await restored.people()).single.id, local.id);
    final replay = target.imports
        .stage(snapshot(source).bytes)
        .importPreview(same);
    expect(replay.counts.hasChanges, isFalse);
    replay.importApply();
    expect(target.imports.recovery!.bytes, copy.bytes);
    expect(await target.history(owner), hasLength(1));
    expect(snapshot(target).counts, snapshot(source).counts);
  });

  test('mapped identity follows versions, observations and details; cannot silently change owner', () async {
    final src = await diary();
    var event = await richNight(src);
    final dst = await diary();
    final leo = await dst.createPerson(leoPerson());
    final choice = {owner: leo.id};
    dst.imports.stage(snapshot(src).bytes).importPreview(choice).importApply();
    final mapped = dst.exports.exportSnapshot(
      ExportScope.person,
      personId: leo.id,
    );
    expect(mapped.counts['event_revisions'], 7);
    expect((await dst.history(leo.id)).single.id, event.id);
    expect((await dst.observationsFor(leo.id)).single.personId, leo.id);
    event = await annotate(src, event, 'Corrected');
    final stage = dst.imports.stage(snapshot(src).bytes);
    expect(() => stage.importPreview(separate), throwsA(isA<ReviewRequired>()));
    final preview = stage.importPreview(choice);
    expect(preview.counts.updatedEvents, 1);
    preview.importApply();
    expect((await dst.history(leo.id)).single.revisionId, event.revisionId);
    expect(await dst.countPersons(), 1);
  });

  test('abort before commit, retry, cancellation and intervening edits never leak partial changes', () async {
    final source = await diary();
    await richNight(source);
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final dst = await SqliteStore.open(path);
    await dst.ensureDefaultTypes();
    final file = snapshot(source);
    ImportPreview review() =>
        dst.imports.stage(file.bytes).importPreview(separate);
    final abandoned = review()..cancel();
    expect(() => abandoned.importApply(), throwsA(isA<ReviewRequired>()));
    final stale = review();
    await dst.createPerson(leoPerson());
    expect(() => stale.importApply(), throwsA(isA<ReviewRequired>()));
    final other = await SqliteStore.open(path);
    final concurrent = review();
    await other.ensureTag('Local');
    await other.close();
    expect(() => concurrent.importApply(), throwsA(isA<ReviewRequired>()));
    expect(
      () => review().importApply(
        beforeCommit: () => throw StateError('interrupted'),
      ),
      throwsStateError,
    );
    await dst.close();
    final reopened = await diary(path: path);
    expect(await reopened.countPersons(), 1);
    expect(await reopened.questions(), isEmpty);
    expect(await reopened.history(owner), isEmpty);
    expect(reopened.imports.recovery, isNull);
    reopened.imports.stage(file.bytes).importPreview(separate).importApply();
    expect(await reopened.history(owner), hasLength(1));
  });

  test('ancestor import cannot revive a tombstone; divergent edits survive as versions, never clock winners', () async {
    final src = await diary();
    final night = await richNight(src);
    final base = snapshot(src);
    final dst = await diary();
    dst.imports.stage(base.bytes).importPreview(separate).importApply();
    await dst.apply(
      DeleteEvent(
        operationId: const OperationId('delete'),
        personId: owner,
        requestedAt: bedtime.utc,
        eventId: night.id,
        expectedRevision: night.revisionId,
      ),
    );
    final old = dst.imports.stage(base.bytes).importPreview(same);
    expect(old.counts.hasChanges, isFalse);
    old.importApply();
    expect(await dst.history(owner), isEmpty);
    await annotate(src, night, 'Later edit');
    final incoming = snapshot(src);
    final review = dst.imports.stage(incoming.bytes).importPreview(same);
    expect(review.counts.conflicts, 1);
    expect(review.counts.updatedEvents, 0);
    review.importApply();
    expect(
      (await dst.history(owner, includeDeleted: true)).single.isDeleted,
      isTrue,
    );
    expect(dst.imports.conflicts.single.local, contains('deleted'));
    expect(dst.imports.conflicts.single.incoming, contains('Later edit'));
    expect(snapshot(dst).counts['event_revisions'], 9);
    expect(
      dst.imports.stage(incoming.bytes).importPreview(same).counts.hasChanges,
      isFalse,
    );
    final third = await diary();
    third.imports
        .stage(snapshot(dst).bytes)
        .importPreview(separate)
        .importApply();
    expect(third.imports.conflicts.single.incoming, contains('Later edit'));
  });

  test(
    'a remote restore stays reviewable while a local deletion remains in force',
    () async {
      final src = await diary();
      final night = await startNight(src);
      final deleted = (await src.apply(
        DeleteEvent(
          operationId: const OperationId('delete'),
          personId: owner,
          requestedAt: morning.utc,
          eventId: night.id,
          expectedRevision: night.revisionId,
        ),
      ) as Committed).event;
      final dst = await diary();
      dst.imports
          .stage(snapshot(src).bytes)
          .importPreview(separate)
          .importApply();
      await src.apply(
        RestoreEvent(
          operationId: const OperationId('restore'),
          personId: owner,
          requestedAt: morning.utc,
          eventId: night.id,
          expectedRevision: deleted.revisionId,
        ),
      );
      final preview = dst.imports
          .stage(snapshot(src).bytes)
          .importPreview(same);
      expect(preview.counts.conflicts, 1);
      preview.importApply();
      expect(await dst.history(owner), isEmpty);
      expect(dst.imports.conflicts.single.local, contains('deleted'));
    },
  );

  test('two sessions and their gap stay distinct and replay once', () async {
    final src = await diary();
    await src.createPerson(inezPerson());
    final a = (await src.apply(
      CreateEvent(
        operationId: const OperationId('night'),
        personId: owner,
        requestedAt: morning.utc,
        typeId: sleepType().id,
        start: bedtime,
        end: morning,
      ),
    ) as Committed).event;
    final b = (await src.apply(
      CreateEvent(
        operationId: const OperationId('nap'),
        personId: owner,
        requestedAt: morning.utc,
        typeId: sleepType().id,
        start: atUtc(2026, 10, 25, 11, 0, 60),
        end: atUtc(2026, 10, 25, 12, 0, 60),
      ),
    ) as Committed).event;
    await src.apply(
      LinkSessions(
        operationId: const OperationId('link'),
        personId: owner,
        requestedAt: morning.utc,
        earlierId: a.id,
        laterId: b.id,
        expectedEarlierRevision: a.revisionId,
        expectedLaterRevision: b.revisionId,
      ),
    );
    final dst = await diary();
    final file = snapshot(src);
    final preview = dst.imports.stage(file.bytes).importPreview(separate);
    expect(preview.counts.newLinks, 1);
    preview.importApply();
    expect(
      dst.imports.stage(file.bytes).importPreview(same).counts.hasChanges,
      isFalse,
    );
    expect(snapshot(dst).counts['event_session_links'], 1);
    expect(await dst.history(owner), hasLength(2));
  });

  test('mapping every owner does not approve rewriting a shared type for two local diaries', () async {
    final src = await diary();
    final dst = await diary();
    await startNight(src);
    final second = await src.createPerson(leoPerson());
    await src.apply(
      StartEvent(
        operationId: const OperationId('second-night'),
        personId: second.id,
        requestedAt: bedtime.utc,
        typeId: sleepType().id,
        start: bedtime,
      ),
    );
    PortableSnapshot all() => src.exports.exportSnapshot(ExportScope.household);
    dst.imports.stage(all().bytes).importPreview({
      owner: null,
      second.id: null,
    }).importApply();
    final sleep = (await src.types()).firstWhere(
      (type) => type.id == sleepType().id,
    );
    await src.updateEventType(sleep.copyWith(name: 'Changed elsewhere'));
    final shared = all();
    final review = dst.imports.stage(shared.bytes).importPreview({
      owner: owner,
      second.id: second.id,
    });
    expect(review.counts.updatedDefinitions, 0);
    expect(review.counts.conflicts, 1);
    review.importApply();
    expect((await dst.types()).map((type) => type.name), contains('Sleep'));
    expect(
      dst.imports.conflicts.single.incoming,
      contains('Changed elsewhere'),
    );
  });

  test('an open interval cannot be silently imported as an instant under a conflicting local type', () async {
    final src = await diary();
    await startNight(src);
    final dst = await diary();
    final sleep = (await dst.types()).firstWhere(
      (type) => type.id == sleepType().id,
    );
    await dst.updateEventType(sleep.copyWith(kind: EventTypeKind.instant));
    final file = snapshot(src);
    final review = dst.imports.stage(file.bytes);
    expect(
      () => review.importPreview(separate),
      throwsA(isA<ReviewRequired>()),
    );
    expect(await dst.countPersons(), 0);
    expect(dst.imports.recovery, isNull);
    expect(
      (await dst.types()).firstWhere((t) => t.id == sleep.id).isInterval,
      isFalse,
    );
    expect(file.counts['events'], 1);
  });

  test('definition successor applied only when it does not change another diary; isolated version survives repeat', () async {
    final src = await diary();
    await startNight(src);
    final dst = await diary();
    final single = await diary();
    final original = snapshot(src);
    for (final db in [dst, single]) {
      db.imports.stage(original.bytes).importPreview(separate).importApply();
    }
    await dst.createPerson(leoPerson());
    final sleep = (await src.types()).firstWhere(
      (type) => type.id == sleepType().id,
    );
    await src.updateEventType(sleep.copyWith(name: 'Custom night'));
    final incoming = snapshot(src);
    final isolated = dst.imports.stage(incoming.bytes).importPreview(same);
    expect(isolated.counts.conflicts, 1);
    expect(isolated.counts.updatedDefinitions, 0);
    isolated.importApply();
    expect((await dst.types()).map((t) => t.name), contains('Sleep'));
    expect(dst.imports.conflicts.single.incoming, contains('Custom night'));
    expect(
      dst.imports.stage(incoming.bytes).importPreview(same).counts.hasChanges,
      isFalse,
    );
    final updated = single.imports.stage(incoming.bytes).importPreview(same);
    expect(updated.counts.updatedDefinitions, 1);
    updated.importApply();
    expect((await single.types()).map((t) => t.name), contains('Custom night'));
    expect(snapshot(single).counts, incoming.counts);
  });
}
