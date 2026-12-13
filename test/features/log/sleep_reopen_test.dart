import 'package:flutter_test/flutter_test.dart';

import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';

import '../../support/fixtures.dart';
import '../../support/flaky_store.dart';
import '../../support/temp_database.dart';

void main() {
  test('a start survives close and reopen, then ends exactly once', () async {
    final path = await tempDatabasePath();
    addTearDown(() => removeDatabaseFiles(path));

    final firstStore = await SqliteStore.open(path);
    final firstController = LogController(
      store: firstStore,
      clock: fakeClockAt(atUtc(2026, 12, 11, 23, 10, 60)),
    );
    await firstController.load();
    await firstController.onTapType(const EventTypeId('t-sleep'));
    expect(firstController.receipt, isA<Saved>());
    expect(
      (firstController.receipt as Saved).text,
      'Me · Sleep saved 23:10',
    );
    final started = firstController.activeEventFor(const EventTypeId('t-sleep'));
    expect(started, isNotNull);
    expect(started!.end, isNull);
    firstController.dispose();
    await firstStore.close();

    final secondStore = await SqliteStore.open(path);
    final secondController = LogController(
      store: secondStore,
      clock: fakeClockAt(atUtc(2026, 12, 12, 7, 10, 60)),
    );
    await secondController.load();
    final reopened = secondController.activeEventFor(
      const EventTypeId('t-sleep'),
    );
    expect(reopened, isNotNull);
    expect(reopened!.id, started.id);
    expect(
      secondController.elapsedFor(reopened),
      const Duration(hours: 8),
    );

    await secondController.onTapType(const EventTypeId('t-sleep'));
    expect(secondController.receipt, isA<Saved>());
    expect(
      (secondController.receipt as Saved).text,
      'Me · Sleep ended 07:10',
    );
    expect(
      secondController.activeEventFor(const EventTypeId('t-sleep')),
      isNull,
    );
    expect(secondController.lastClosed?.end?.local.hour, 7);
    expect(secondController.lastClosed?.end?.local.minute, 10);
    secondController.dispose();
    await secondStore.close();

    final thirdStore = await SqliteStore.open(path);
    addTearDown(thirdStore.close);
    final thirdController = LogController(
      store: thirdStore,
      clock: fakeClockAt(atUtc(2026, 12, 12, 8, 0, 60)),
    );
    addTearDown(thirdController.dispose);
    await thirdController.load();
    expect(
      thirdController.activeEventFor(const EventTypeId('t-sleep')),
      isNull,
    );
    final events = await thirdStore.history(thirdController.person!.id);
    expect(events, hasLength(1));
    expect(events.single.end?.local.hour, 7);
    expect(events.single.end?.local.minute, 10);
  });

  test('a lost end acknowledgement retries to the same single end', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final flaky = FlakyStore(store);
    final controller = LogController(
      store: flaky,
      clock: fakeClockAt(atUtc(2026, 12, 11, 23, 10, 60)),
    );
    addTearDown(controller.dispose);
    await controller.load();
    await controller.onTapType(const EventTypeId('t-sleep'));
    expect(controller.receipt, isA<Saved>());

    final endClock = fakeClockAt(atUtc(2026, 12, 12, 7, 10, 60));
    final endController = LogController(store: flaky, clock: endClock);
    addTearDown(endController.dispose);
    await endController.load();
    flaky.failNextEndAfterCommit = true;
    await endController.onTapType(const EventTypeId('t-sleep'));

    expect(endController.receipt, isA<Failed>());
    expect(
      (endController.receipt as Failed).text,
      'End not saved · Retry 07:10',
    );
    expect(endController.pendingOperation, isA<EndEvent>());

    await endController.retry();

    expect(endController.receipt, isA<Saved>());
    expect(
      (endController.receipt as Saved).text,
      'Me · Sleep ended 07:10',
    );
    expect(endController.pendingOperation, isNull);
    final events = await store.history(controller.person!.id);
    expect(events, hasLength(1));
    expect(events.single.end?.local.hour, 7);
    expect(events.single.end?.local.minute, 10);
  });
}
