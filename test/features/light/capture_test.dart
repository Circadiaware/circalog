import 'dart:async';
import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/app/night_mode.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/event.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/editor/editor_controller.dart';
import 'package:circalog/features/graph/graph_controller.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/delegating_store.dart';
import '../../support/fake_light_sensor.dart';
import '../../support/fixtures.dart';
import '../../support/light_journey.dart';
import '../../support/temp_database.dart';

final class _Clock implements Clock {
  Instant instant = atUtc(2026, 12, 11, 23, 10, 60);
  @override
  Instant now() => instant;
}

final class _Faults extends DelegatingLocalStore {
  _Faults(super.delegate);
  bool loseAcknowledgement = false;
  bool rejectBeforeWrite = false;
  bool failObservation = false;
  bool failPromptLookup = false;
  Completer<void>? hold;

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    if (rejectBeforeWrite) throw StateError('store not writable');
    if (hold != null) await hold!.future;
    final result = await delegate.apply(operation);
    if (loseAcknowledgement) {
      loseAcknowledgement = false;
      throw StateError('missing acknowledgement');
    }
    return result;
  }

  @override
  Future<void> saveObservation(Observation observation) {
    if (failObservation) throw StateError('observation not saved');
    return delegate.saveObservation(observation);
  }

  @override
  Future<EventRecord?> previousEventFor(
    PersonId personId,
    EventTypeId typeId,
    Instant before,
  ) {
    if (failPromptLookup) throw StateError('question lookup unavailable');
    return super.previousEventFor(personId, typeId, before);
  }
}

