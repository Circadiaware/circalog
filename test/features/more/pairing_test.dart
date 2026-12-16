import 'dart:async';
import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/pairing/native_pairing.dart';
import 'package:circalog/data/pairing/pairing_runtime.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/more/pairing_screen.dart';
import 'package:circalog/platform/pairing_qr_scanner.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'platform QR scanner channel forwards exact bytes and maps refusals',
    () async {
      const channel = MethodChannel('org.circalog/pairing_scan');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'scan');
        return Uint8List.fromList(List.generate(32, (index) => index));
      });
      final ok = await const PlatformPairingQrScanner().scan();
      expect(ok.status, PairingQrScanStatus.scanned);
      expect(ok.bytes, hasLength(32));
      expect(ok.bytes!.last, 31);

      messenger.setMockMethodCallHandler(channel, (call) async => null);
      expect(
        (await const PlatformPairingQrScanner().scan()).status,
        PairingQrScanStatus.cancelled,
      );
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => Uint8List(31),
      );
      expect(
        (await const PlatformPairingQrScanner().scan()).status,
        PairingQrScanStatus.invalid,
      );
      for (final entry in {
        'invalid': PairingQrScanStatus.invalid,
        'cancelled': PairingQrScanStatus.cancelled,
        'denied': PairingQrScanStatus.denied,
        'unavailable': PairingQrScanStatus.unavailable,
        'camera': PairingQrScanStatus.error,
      }.entries) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: entry.key);
        });
        final result = await const PlatformPairingQrScanner().scan();
        expect(result.status, entry.value);
        expect(result.bytes, isNull);
      }
    },
  );

  test('Android Keystore vault clear invokes platform custody and surfaces failures', () async {
    const channel = MethodChannel('org.circalog/pairing_keystore');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final library = Platform.environment['CIRCALOG_PAIRING_DLL'];
    if (library == null || !File(library).existsSync()) {
      fail('CIRCALOG_PAIRING_DLL must name the built native pairing library.');
    }
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'exists':
          return true;
        case 'loadPublic':
          return Uint8List.fromList(List.generate(32, (index) => index));
        case 'clear':
          return true;
        default:
          return null;
      }
    });
    final vault = NativePairingVault.open(
      'synthetic-android-vault',
      libraryPath: library,
      androidOverride: true,
    );
    final identity = await vault.identity();
    expect(identity.publicKey, hasLength(32));
    await vault.clear();
    expect(calls.map((call) => call.method), ['exists', 'loadPublic', 'clear']);
    expect(
      calls.last.arguments,
      containsPair('directory', 'synthetic-android-vault'),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'clear') {
        throw PlatformException(code: 'keystore');
      }
      return null;
    });
    final failing = NativePairingVault.open(
      'synthetic-android-vault-2',
      libraryPath: library,
      androidOverride: true,
    );
    await expectLater(failing.clear(), throwsA(isA<NativePairingException>()));
  });

  late String path;
  late SqliteStore store;
  late LogController controller;

  setUp(() async {
    path = await tempDatabasePath();
    store = await SqliteStore.open(path);
    await store.createPerson(inezPerson());
    await store.createPerson(leoPerson());
    await store.ensureDefaultTypes();
    controller = LogController(store: store, clock: const SystemClock());
    await controller.load();
  });

  tearDown(() async {
    controller.dispose();
    await store.close();
    await removeDatabaseFiles(path);
  });

  Future<void> pumpScreen(
    WidgetTester tester,
    _FakeRuntime runtime, {
    PairingQrScanner? scanner,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PairingScreen(
          store: store,
          controller: controller,
          runtime: runtime,
          scanner: scanner ?? _FakeScanner(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('pairing screen is reachable from More Data and devices', (
    tester,
  ) async {
    controller.dispose();
    await store.close();
    final runtime = _FakeRuntime()
      ..entries.add(
        _FakeRuntime.summary(
          id: 'existing',
          localName: inezPerson().displayName,
          pending: 2,
          lastReceipt: DateTime.utc(2026, 12, 16, 12, 30),
        ),
      );
    await tester.pumpWidget(
      CircalogApp(databasePath: path, pairingRuntime: runtime),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('more-data')),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('more-data')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('data-pairing')),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('data-pairing')));
    await tester.pumpAndSettle();
    expect(find.text('Pair a device'), findsOneWidget);
    expect(find.byKey(const Key('pairing-peer-existing')), findsOneWidget);
    expect(
      find.textContaining('Waiting for recipient confirmation: 2 pending'),
      findsOneWidget,
    );
    expect(find.textContaining('2026-12-16'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    // Reopen a fresh store so tearDown has a live handle.
    store = await SqliteStore.open(path);
    controller = LogController(store: store, clock: const SystemClock());
    await controller.load();
  });

  testWidgets(
    'host approval gates on explicit confirmation and shows truthful receipt, conflict and Unpair',
    (tester) async {
      final runtime = _FakeRuntime();
      await pumpScreen(tester, runtime);
      await tester.tap(find.byKey(const Key('pairing-host')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-qr')), findsOneWidget);
      expect(
        find.textContaining(
          'observed the matching result on the intended phone',
        ),
        findsOneWidget,
      );
      final approve = tester.widget<FilledButton>(
        find.byKey(const Key('pairing-approve')),
      );
      expect(approve.onPressed, isNull);
      expect(runtime.sessions.single.exchangedProfile, inezPerson().id.value);

      await tester.tap(find.byKey(const Key('pairing-confirm-code')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('pairing-approve')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pairing-approve')));
      await tester.pumpAndSettle();
      expect(find.text('Paired'), findsOneWidget);
      expect(runtime.recordedApprovals, hasLength(1));
      expect(runtime.lastRemoteOwner, leoPerson().id.value);
      expect(runtime.sessions.single.boundApproval, 'approval-1');

      await tester.tap(find.byKey(const Key('pairing-sync')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Not confirmed yet'), findsOneWidget);
      expect(
        find.textContaining('Waiting for recipient confirmation: 1 pending'),
        findsOneWidget,
      );

      runtime.syncResult = true;
      await tester.tap(find.byKey(const Key('pairing-sync')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Exchange complete'), findsOneWidget);
      expect(
        find.byKey(const Key('pairing-conflict-count-approval-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('pairing-conflicts-approval-1')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const Key('pairing-unpair-approval-1')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pairing-unpair-approval-1')));
      await tester.pumpAndSettle();
      expect(runtime.revoked, ['approval-1']);
      expect(find.textContaining('Unpaired on this device'), findsWidgets);
      expect(runtime.sessions.single.closed, isTrue);
    },
  );

  testWidgets(
    'invalid address and failed join stay unpaired with no approval or diary send',
    (tester) async {
      final runtime = _FakeRuntime();
      await pumpScreen(tester, runtime);
      await tester.enterText(
        find.byKey(const Key('pairing-address')),
        'missing-port',
      );
      await tester.tap(find.byKey(const Key('pairing-connect')));
      await tester.pump();
      expect(
        find.textContaining('Enter the other device address'),
        findsOneWidget,
      );
      expect(runtime.sessions, isEmpty);
      await tester.enterText(
        find.byKey(const Key('pairing-address')),
        '127.0.0.1:4100',
      );
      runtime.joinError = true;
      await tester.tap(find.byKey(const Key('pairing-connect')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not connect'), findsOneWidget);
      expect(runtime.recordedApprovals, isEmpty);
      expect(runtime.syncCalls, 0);
    },
  );

  testWidgets(
    'phone scanner compares all 32 local bytes and gates approval on a fresh match',
    (tester) async {
      final runtime = _FakeRuntime();
      final scanner = _FakeScanner();
      await pumpScreen(tester, runtime, scanner: scanner);
      await tester.enterText(
        find.byKey(const Key('pairing-address')),
        '127.0.0.1:4242',
      );
      await tester.tap(find.byKey(const Key('pairing-connect')));
      await tester.pumpAndSettle();
      final first = runtime.sessions.single;
      expect(find.byKey(const Key('pairing-qr')), findsNothing);
      expect(find.byKey(const Key('pairing-confirm-code')), findsNothing);
      var approve = tester.widget<FilledButton>(
        find.byKey(const Key('pairing-approve')),
      );
      expect(approve.onPressed, isNull);

      final changed = Uint8List.fromList(first.hash)..[31] ^= 0x01;
      scanner.results.add(
        PairingQrScanResult(PairingQrScanStatus.scanned, changed),
      );
      await tester.tap(find.byKey(const Key('pairing-scan')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-scan-mismatch')), findsOneWidget);
      approve = tester.widget<FilledButton>(
        find.byKey(const Key('pairing-approve')),
      );
      expect(approve.onPressed, isNull);
      expect(runtime.recordedApprovals, isEmpty);

      for (final status in [
        PairingQrScanStatus.invalid,
        PairingQrScanStatus.cancelled,
        PairingQrScanStatus.denied,
        PairingQrScanStatus.unavailable,
        PairingQrScanStatus.error,
      ]) {
        scanner.results.add(PairingQrScanResult(status));
        await tester.tap(find.byKey(const Key('pairing-scan')));
        await tester.pumpAndSettle();
        approve = tester.widget<FilledButton>(
          find.byKey(const Key('pairing-approve')),
        );
        expect(approve.onPressed, isNull);
      }

      scanner.results.add(
        PairingQrScanResult(
          PairingQrScanStatus.scanned,
          Uint8List.fromList(first.hash),
        ),
      );
      await tester.tap(find.byKey(const Key('pairing-scan')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-scan-match')), findsOneWidget);
      approve = tester.widget<FilledButton>(
        find.byKey(const Key('pairing-approve')),
      );
      expect(approve.onPressed, isNotNull);

      // Backgrounding invalidates the matched local result and closes the session.
      (tester.state(find.byType(PairingScreen)) as WidgetsBindingObserver)
          .didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      expect(find.textContaining('left the foreground'), findsOneWidget);
      expect(first.closed, isTrue);
      expect(find.byKey(const Key('pairing-scan-match')), findsNothing);
      expect(runtime.recordedApprovals, isEmpty);

      // A replacement session starts without inheriting the old approval or scan.
      await tester.tap(find.byKey(const Key('pairing-connect')));
      await tester.pumpAndSettle();
      final second = runtime.sessions.last;
      expect(identical(first, second), isFalse);
      approve = tester.widget<FilledButton>(
        find.byKey(const Key('pairing-approve')),
      );
      expect(approve.onPressed, isNull);
      expect(find.byKey(const Key('pairing-scan-match')), findsNothing);
    },
  );

  testWidgets(
    'cancel, peer-approval wait and background lifecycle close the session without approval',
    (tester) async {
      final runtime = _FakeRuntime()..waitForApproval = true;
      await pumpScreen(tester, runtime);
      await tester.tap(find.byKey(const Key('pairing-host')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pairing-confirm-code')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('pairing-approve')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pairing-approve')));
      await tester.pump();
      expect(runtime.sessions.single.waitingForConfirmation, isTrue);
      await tester.ensureVisible(find.byKey(const Key('pairing-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pairing-cancel')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pairing cancelled'), findsOneWidget);
      final first = runtime.sessions.single;
      expect(first.closed, isTrue);
      expect(runtime.recordedApprovals, isEmpty);
      expect(find.byKey(const Key('pairing-qr')), findsNothing);

      runtime
        ..waitForApproval = false
        ..acceptImmediate = false;
      await tester.tap(find.byKey(const Key('pairing-host')));
      await tester.pump();
      expect(find.byKey(const Key('pairing-offer')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('pairing-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pairing-cancel')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pairing cancelled'), findsOneWidget);

      runtime.acceptImmediate = true;
      await tester.tap(find.byKey(const Key('pairing-host')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pairing-qr')), findsOneWidget);
      (tester.state(find.byType(PairingScreen)) as WidgetsBindingObserver)
          .didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      expect(find.textContaining('left the foreground'), findsOneWidget);
      expect(find.byKey(const Key('pairing-qr')), findsNothing);
      expect(runtime.sessions.last.closed, isTrue);
    },
  );

  testWidgets(
    'pending camera scan survives own Activity lifecycle and still refuses cancellation and background',
    (tester) async {
      final runtime = _FakeRuntime();
      final scanner = _DeferredScanner();
      await pumpScreen(tester, runtime, scanner: scanner);
      await tester.enterText(
        find.byKey(const Key('pairing-address')),
        '127.0.0.1:4242',
      );
      await tester.tap(find.byKey(const Key('pairing-connect')));
      await tester.pumpAndSettle();
      final first = runtime.sessions.single;
      final state =
          tester.state(find.byType(PairingScreen)) as WidgetsBindingObserver;
      await tester.tap(find.byKey(const Key('pairing-scan')));
      await tester.pump();
      expect(scanner.pending, isTrue);
      state.didChangeAppLifecycleState(AppLifecycleState.inactive);
      state.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pump();
      expect(first.closed, isFalse);
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      scanner.complete(
        PairingQrScanResult(
          PairingQrScanStatus.scanned,
          Uint8List.fromList(first.hash),
        ),
      );
      await tester.pumpAndSettle();
      expect(first.closed, isFalse);
      expect(find.byKey(const Key('pairing-scan-match')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('pairing-approve')))
            .onPressed,
        isNotNull,
      );

      // Genuine backgrounding after the fresh match still closes the session
      // and drops the local result.
      state.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      expect(first.closed, isTrue);
      expect(find.textContaining('left the foreground'), findsOneWidget);
      expect(find.byKey(const Key('pairing-scan-match')), findsNothing);

      // A cancelled scan after the same Activity lifecycle must not match.
      await tester.tap(find.byKey(const Key('pairing-connect')));
      await tester.pumpAndSettle();
      final second = runtime.sessions.last;
      await tester.tap(find.byKey(const Key('pairing-scan')));
      await tester.pump();
      state.didChangeAppLifecycleState(AppLifecycleState.inactive);
      state.didChangeAppLifecycleState(AppLifecycleState.paused);
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      scanner.complete(
        const PairingQrScanResult(PairingQrScanStatus.cancelled),
      );
      await tester.pumpAndSettle();
      expect(second.closed, isFalse);
      expect(find.byKey(const Key('pairing-scan-match')), findsNothing);
      expect(find.textContaining('Camera scan cancelled'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('pairing-approve')))
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'reconnect resumes existing approvals on listener and join without new enrollment',
    (tester) async {
      final runtime = _FakeRuntime()
        ..entries.add(_FakeRuntime.summary(id: 'existing', pending: 1));
      await pumpScreen(tester, runtime);
      final reconnect = find.byKey(const Key('pairing-reconnect-existing'));
      await tester.ensureVisible(reconnect);
      await tester.pumpAndSettle();
      await tester.tap(reconnect);
      await tester.pumpAndSettle();
      expect(find.textContaining('Reconnect paired device'), findsOneWidget);
      await tester.tap(find.byKey(const Key('pairing-reconnect-host')));
      await tester.pumpAndSettle();
      expect(runtime.startedApprovals, ['existing']);
      expect(runtime.recordedApprovals, isEmpty);
      expect(runtime.sessions.last.boundApproval, 'existing');
      expect(find.byKey(const Key('pairing-qr')), findsNothing);
      expect(find.byKey(const Key('pairing-confirm-code')), findsNothing);
      expect(find.textContaining('Reconnected to Inez'), findsOneWidget);
      runtime.syncResult = true;
      await tester.tap(find.byKey(const Key('pairing-sync')));
      await tester.pumpAndSettle();
      expect(runtime.syncApprovals, ['existing']);
      expect(
        find.textContaining('No changes waiting for recipient confirmation'),
        findsOneWidget,
      );
      (tester.state(find.byType(PairingScreen)) as WidgetsBindingObserver)
          .didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      expect(runtime.sessions.last.closed, isTrue);
      expect(find.textContaining('left the foreground'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final joinRuntime = _FakeRuntime()
        ..entries.add(_FakeRuntime.summary(id: 'join-existing', pending: 1));
      await pumpScreen(tester, joinRuntime);
      final joinReconnect = find.byKey(
        const Key('pairing-reconnect-join-existing'),
      );
      await tester.ensureVisible(joinReconnect);
      await tester.pumpAndSettle();
      await tester.tap(joinReconnect);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('pairing-address')),
        '127.0.0.1:4242',
      );
      await tester.tap(find.byKey(const Key('pairing-connect')));
      await tester.pumpAndSettle();
      expect(joinRuntime.joinedApprovals, ['join-existing']);
      expect(joinRuntime.recordedApprovals, isEmpty);
      expect(joinRuntime.sessions.single.boundApproval, 'join-existing');
      expect(find.textContaining('Reconnected to Inez'), findsOneWidget);
    },
  );

  testWidgets(
    'reconnect cancellation, pin mismatch and Unpair failure are truthful',
    (tester) async {
      final runtime = _FakeRuntime()
        ..entries.add(_FakeRuntime.summary(id: 'existing', pending: 1));
      await pumpScreen(tester, runtime);
      final reconnect = find.byKey(const Key('pairing-reconnect-existing'));
      await tester.ensureVisible(reconnect);
      await tester.pumpAndSettle();
      await tester.tap(reconnect);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pairing-reconnect-cancel')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pairing cancelled'), findsOneWidget);
      expect(runtime.sessions, isEmpty);

      await tester.ensureVisible(reconnect);
      await tester.pumpAndSettle();
      await tester.tap(reconnect);
      await tester.pumpAndSettle();
      runtime.resumeError = true;
      await tester.enterText(
        find.byKey(const Key('pairing-address')),
        '127.0.0.1:4242',
      );
      await tester.tap(find.byKey(const Key('pairing-connect')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not reconnect'), findsOneWidget);
      expect(runtime.recordedApprovals, isEmpty);
      expect(runtime.sessions, isEmpty);
      await tester.tap(find.byKey(const Key('pairing-reconnect-cancel')));
      await tester.pumpAndSettle();

      runtime.revokeError = StateError('vault unavailable');
      final unpair = find.byKey(const Key('pairing-unpair-existing'));
      await tester.ensureVisible(unpair);
      await tester.pumpAndSettle();
      await tester.tap(unpair);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Unpair could not complete cleanly'),
        findsOneWidget,
      );
      expect(reconnect, findsOneWidget);
    },
  );
}

final class _DeferredScanner implements PairingQrScanner {
  Completer<PairingQrScanResult>? _completer;

  bool get pending => _completer != null && !_completer!.isCompleted;

  @override
  Future<PairingQrScanResult> scan() {
    final completer = Completer<PairingQrScanResult>();
    _completer = completer;
    return completer.future;
  }

  void complete(PairingQrScanResult result) {
    final completer = _completer!;
    _completer = null;
    completer.complete(result);
  }
}

final class _FakeScanner implements PairingQrScanner {
  final List<PairingQrScanResult> results = [];

  @override
  Future<PairingQrScanResult> scan() async {
    if (results.isEmpty) {
      return const PairingQrScanResult(PairingQrScanStatus.cancelled);
    }
    return results.removeAt(0);
  }
}

final class _FakeSession implements PairingUiSession {
  _FakeSession({required this.remoteProfile, this.confirmationGate});
  final String remoteProfile;
  final Completer<void>? confirmationGate;
  final Uint8List hash = Uint8List.fromList(List.generate(32, (i) => i + 1));
  bool closed = false;
  bool waitingForConfirmation = false;
  String? boundApproval;
  String? exchangedProfile;

  @override
  String get approvalId => boundApproval ?? '';
  @override
  String get localKeyHandle => 'key-local';
  @override
  Uint8List get remoteStaticKey => Uint8List(32)..[0] = 7;
  @override
  Uint8List get handshakeHash => hash;
  @override
  bool get isOpen => !closed;

  @override
  Future<String> exchangeProfile(String profileId) async {
    exchangedProfile = profileId;
    return remoteProfile;
  }

  @override
  Future<void> confirmApproval() async {
    waitingForConfirmation = true;
    final gate = confirmationGate;
    if (gate != null) {
      try {
        await gate.future;
      } catch (_) {
        closed = true;
        rethrow;
      }
    }
  }

  @override
  void bindApproval(String approvalId) => boundApproval = approvalId;
  @override
  void close() {
    closed = true;
    final gate = confirmationGate;
    if (gate != null && !gate.isCompleted) {
      gate.completeError(StateError('session closed'));
    }
  }

  @override
  Future<void> sendCiphertext(Uint8List ciphertext) async {}
  @override
  Future<Uint8List?> receiveCiphertext() async => null;
}

final class _FakeRuntime implements PairingRuntime {
  _FakeRuntime();
  final List<PairingApprovalSummary> entries = [];
  final List<_FakeSession> sessions = [];
  final List<String> recordedApprovals = [];
  final List<String> revoked = [];
  final List<String?> startedApprovals = [];
  final List<String?> joinedApprovals = [];
  final List<String> syncApprovals = [];
  int syncCalls = 0;
  int conflictCount = 1;
  bool joinError = false;
  bool resumeError = false;
  bool waitForApproval = false;
  bool acceptImmediate = true;
  bool syncResult = false;
  bool clearedCustody = false;
  Object? revokeError;
  String? lastRemoteOwner;
  Completer<PairingUiSession>? _accept;
  String? _hostResumeApproval;

  static PairingApprovalSummary summary({
    required String id,
    String localName = 'Inez',
    int pending = 0,
    DateTime? lastReceipt,
    bool active = true,
  }) => PairingApprovalSummary(
    id: id,
    localPerson: inezPerson().id,
    localName: localName,
    remoteOwner: leoPerson().id.value,
    pending: pending,
    lastReceipt: lastReceipt,
    active: active,
  );

  _FakeSession _newSession({String? approvalId}) {
    final session = _FakeSession(
      remoteProfile: leoPerson().id.value,
      confirmationGate: waitForApproval && approvalId == null
          ? Completer<void>()
          : null,
    );
    if (approvalId != null) session.bindApproval(approvalId);
    sessions.add(session);
    return session;
  }

  @override
  Future<Uint8List> identityPublicKey() async => Uint8List(32);

  @override
  Future<({String host, int port})> startHosting({String? approvalId}) async {
    startedApprovals.add(approvalId);
    _hostResumeApproval = approvalId;
    return (host: '127.0.0.1', port: 4242);
  }

  @override
  Future<PairingUiSession> acceptHost() async {
    if (acceptImmediate) {
      final approvalId = _hostResumeApproval;
      _hostResumeApproval = null;
      return _newSession(approvalId: approvalId);
    }
    final gate = _accept = Completer<PairingUiSession>();
    return gate.future;
  }

  @override
  Future<PairingUiSession> join(
    String host,
    int port, {
    String? approvalId,
  }) async {
    joinedApprovals.add(approvalId);
    if (joinError) throw StateError('offline');
    if (approvalId != null && resumeError) throw StateError('pin mismatch');
    return _newSession(approvalId: approvalId);
  }

  @override
  Future<String> approve(
    PairingUiSession session,
    PersonId localPerson,
    String remoteOwnerId,
  ) async {
    await session.confirmApproval();
    lastRemoteOwner = remoteOwnerId;
    final id = 'approval-${recordedApprovals.length + 1}';
    recordedApprovals.add('$id:${localPerson.value}');
    entries.add(summary(id: id));
    session.bindApproval(id);
    return id;
  }

  @override
  Future<void> cancel() async {
    if (_accept != null && !_accept!.isCompleted) {
      _accept!.completeError(StateError('cancelled'));
    }
    _accept = null;
  }

  @override
  Future<void> revoke(String approvalId) async {
    final failure = revokeError;
    if (failure != null) throw failure;
    revoked.add(approvalId);
    final index = entries.indexWhere((entry) => entry.id == approvalId);
    if (index >= 0) {
      final old = entries[index];
      entries[index] = summary(
        id: old.id,
        localName: old.localName,
        active: false,
      );
    }
  }

  @override
  Future<void> clearLocalReset() async {
    clearedCustody = true;
    for (var index = 0; index < entries.length; index++) {
      final old = entries[index];
      entries[index] = summary(
        id: old.id,
        localName: old.localName,
        active: false,
      );
    }
  }

  @override
  Future<bool> syncNow(
    PairingUiSession session, {
    required bool host,
    required String approvalId,
    required PortableSnapshot snapshot,
  }) async {
    syncCalls++;
    syncApprovals.add(approvalId);
    final index = entries.indexWhere((entry) => entry.id == approvalId);
    final old = entries[index];
    entries[index] = summary(
      id: old.id,
      localName: old.localName,
      pending: syncResult ? 0 : 1,
      lastReceipt: syncResult
          ? DateTime.utc(2026, 12, 16, 13)
          : old.lastReceipt,
    );
    return syncResult;
  }

  @override
  List<PairingApprovalSummary> approvals() => entries;

  @override
  int conflictsFor(PersonId person) => conflictCount;
}
