import 'dart:typed_data';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/event_type.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/person.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/exchange_fixture.dart';
import '../support/fixtures.dart';
import '../support/temp_database.dart';

void main() {
  final owner = inezPerson().id;
  final separate = <PersonId, PersonId?>{owner: null};
  final same = {owner: owner};
  PortableSnapshot snapshot(SqliteStore store) =>
      store.exports.exportSnapshot(ExportScope.person, personId: owner);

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