void main() {
  testWidgets(
    'immediate Coffee edit keeps its draft as the reading arrives',
    checkImmediateLightEdit,
  );

  testWidgets(
    'a corrected night retains both original observations through History',
    checkLightJourney,
  );

  testWidgets(
    'short landscape Log leaves the receipt, controls and next tile reachable',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 360));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final path = await tempDatabasePath();
      final sensor = FakeLightSensor();
      final now = atUtc(2026, 12, 11, 23, 10, 60);
      try {
        await tester.pumpWidget(
          CircalogApp(
            databasePath: path,
            clock: fakeClockAt(now),
            lightSensor: () => sensor,
          ),
        );
        await tester.pumpAndSettle();
        final tile = find.byKey(const Key('tile-t-sleep'));
        await tester.tap(tile);
        await tester.pumpAndSettle();
        sensor.result.complete(
          LightReading.measured(
            source: 'phone sensor',
            lux: 0.6,
            sampled: now,
            received: now,
          ),
        );
        await tester.pumpAndSettle();
        for (final name in [
          'light-toggle',
          'log-receipt-status',
          'receipt-light',
          'receipt-edit',
          'tile-t-sleep',
        ]) {
          final target = find.byKey(Key(name));
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          expect(target.hitTestable(), findsOneWidget, reason: name);
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        await removeDatabaseFiles(path);
      }
    },
  );

  late String path;
  setUp(() async => path = await tempDatabasePath());
  tearDown(() async {
    await removeDatabaseFiles(path);
    expect(File(path).parent.existsSync(), isFalse);
  });

  final tap = atUtc(2026, 12, 11, 23, 10, 60);
  LightReading measured(double lux, {Instant? at}) => LightReading.measured(
    source: 'phone sensor',
    lux: lux,
    sampled: at ?? tap,
    received: at ?? tap,
  );
  group('current taps', () {
    late SqliteStore store;
    late _Faults faults;
    late LogController log;
    late _Clock clock;
    late List<FakeLightSensor> sensors;
    late bool disposed;
    setUp(() async {
      store = await SqliteStore.open(path);
      faults = _Faults(store);
      clock = _Clock();
      sensors = [];
      disposed = false;
      await store.createPerson(inezPerson());
      await store.createPerson(leoPerson());
      store.settings.selectedPerson = inezPerson().id;
      log = LogController(
        store: faults,
        clock: clock,
        lightSensor: () {
          final sensor = FakeLightSensor();
          sensors.add(sensor);
          return sensor;
        },
      );
      await log.load();
    });
    tearDown(() async {
      if (!disposed) log.dispose();
      await store.close();
    });
    Future<void> flush() => Future<void>.delayed(Duration.zero);

    testWidgets('phone Log protects a Coffee retry until saved and releases the tiles before light arrives', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final night = NightMode();
      addTearDown(night.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: LogScreen(controller: log, nightMode: night)),
      ));
      final coffee = find.byKey(const Key('tile-t-coffee'));
      final sleep = find.byKey(const Key('tile-t-sleep'));
      final retry = find.byKey(const Key('receipt-retry'));
      String status() => tester.getSemantics(find.byKey(const Key('log-receipt-status'))).label;
      void checkTile(Finder tile, {required bool enabled}) {
        expect(tester.widget<FilledButton>(tile).enabled, enabled);
        expect(tester.getSemantics(tile).getSemanticsData().hasAction(SemanticsAction.tap), enabled);
      }

      final first = faults.hold = Completer<void>();
      await tester.tap(coffee);
      await tester.pump();
      final original = log.pendingOperation!;
      expect(status(), contains('Saving'));
      checkTile(sleep, enabled: false);
      await tester.tap(sleep);
      await tester.pump();
      expect(log.pendingOperation, same(original));
      first.completeError(StateError('writer timed out'));
      await tester.pumpAndSettle();
      expect(status(), contains('Coffee'));
      expect(status(), contains('Not saved'));
      expect(status(), contains('23:10'));
      expect(retry.hitTestable(), findsOneWidget);
      checkTile(sleep, enabled: false);
      await tester.tap(sleep);
      await tester.pumpAndSettle();
      expect(log.pendingOperation, same(original));
      expect(await store.history(inezPerson().id), isEmpty);
      await tester.tap(find.byKey(const Key('night-toggle')));
      await tester.pumpAndSettle();
      expect(status(), contains('Coffee'));
      expect(find.bySemanticsLabel(RegExp('23:10')), findsNothing);
      expect(find.textContaining('23:10'), findsNothing);
      await tester.tap(find.byKey(const Key('person-switcher')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('switch-p-leo')));
      await tester.pumpAndSettle();
      expect(log.person?.id, leoPerson().id);
      expect(retry, findsNothing);
      checkTile(coffee, enabled: true);
      await tester.tap(find.text('Inez · Not saved'));
      await tester.pumpAndSettle();
      expect(log.person?.id, inezPerson().id);
      expect(log.pendingOperation, same(original));
      expect(retry.hitTestable(), findsOneWidget);
      night.setEnabled(false);
      await tester.pumpAndSettle();
      clock.instant = atUtc(2026, 12, 11, 23, 18, 60);
      final second = faults.hold = Completer<void>();
      await tester.tap(retry);
      await tester.pump();
      expect(status(), contains('Retrying'));
      expect(retry, findsNothing);
      checkTile(coffee, enabled: false);
      second.complete();
      await tester.pumpAndSettle();
      expect(status(), 'Inez · Coffee saved 23:10');
      expect(sensors.single.releases, 1);
      expect((await store.history(inezPerson().id)).single.start, tap);
      expect(await store.observationsFor(inezPerson().id), isEmpty);
      checkTile(sleep, enabled: true);
      await tester.tap(sleep);
      await tester.pumpAndSettle();
      expect(log.activeEvents.single.start, clock.instant);
      expect(sensors.last.releases, 0);
      checkTile(coffee, enabled: true);
      sensors.last.result.complete(measured(2, at: clock.instant));
      await tester.pumpAndSettle();
      expect((await store.observationsFor(inezPerson().id)).single.eventId, log.activeEvents.single.id);
      await tester.pumpWidget(const SizedBox());
    });

    test('a failed acknowledgement offscreen returns only with its original person', () async {
      faults.rejectBeforeWrite = true;
      final saving = log.onTapType(coffeeType().id);
      final original = log.pendingOperation!;
      await log.switchPerson(leoPerson().id);
      await saving;
      expect(log.receipt, isNull);
      expect(log.pendingOperation, isNull);
      faults.rejectBeforeWrite = false;
      await log.onTapType(sleepType().id);
      final sleep = (log.receipt! as Saved).eventId;
      sensors.last.result.complete(measured(1));
      await flush();
      await log.switchPerson(inezPerson().id);
      expect(log.receipt, isA<Failed>());
      expect(log.pendingOperation, same(original));
      expect(log.receiptLight, isNull);
      await log.retry();
      expect((await store.history(inezPerson().id)).single.typeId, coffeeType().id);
      expect((await store.history(leoPerson().id)).single.id, sleep);
      expect(await store.observationsFor(inezPerson().id), isEmpty);
      expect(sensors, hasLength(2));
    });

    test('active Sleep, interruption and undo actions cannot replace a failed tap', () async {
      await log.onTapType(sleepType().id);
      final sleep = log.activeEvents.single.id;
      sensors.single.result.complete(measured(2));
      await flush();
      faults.rejectBeforeWrite = true;
      await log.startInterruption(sleep);
      final original = log.pendingOperation!;
      faults.rejectBeforeWrite = false;
      await log.endActive(sleep);
      await log.endAtWake(sleep);
      await log.addUnknownInterruption(sleep, 5);
      await log.undoLastStep();
      expect(log.pendingOperation, same(original));
      expect(log.receipt, isA<Failed>());
      await log.retry();
      expect(log.receipt, isA<Noted>());
      expect(log.activeEvents.single.id, sleep);
      expect((await store.interruptionsFor(sleep)).single.start, tap);
      expect(sensors, hasLength(2));
    });

    test('a failed Undo can retry the same operation without retracting a later tap', () async {
      await log.onTapType(coffeeType().id);
      final saved = (log.receipt! as Saved).eventId;
      sensors.single.result.complete(measured(2));
      await flush();
      faults.loseAcknowledgement = true;
      await log.undoLastStep();
      expect(log.receipt, isA<Failed>());
      final undo = log.pendingOperation! as UndoStart;
      expect(undo.eventId, saved);
      await log.onTapType(sleepType().id);
      expect(log.pendingOperation, same(undo));
      await log.retry();
      expect(log.receipt, isA<Undone>());
      expect(await store.history(inezPerson().id), isEmpty);
      expect((await store.history(inezPerson().id, includeDeleted: true)).single.id, saved);
      expect(sensors, hasLength(1));
    });

    test('a post-commit question lookup failure cannot strand Log on Saving', () async {
      log.setLightEnabled(false);
      faults.failPromptLookup = true;
      LogReceipt? shown;
      log.addListener(() => shown = log.receipt);
      await log.onTapType(coffeeType().id);
      expect(shown, isA<Saved>());
      expect(log.pendingOperation, isNull);
      await log.retry();
      expect((await store.history(inezPerson().id)).single.id, (shown! as Saved).eventId);
    });

    test('a live editor ignores other events, switched profiles and disposal', () async {
      await log.onTapType(sleepType().id);
      final sleep = (log.receipt as Saved).event;
      EditorController openEditor() => EditorController(
        store: store,
        event: sleep,
        type: sleepType(),
        person: inezPerson(),
        clock: clock,
      );
      final closed = openEditor();
      await closed.loadDetails();
      closed.dispose();
      final editor = openEditor();
      addTearDown(editor.dispose);
      await editor.loadDetails();
      var updates = 0;
      editor.addListener(() => updates++);
      await log.onTapType(coffeeType().id);
      sensors.last.result.complete(measured(11));
      await flush();
      expect(updates, 0);
      expect(editor.observations, isEmpty);
      sensors.first.result.complete(measured(0.6));
      await flush();
      expect(updates, 1);
      expect(editor.observations.single.eventId, sleep.id);
      expect(closed.observations, isEmpty);
      clock.instant = atUtc(2026, 12, 12, 7, 10, 60);
      await log.endActive(sleep.id);
      await log.switchPerson(leoPerson().id);
      sensors.last.result.complete(measured(12, at: clock.instant));
      await flush();
      expect(
        await store.observationsFor(inezPerson().id, eventId: sleep.id),
        hasLength(2),
      );
      expect(editor.observations.single.reading.lux, 0.6);
      expect(updates, 1);
    });

    test(
      'a delayed event acknowledgement cannot replace another profile receipt',
      () async {
        final hold = faults.hold = Completer<void>();
        final saving = log.onTapType(sleepType().id);
        await log.switchPerson(leoPerson().id);
        faults.hold = null;
        await log.onTapType(coffeeType().id);
        final coffee = (log.receipt as Saved).eventId;
        hold.complete();
        await saving;
        sensors.first.result.complete(measured(1));
        sensors.last.result.complete(measured(2));
        await flush();
        expect((log.receipt as Saved).eventId, coffee);
        expect(log.receiptLight!.lux, 2);
        expect(log.activeEvents, isEmpty);
        expect(
          (await store.observationsFor(inezPerson().id)).single.reading.lux,
          1,
        );
        expect(
          (await store.observationsFor(leoPerson().id)).single.eventId,
          coffee,
        );
      },
    );

    test(
      'a receipt precedes a delayed result; switching person never moves it',
      () async {
        await log.onTapType(sleepType().id);
        final saved = log.receipt as Saved;
        expect(saved.text, contains('23:10'));
        expect(sensors.single.reads, 1);
        expect(await store.observationsFor(inezPerson().id), isEmpty);
        await log.switchPerson(leoPerson().id);
        sensors.single.result.complete(measured(0.6));
        await flush();
        expect(sensors.single.releases, 1);
        expect(log.receipt, isNull);
        expect(log.receiptLight, isNull);
        expect(await store.observationsFor(leoPerson().id), isEmpty);
        final row = (await store.observationsFor(inezPerson().id)).single;
        expect(row.eventId, saved.eventId);
        expect(row.reading.lux, 0.6);
        expect(row.reading.source, 'phone sensor');
        expect(row.reading.sampledAtUtc, tap.utc);
      },
    );

    test(
      'an early sample waits for commit and releases even while saving',
      () async {
        faults.hold = Completer<void>();
        final saving = log.onTapType(coffeeType().id);
        await flush();
        expect(log.receipt, isA<Saving>());
        sensors.single.result.complete(measured(1));
        await flush();
        expect(sensors.single.releases, 1);
        expect(await store.observationsFor(inezPerson().id), isEmpty);
        faults.hold!.complete();
        await saving;
        await flush();
        expect(
          (await store.observationsFor(inezPerson().id)).single.eventId,
          (log.receipt as Saved).eventId,
        );
      },
    );

    test(
      'out-of-order responses stay on distinct events and the latest receipt',
      () async {
        await log.onTapType(coffeeType().id);
        final first = (log.receipt as Saved).eventId;
        await log.onTapType(coffeeType().id);
        final second = (log.receipt as Saved).eventId;
        sensors.last.result.complete(measured(0));
        await flush();
        sensors.first.result.complete(measured(0.6));
        await flush();
        expect(log.receiptLight!.status, LightStatus.zero);
        final rows = await store.observationsFor(inezPerson().id);
        expect(rows.singleWhere((o) => o.eventId == first).reading.lux, 0.6);
        expect(rows.singleWhere((o) => o.eventId == second).reading.lux, 0);
        expect(rows.map((o) => o.operationId).toSet(), hasLength(2));
        expect(sensors.map((s) => s.releases), [1, 1]);
      },
    );

    test(
      'current sleep actions sample once and an entered gap does not',
      () async {
        await log.onTapType(sleepType().id);
        final id = (log.receipt as Saved).eventId;
        clock.instant = atUtc(2026, 12, 12, 2, 0, 60);
        await log.startInterruption(id);
        clock.instant = atUtc(2026, 12, 12, 2, 15, 60);
        await log.resumeSleep(
          id,
          log.interruptionsFor(log.activeEvents.single).single.id,
        );
        await log.addUnknownInterruption(id, 5);
        clock.instant = atUtc(2026, 12, 12, 7, 10, 60);
        await log.endAtWake(id);
        expect(sensors, hasLength(4));
        for (final sensor in sensors) {
          sensor.result.complete(measured(1, at: clock.instant));
        }
        await flush();
        final rows = await store.observationsFor(inezPerson().id, eventId: id);
        expect(rows.map((o) => o.operationId).toSet(), hasLength(4));
        expect(
          rows.where((o) => o.reading.status == LightStatus.stale),
          hasLength(3),
        );
        expect(rows.where((o) => o.reading.lux != null), hasLength(1));
      },
    );

    test(
      'a specific end and its undo preserve both original observations',
      () async {
        await log.onTapType(sleepType().id);
        final event = log.activeEvents.single;
        sensors.single.result.complete(measured(0.6));
        await flush();
        clock.instant = atUtc(2026, 12, 12, 7, 10, 60);
        await log.endActive(event.id);
        expect(log.activeEvents, isEmpty);
        sensors.last.result.complete(
          LightReading.missing(
            LightStatus.denied,
            source: 'phone sensor',
            received: clock.instant,
          ),
        );
        await flush();
        expect(log.receiptLight!.status, LightStatus.denied);
        await log.undoLastStep();
        expect(log.receipt, isA<Undone>());
        expect(log.activeEvents.single.id, event.id);
        expect(log.activeEvents.single.end, isNull);
        expect(sensors.map((s) => s.releases), [1, 1]);
        final rows = await store.observationsFor(
          event.personId,
          eventId: event.id,
        );
        expect(rows.map((o) => o.action), ['start', 'end']);
        expect(rows.map((o) => o.reading.lux), [0.6, null]);
      },
    );

    test('a failed transaction releases before retry, without measuring the retry time', () async {
      faults.rejectBeforeWrite = true;
      await log.onTapType(coffeeType().id);
      await flush();
      expect(log.receipt, isA<Failed>());
      expect(sensors.single.releases, 1);
      expect(await store.countEvents(inezPerson().id), 0);
      sensors.single.result.complete(measured(4));
      clock.instant = atUtc(2026, 12, 11, 23, 18, 60);
      faults.rejectBeforeWrite = false;
      await log.retry();
      expect((log.receipt as Saved).event.start, tap);
      expect(sensors, hasLength(1));
      expect(await store.observationsFor(inezPerson().id), isEmpty);
    });

    test('a dated graph draft never triggers a read', () async {
      final graph = GraphController(
        store: store,
        person: inezPerson(),
        types: log.types,
        clock: clock,
      );
      addTearDown(graph.dispose);
      await graph.load();
      graph.openDraft(
        date: DateTime.utc(2026, 12, 10),
        hour: 12,
        typeId: coffeeType().id,
      );
      expect(await graph.saveDraft(), isTrue);
      await log.load();
      expect(log.recentEvents.single.start.local.day, 10);
      expect(sensors, isEmpty);
      expect(await store.observationsFor(inezPerson().id), isEmpty);
    });

    test(
      'opt-out cancels outstanding requests and suppresses new ones',
      () async {
        await log.onTapType(coffeeType().id);
        log.setLightEnabled(false);
        await flush();
        expect(sensors.single.releases, 1);
        await log.onTapType(coffeeType().id);
        expect(sensors, hasLength(1));
        log.setLightEnabled(true);
        sensors.single.result.complete(measured(7));
        await flush();
        expect(await store.observationsFor(inezPerson().id), isEmpty);
        expect(await store.countEvents(inezPerson().id), 2);
      },
    );

    test('disposal releases once and ignores a late result', () async {
      await log.onTapType(coffeeType().id);
      log.dispose();
      disposed = true;
      await flush();
      expect(sensors.single.releases, 1);
      sensors.single.result.complete(measured(5));
      await flush();
      expect(sensors.single.releases, 1);
      expect(await store.observationsFor(inezPerson().id), isEmpty);
    });

    test(
      'a missing acknowledgement and retry cannot backfill or duplicate a tap',
      () async {
        faults.loseAcknowledgement = true;
        await log.onTapType(coffeeType().id);
        expect(log.receipt, isA<Failed>());
        await log.retry();
        expect(log.receipt, isA<Saved>());
        expect(sensors, hasLength(1));
        sensors.single.result.complete(measured(42));
        await flush();
        expect(sensors.single.releases, 1);
        expect(await store.countEvents(inezPerson().id), 1);
        expect(await store.observationsFor(inezPerson().id), isEmpty);
      },
    );

    test('stale, throwing and failed observation writes never undo or repeat the event', () async {
      await log.onTapType(coffeeType().id);
      sensors.last.result.complete(
        measured(55, at: atUtc(2026, 12, 11, 23, 9, 60)),
      );
      await flush();
      expect(log.receiptLight!.status, LightStatus.stale);
      expect(log.receiptLight!.lux, isNull);
      await log.onTapType(coffeeType().id);
      sensors.last.result.completeError(StateError('sensor disconnected'));
      await flush();
      expect(log.receiptLight!.status, LightStatus.error);
      faults.failObservation = true;
      await log.onTapType(coffeeType().id);
      sensors.last.result.complete(measured(0.6));
      await flush();
      expect(log.receiptLight, isNull);
      expect(log.lightNotSaved, isTrue);
      expect(log.receipt, isA<Saved>());
      expect(log.pendingOperation, isNull);
      expect(await store.countEvents(inezPerson().id), 3);
      expect(await store.observationsFor(inezPerson().id), hasLength(2));
      expect(sensors.map((s) => s.releases), [1, 1, 1]);
    });
  });

  testWidgets(
    'a silent sensor times out and releases; a late reading cannot replace the failure',
    (tester) async {
      final sensor = FakeLightSensor();
      final store = await SqliteStore.open(path);
      final log = LogController(
        store: store,
        clock: fakeClockAt(tap),
        lightSensor: () => sensor,
      );
      try {
        await log.load();
        await log.onTapType(coffeeType().id);
        await tester.pump(const Duration(seconds: 4));
        expect(sensor.releases, 1);
        sensor.result.complete(measured(5));
        await tester.pump();
        expect(log.receipt, isA<Saved>());
        expect(
          (await store.observationsFor(log.person!.id)).single.reading.status,
          LightStatus.error,
        );
      } finally {
        log.dispose();
        await store.close();
      }
    },
  );

  testWidgets(
    'Night hides sample and receipt clocks, including their semantics; pause cancels',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final sensors = <FakeLightSensor>[];
      await tester.pumpWidget(
        CircalogApp(
          databasePath: path,
          clock: fakeClockAt(tap),
          lightSensor: () {
            final sensor = FakeLightSensor();
            sensors.add(sensor);
            return sensor;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('night-toggle')));
      await tester.pumpAndSettle();
      final coffee = find.byKey(const Key('tile-t-coffee'));
      await tester.tap(coffee);
      await tester.pumpAndSettle();
      expect(find.text('Me · Coffee saved'), findsOneWidget);
      sensors.single.result.complete(measured(0.6));
      await tester.pumpAndSettle();
      expect(find.textContaining('0.6 lx · phone sensor'), findsOneWidget);
      expect(find.textContaining('23:10'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('23:10')), findsNothing);
      await tester.tap(find.byKey(const Key('night-reveal')));
      await tester.pumpAndSettle();
      expect(find.text('0.6 lx · phone sensor · 23:10'), findsOneWidget);
      await tester.ensureVisible(coffee);
      await tester.tap(coffee);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(sensors.last.releases, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets('Log offers an accessible opt-out that survives reopening', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final toggle = find.byKey(const Key('light-toggle'));
    for (final enabled in [true, false]) {
      await tester.pumpWidget(CircalogApp(databasePath: path));
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget);
      expect(tester.getSize(toggle).shortestSide, greaterThanOrEqualTo(48));
      expect(
        find.text(enabled ? 'Auto lux: on' : 'Auto lux: off'),
        findsOneWidget,
      );
      if (enabled) {
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });
}
