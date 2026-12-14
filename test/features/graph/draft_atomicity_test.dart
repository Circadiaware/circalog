import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/graph/graph_controller.dart';

import '../../support/delegating_store.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Failure injection around draft creation: one atomic CreateEvent operation
/// with a stable operation ID; failure before commit, acknowledgement loss
/// after commit and reopen/replay all end with exactly one closed event and
/// never an orphan open start.
final class DraftFailureStore extends DelegatingLocalStore {
  DraftFailureStore(super.delegate);

  bool failNextCreateBeforeCommit = false;
  bool failNextCreateAfterCommit = false;
  bool rejectSplitEndpoints = false;
  final List<String> appliedOperations = <String>[];

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    appliedOperations.add(operation.runtimeType.toString());
    if (rejectSplitEndpoints &&
        (operation is StartEvent || operation is EndEvent)) {
      throw StateError('split endpoint write is forbidden');
    }
    if (operation is CreateEvent && failNextCreateBeforeCommit) {
      failNextCreateBeforeCommit = false;
      throw StateError('offline before commit');
    }
    final result = await delegate.apply(operation);
    if (operation is CreateEvent && failNextCreateAfterCommit) {
      failNextCreateAfterCommit = false;
      throw StateError('acknowledgement lost after commit');
    }
    return result;
  }
}

void main() {
  final clock = fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60));

  Future<
    ({
      String path,
      SqliteStore raw,
      DraftFailureStore store,
      GraphController controller,
      PersonId personId,
    })
  >
  seedDraft() async {
    final path = await tempDatabasePath();
    final raw = await SqliteStore.open(path);
    addTearDown(() async {
      await raw.close();
      await removeDatabaseFiles(path);
    });
    final person = await raw.ensureDefaultPerson();
    await raw.ensureDefaultTypes();
    final store = DraftFailureStore(raw);
    final controller = GraphController(
      store: store,
      person: person,
      types: await raw.types(),
      clock: clock,
    );
    addTearDown(controller.dispose);
    await controller.load();
    return (
      path: path,
      raw: raw,
      store: store,
      controller: controller,
      personId: person.id,
    );
  }

  test('failure before commit writes nothing and retry creates one closed event with the same operation id', () async {
    final data = await seedDraft();
    final draft = data.controller.openDraft(
      date: DateTime.utc(2026, 12, 11),
      hour: 14,
      minute: 0,
    );
    final operationId = draft.operationId;
    data.store.failNextCreateBeforeCommit = true;

    expect(await data.controller.saveDraft(), isFalse);
    expect(data.controller.draft, isNotNull);
    expect(data.controller.draft!.operationId, operationId);
    expect(await data.raw.history(data.personId), isEmpty);
    expect(await data.raw.countEvents(data.personId), 0);

    expect(await data.controller.saveDraft(), isTrue);
    expect(data.controller.draft, isNull);
    final events = await data.raw.history(data.personId);
    expect(events, hasLength(1));
    final created = events.single;
    expect(created.start.local.hour, 14);
    expect(created.start.local.minute, 0);
    expect(created.end, isNotNull);
    expect(created.end!.local.hour, 15);
    expect(created.end!.utc.difference(created.start.utc), const Duration(hours: 1));
    expect(
      data.store.appliedOperations,
      <String>['CreateEvent', 'CreateEvent'],
    );
  });

  test('a draft never writes split StartEvent/EndEvent operations and leaves no orphan start', () async {
    final data = await seedDraft();
    data.store.rejectSplitEndpoints = true;
    data.controller.openDraft(
      date: DateTime.utc(2026, 12, 11),
      hour: 14,
      minute: 0,
    );

    expect(await data.controller.saveDraft(), isTrue);
    expect(data.store.appliedOperations, <String>['CreateEvent']);
    final events = await data.raw.history(data.personId);
    expect(events, hasLength(1));
    expect(events.single.end, isNotNull);
    expect(
      events.where((event) => event.end == null),
      isEmpty,
      reason: 'no open orphan start may remain',
    );
  });

  test('acknowledgement loss after atomic commit leaves one closed event and retry is idempotent', () async {
    final data = await seedDraft();
    final draft = data.controller.openDraft(
      date: DateTime.utc(2026, 12, 11),
      hour: 14,
      minute: 0,
    );
    final operationId = draft.operationId;
    data.store.failNextCreateAfterCommit = true;

    expect(await data.controller.saveDraft(), isFalse);
    expect(data.controller.draft, isNotNull);
    expect(data.controller.draft!.operationId, operationId);
    final afterLostAck = await data.raw.history(data.personId);
    expect(afterLostAck, hasLength(1));
    expect(afterLostAck.single.end, isNotNull);
    final committedId = afterLostAck.single.id;

    expect(await data.controller.saveDraft(), isTrue);
    final events = await data.raw.history(data.personId);
    expect(events, hasLength(1));
    expect(events.single.id, committedId);
    expect(events.single.end, isNotNull);
    expect(
      data.store.appliedOperations.where((kind) => kind == 'CreateEvent'),
      hasLength(2),
      reason: 'second apply is the idempotent replay receipt check',
    );
  });

  test('process death after commit and reopen replays the same operation id without duplication', () async {
    final path = await tempDatabasePath();
    final raw = await SqliteStore.open(path);
    final person = await raw.ensureDefaultPerson();
    await raw.ensureDefaultTypes();
    final store = DraftFailureStore(raw);
    final controller = GraphController(
      store: store,
      person: person,
      types: await raw.types(),
      clock: clock,
    );
    await controller.load();
    final draft = controller.openDraft(
      date: DateTime.utc(2026, 12, 11),
      hour: 14,
      minute: 0,
    );
    store.failNextCreateAfterCommit = true;
    expect(await controller.saveDraft(), isFalse);
    final committed = (await raw.history(person.id)).single;
    expect(committed.end, isNotNull);
    controller.dispose();
    await raw.close();

    final reopened = await SqliteStore.open(path);
    addTearDown(() async {
      await reopened.close();
      await removeDatabaseFiles(path);
    });
    final replay = await reopened.apply(
      CreateEvent(
        operationId: draft.operationId,
        personId: person.id,
        requestedAt: draft.requestedAt,
        typeId: draft.typeId,
        start: draft.start,
        end: draft.end,
      ),
    );
    expect(replay, isA<AlreadyApplied>());
    expect((replay as AlreadyApplied).event.id, committed.id);
    expect((await reopened.history(person.id)), hasLength(1));
    expect((await reopened.history(person.id)).single.end, isNotNull);
  });

  test('an invalid CreateEvent end before start is rejected with no partial event', () async {
    final data = await seedDraft();
    final result = await data.raw.apply(
      CreateEvent(
        operationId: const OperationId('op-invalid-draft'),
        personId: data.personId,
        requestedAt: DateTime.utc(2026, 12, 11, 12, 0),
        typeId: const EventTypeId('t-sleep'),
        start: atUtc(2026, 12, 11, 14, 0, 60),
        end: atUtc(2026, 12, 11, 13, 0, 60),
      ),
    );
    expect(result, isA<Rejected>());
    expect(await data.raw.countEvents(data.personId), 0);
  });
}
