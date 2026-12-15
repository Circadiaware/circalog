import 'dart:convert';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/import_service.dart';
import 'package:circalog/data/reset_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/domain/question.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/exchange_fixture.dart';
import '../../support/fake_light_sensor.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  test('mixed recovery history must be reviewed even if absent from the live protocol', () async {
    final db = await diary();
    final owner = await db.createPerson(inezPerson());
    final leo = await db.createPerson(leoPerson());
    await closedSleep(db, leo.id, 'leo-sleep');
    await db.saveQuestion(mood.copyWith(prompt: 'EarlierInezProtocol'));
    await db.saveQuestion(mood);
    final extra = await diary();
    await extra.ensureTag('Study tag');
    db.imports
        .stage(extra.exports.exportSnapshot(ExportScope.definitions).bytes)
        .importPreview({})
        .importApply();
    await db.deleteQuestion(mood.id);
    final reset = db.reset.review(ResetPersonOnDevice(owner.id));
    expect(reset.historical.join(), contains('EarlierInezProtocol'));
    expect(() => reset.confirm(), throwsA(isA<ReviewRequired>()));
    expect(await db.countPersons(), 2);
    expect(db.imports.recovery!.counts['persons'], 2);
    reset.confirm(approveHistory: true);
    final recovery = db.imports.recovery!;
    expect(recovery.counts['persons'], 1);
    expect(recovery.counts['questions'], 1);
    expect(latin1.decode(recovery.bytes), contains('EarlierInezProtocol'));
    expect(latin1.decode(recovery.bytes), isNot(contains(owner.id.value)));
  });

  for (final route in ['personal backup', 'another reset', 'mixed recovery']) {
    test(
      '$route preserves missing required answers and their timing',
      () async {
        final db = await diary();
        final owner = await db.createPerson(inezPerson());
        final leo = await db.createPerson(leoPerson());
        final night = await closedSleep(db, leo.id, 'leo-sleep');
        final required = mood.copyWith(
          required: true,
          askTiming: AskTiming.afterEnd,
          position: 4,
        );
        await db.saveQuestion(required);
        await db.createEventType(mealType().copyWith(name: 'PrivateMeal'));
        await db.ensureTag('PrivateTag');
        expect(await db.incompleteEventIds(leo.id), contains(night.id));
        final one = db.exports.exportSnapshot(
          ExportScope.person,
          personId: leo.id,
        );
        final extra = await diary();
        await extra.ensureTag('Study tag');
        db.imports
            .stage(extra.exports.exportSnapshot(ExportScope.definitions).bytes)
            .importPreview({})
            .importApply();
        expect(db.imports.recovery!.counts['persons'], 2);
        final reset = db.reset.review(ResetPersonOnDevice(owner.id));
        if (route != 'personal backup') reset.confirm();
        final SqliteStore restored;
        if (route == 'another reset') {
          expect(
            reset.optional,
            isNot(contains(('questions', required.id.value))),
          );
          restored = db;
        } else {
          final file = route == 'mixed recovery' ? db.imports.recovery! : one;
          for (final marker in ['PrivateMeal', 'PrivateTag', 'Inez']) {
            expect(latin1.decode(file.bytes), isNot(contains(marker)));
          }
          restored = await diary();
          restored.imports.stage(file.bytes).importPreview({
            leo.id: null,
          }).importApply();
        }
        expect((await restored.history(leo.id)).single.id, night.id);
        expect(await restored.incompleteEventIds(leo.id), {night.id});
        expect(
          (await restored.dueQuestionsFor(leo.id, night)).single.toJson(),
          required.toJson(),
        );
        expect(await restored.answersFor(night.id), isEmpty);
        expect(
          restored.imports
              .stage(one.bytes)
              .importPreview({leo.id: leo.id})
              .counts
              .hasChanges,
          isFalse,
        );
      },
    );
  }

  test('scoped reset revokes local links, strips recovery and keeps other records and approved study definitions after reopen', () async {
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final db = await SqliteStore.open(path);
    await db.ensureDefaultTypes();
    final night = await richNight(db);
    final owner = night.personId;
    final other = await db.createPerson(leoPerson());
    await db.apply(
      StartEvent(
        operationId: const OperationId('other'),
        personId: other.id,
        requestedAt: morning.utc,
        typeId: coffeeType().id,
        start: morning,
      ),
    );
    final study = await db.createEventType(mealType());
    final shared = db.exports.exportSnapshot(
      ExportScope.person,
      personId: owner,
    );
    final extra = await diary();
    await extra.ensureTag('Study tag');
    db.imports
        .stage(extra.exports.exportSnapshot(ExportScope.definitions).bytes)
        .importPreview({})
        .importApply();
    expect(db.imports.recovery!.counts['persons'], 2);
    db.settings.selectedPerson = owner;
    db.settings.write('graph_view_${owner.value}', 'secret-graph');
    db.settings.write('graph_view_${other.id.value}', 'other-graph');
    final raw = sqlite3.open(path);
    for (final id in [owner, other.id]) {
      raw.execute('INSERT INTO local_pairings VALUES (?,?,?)', [
        id.value,
        'peer',
        'handle-${id.value}',
      ]);
      raw.execute('INSERT INTO owner_mappings VALUES (?,?)', [
        'external-${id.value}',
        id.value,
      ]);
    }
    raw.close();
    final stale = db.imports.stage(shared.bytes).importPreview({owner: owner});
    final reset = db.reset.review(ResetPersonOnDevice(owner));
    expect(reset.person!.displayName, 'Inez');
    expect(reset.backup().counts['persons'], 1);
    expect(await db.countPersons(), 2);
    final approved = <DefinitionKey>{('event_types', study.id.value)};
    final fresh = reset.confirm(approved: approved)!;
    expect(fresh.id, isNot(owner));
    expect(() => stale.importApply(), throwsA(isA<ReviewRequired>()));
    await db.close();
    final reopened = await diary(path: path);
    expect(reopened.settings.selectedPerson, fresh.id);
    expect(reopened.settings.read('graph_view_${owner.value}'), isNull);
    expect(
      reopened.settings.read('graph_view_${other.id.value}'),
      'other-graph',
    );
    expect(await reopened.history(fresh.id), isEmpty);
    expect(await reopened.history(other.id), hasLength(1));
    expect(
      (await reopened.people()).map((p) => p.id),
      unorderedEquals([fresh.id, other.id]),
    );
    expect((await reopened.types()).map((t) => t.id), contains(study.id));
    // The question is shared by the remaining diary's editor; only the reset participant's answer disappears.
    expect((await reopened.questions()).single.toJson(), mood.toJson());
    expect(await reopened.answersFor(night.id), isEmpty);
    expect((await reopened.tags()).map((t) => t.name), isNot(contains('Rest')));
    final remaining = reopened.imports.recovery!;
    expect(remaining.counts['persons'], 1);
    expect(latin1.decode(remaining.bytes), isNot(contains('Inez')));
    expect(latin1.decode(remaining.bytes), isNot(contains('Calm')));
    final check = sqlite3.open(path);
    expect(
      check.select('SELECT * FROM local_pairings').single['person_id'],
      other.id.value,
    );
    expect(
      check.select('SELECT * FROM owner_mappings').single['person_id'],
      other.id.value,
    );
    for (final table in [
      'change_log',
      'operations',
      'event_revisions',
      'light_observations',
    ]) {
      expect(
        check.select('SELECT * FROM $table WHERE event_id=?', [night.id.value]),
        isEmpty,
      );
    }
    check.close();
    expect(
      () => reopened.imports.stage(shared.bytes).importPreview({}),
      throwsA(isA<ReviewRequired>()),
    );
    expect(await reopened.countPersons(), 2);
    expect(shared.counts['events'], 1);
  });

  test('full reset refuses stale review then removes local people, definitions, settings, recovery and links', () async {
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final db = await diary(path: path);
    final owner = await db.createPerson(leoPerson());
    final source = await diary();
    final night = await richNight(source);
    db.imports
        .stage(source.exports.exportSnapshot(ExportScope.household).bytes)
        .importPreview({night.personId: null})
        .importApply();
    final request = db.reset.review(const FullLocalReset());
    db.settings.write('device', 'private');
    expect(() => request.confirm(), throwsA(isA<ReviewRequired>()));
    expect(await db.countPersons(), 2);
    final check = sqlite3.open(path);
    check.execute('INSERT INTO local_pairings VALUES (?,?,?)', [
      owner.id.value,
      'peer',
      'handle',
    ]);
    final ready = db.reset.review(const FullLocalReset());
    expect(ready.backup().counts['persons'], 2);
    ready.confirm();
    for (final table in [
      ...portableTables,
      'change_log',
      'schema_meta',
      'app_settings',
      'owner_mappings',
      'local_pairings',
      'import_recovery',
    ]) {
      expect(check.select('SELECT * FROM $table'), isEmpty, reason: table);
    }
    check.close();
    final fresh = await db.ensureDefaultPerson();
    expect(fresh.id, isNot(owner.id));
    expect((await db.ensureDefaultTypes()).length, 2);
  });

  test('a reset drops pending retries and late readings; an ordinary deletion still travels', () async {
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));
    final db = await diary(path: path);
    final sensor = FakeLightSensor();
    final controller = LogController(
      store: db,
      clock: fakeClockAt(bedtime),
      lightSensor: () => sensor,
    );
    addTearDown(controller.dispose);
    await controller.load();
    final old = controller.person!.id;
    await controller.onTapType(sleepType().id);
    final saved = controller.activeEvents.single;
    final shared = db.exports.exportSnapshot(ExportScope.household);
    await db.apply(
      DeleteEvent(
        operationId: const OperationId('delete'),
        personId: old,
        requestedAt: morning.utc,
        eventId: saved.id,
        expectedRevision: saved.revisionId,
      ),
    );
    final deleted = db.exports.exportSnapshot(ExportScope.household);
    final dst = await diary();
    dst.imports.stage(shared.bytes).importPreview({old: null}).importApply();
    dst.imports.stage(deleted.bytes).importPreview({old: old}).importApply();
    dst.imports.stage(shared.bytes).importPreview({old: old}).importApply();
    expect(
      (await dst.history(old, includeDeleted: true)).single.isDeleted,
      isTrue,
    );
    final other = sqlite3.open(path);
    other.execute(
      "CREATE TRIGGER stop_tap BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT,'full'); END",
    );
    await controller.onTapType(coffeeType().id);
    expect(controller.needsRetry(old), isTrue);
    other.execute('DROP TRIGGER stop_tap');
    other.close();
    final reset = db.reset.review(ResetPersonOnDevice(old));
    reset.confirm();
    await controller.refreshAfterExchange(reset: reset.request);
    sensor.result.complete(
      LightReading.measured(
        source: 'test',
        lux: 3,
        sampled: bedtime,
        received: bedtime,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await controller.retry();
    expect(controller.needsRetry(old), isFalse);
    expect(controller.person!.id, isNot(old));
    expect(controller.activeEvents, isEmpty);
    expect(controller.receipt, isNull);
    expect(controller.receiptLight, isNull);
    expect(controller.pendingPrompt, isNull);
    expect((await db.observationsFor(old)), isEmpty);
    expect(sensor.releases, greaterThan(0));
    await controller.onTapType(coffeeType().id);
    expect(await db.history(controller.person!.id), hasLength(1));
  });
}
