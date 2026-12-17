import 'dart:async';

import 'package:circalog/app/strings.dart';
import 'package:circalog/app/theme.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/diary_issue.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/more/more_screen.dart';
import 'package:circalog/platform/haptics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/delegating_store.dart';
import '../../support/fake_save_haptics.dart';
import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

/// Delays a write until the test releases it so the Saving state can be observed
/// before the durable acknowledgement arrives.
final class _GatedStore extends DelegatingLocalStore {
  _GatedStore(super.delegate);

  final gate = Completer<void>();
  int writes = 0;

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    writes++;
    await gate.future;
    return delegate.apply(operation);
  }
}

final class _RejectingStore extends DelegatingLocalStore {
  _RejectingStore(super.delegate);

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    return Rejected(DiaryIssue('event', 'This entry cannot be saved.'));
  }
}

void main() {
  test(
    'save haptics preference defaults on and persists after reopen',
    () async {
      final path = await tempDatabasePath();
      final store = await SqliteStore.open(path);
      addTearDown(() async {
        await store.close();
        await removeDatabaseFiles(path);
      });
      expect(store.settings.saveHaptics, isTrue);
      store.settings.saveHaptics = false;
      expect(store.settings.saveHaptics, isFalse);
      await store.close();

      final reopened = await SqliteStore.open(path);
      addTearDown(() async {
        await reopened.close();
        await removeDatabaseFiles(path);
      });
      expect(reopened.settings.saveHaptics, isFalse);
      reopened.settings.saveHaptics = true;
      expect(reopened.settings.saveHaptics, isTrue);
    },
  );

  test('haptic confirmation fires exactly once after a durable save, never while saving', () async {
    final path = await tempDatabasePath();
    await removeDatabaseFiles(path);
    final real = await SqliteStore.open(path);
    addTearDown(() async {
      await real.close();
      await removeDatabaseFiles(path);
    });
    final gated = _GatedStore(real);
    final haptics = FakeSaveHaptics();
    final controller = LogController(
      store: gated,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
      haptics: haptics,
    );
    addTearDown(controller.dispose);
    await controller.load();

    final saving = controller.onTapType(coffeeType().id);
    await Future<void>.delayed(Duration.zero);
    expect(controller.receipt, isA<Saving>());
    expect(haptics.confirmations, 0);

    gated.gate.complete();
    await saving;
    expect(controller.receipt, isA<Saved>());
    expect(haptics.confirmations, 1);
    expect(haptics.capabilityChecks, 1);

    await controller.onTapType(sleepType().id);
    expect(haptics.confirmations, 2);
  });

  test(
    'failed, rejected and cancelled attempts do not confirm a haptic',
    () async {
      final path = await tempDatabasePath();
      final real = await SqliteStore.open(path);
      addTearDown(() async {
        await real.close();
        await removeDatabaseFiles(path);
      });
      final haptics = FakeSaveHaptics();

      final failing = LogController(
        store: _FailingStore(real),
        clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
        haptics: haptics,
      );
      addTearDown(failing.dispose);
      await failing.load();
      await failing.onTapType(coffeeType().id);
      expect(failing.receipt, isA<Failed>());
      expect(haptics.confirmations, 0);

      final rejected = LogController(
        store: _RejectingStore(real),
        clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
        haptics: haptics,
      );
      addTearDown(rejected.dispose);
      await rejected.load();
      await rejected.onTapType(coffeeType().id);
      expect(rejected.receipt, isA<Failed>());
      expect(haptics.confirmations, 0);

      // A tap while a save owns the slot is ignored, not confirmed.
      final gatedStore = _GatedStore(real);
      final gated = LogController(
        store: gatedStore,
        clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
        haptics: haptics,
      );
      addTearDown(gated.dispose);
      await gated.load();
      final first = gated.onTapType(coffeeType().id);
      await gated.onTapType(sleepType().id);
      expect(haptics.confirmations, 0);
      gatedStore.gate.complete();
      await first;
      expect(haptics.confirmations, 1);
    },
  );

  test('the preference disables confirmation and unavailable capability stays silent', () async {
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final haptics = FakeSaveHaptics();
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
      haptics: haptics,
    );
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.setSaveHapticsEnabled(false), isTrue);
    expect(controller.saveHapticsEnabled, isFalse);
    await controller.onTapType(coffeeType().id);
    expect(controller.receipt, isA<Saved>());
    expect(haptics.confirmations, 0);
    expect(store.settings.saveHaptics, isFalse);

    expect(controller.setSaveHapticsEnabled(true), isTrue);
    haptics.capabilityResult = SaveHapticCapability.unavailable;
    await controller.onTapType(const EventTypeId('t-coffee'));
    expect(controller.receipt, isA<Saved>());
    expect(haptics.confirmations, 0);

    haptics.capabilityResult = SaveHapticCapability.available;
    haptics.failConfirmation = true;
    await controller.onTapType(const EventTypeId('t-coffee'));
    expect(controller.receipt, isA<Saved>());
    expect(haptics.confirmations, 1);
  });

  test('a retry confirms only once after the commit succeeds', () async {
    final path = await tempDatabasePath();
    final real = await SqliteStore.open(path);
    addTearDown(() async {
      await real.close();
      await removeDatabaseFiles(path);
    });
    final haptics = FakeSaveHaptics();
    final once = _FailOnceStore(real);
    final controller = LogController(
      store: once,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
      haptics: haptics,
    );
    addTearDown(controller.dispose);
    await controller.load();
    await controller.onTapType(coffeeType().id);
    expect(controller.receipt, isA<Failed>());
    expect(haptics.confirmations, 0);
    await controller.retry();
    expect(controller.receipt, isA<Saved>());
    expect(haptics.confirmations, 1);
  });

  test('platform save haptics degrades to unavailable and maps a live channel', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = binding.defaultBinaryMessenger;
    const channel = MethodChannel('org.circalog/haptics');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const adapter = PlatformSaveHaptics();
    expect(
      await adapter.capability(),
      SaveHapticCapability.unavailable,
    );
    await adapter.confirmSave();

    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'capability') {
        return true;
      }
      return null;
    });
    expect(await adapter.capability(), SaveHapticCapability.available);
    await adapter.confirmSave();
    expect(calls, ['capability', 'confirmSave']);
  });

  testWidgets('More exposes a saved preference switch for optional save haptics', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(600, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
      haptics: FakeSaveHaptics(),
    );
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: MoreScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('more-save-haptics'));
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(controller.saveHapticsEnabled, isFalse);
    expect(store.settings.saveHaptics, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(controller.saveHapticsEnabled, isTrue);
    expect(store.settings.saveHaptics, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('More labels and disables save haptics when unsupported while preserving the preference', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(600, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = await tempDatabasePath();
    final store = await SqliteStore.open(path);
    addTearDown(() async {
      await store.close();
      await removeDatabaseFiles(path);
    });
    final controller = LogController(
      store: store,
      clock: fakeClockAt(atUtc(2026, 12, 11, 16, 5, 60)),
      haptics: FakeSaveHaptics(
        capabilityResult: SaveHapticCapability.unavailable,
      ),
    );
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: circalogTheme(),
        home: Scaffold(body: MoreScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    final tile = tester.widget<SwitchListTile>(
      find.byKey(const Key('more-save-haptics')),
    );
    expect(tile.onChanged, isNull);
    expect(tile.value, isFalse);
    expect(find.text(CircalogStrings.saveHapticsUnavailable), findsOneWidget);
    expect(store.settings.saveHaptics, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}

final class _FailingStore extends DelegatingLocalStore {
  _FailingStore(super.delegate);

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    throw StateError('write failed');
  }
}

final class _FailOnceStore extends DelegatingLocalStore {
  _FailOnceStore(super.delegate);

  bool _failed = false;

  @override
  Future<CommitResult> apply(DiaryOperation operation) async {
    if (!_failed) {
      _failed = true;
      throw StateError('uncertain acknowledgement');
    }
    return delegate.apply(operation);
  }
}
