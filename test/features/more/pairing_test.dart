import 'dart:async';
import 'dart:typed_data';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/pairing/pairing_runtime.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/clock.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/more/pairing_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  Future<void> pumpScreen(WidgetTester tester, _FakeRuntime runtime) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PairingScreen(
          store: store,
          controller: controller,
          runtime: runtime,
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
    'cancel, peer-approval wait and background lifecycle close the session without approval',
    (tester) async {
      final runtime = _FakeRuntime()..waitForApproval = true;
      await pumpScreen(tester, runtime);
      await tester.tap(find.byKey(const Key('pairing-host')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pairing-confirm-code')));
      await tester.pump();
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
  int syncCalls = 0;
  int conflictCount = 1;
  bool joinError = false;
  bool waitForApproval = false;
  bool acceptImmediate = true;
  bool syncResult = false;
  String? lastRemoteOwner;
  Completer<PairingUiSession>? _accept;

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

  _FakeSession _newSession() {
    final session = _FakeSession(
      remoteProfile: leoPerson().id.value,
      confirmationGate: waitForApproval ? Completer<void>() : null,
    );
    sessions.add(session);
    return session;
  }

  @override
  Future<Uint8List> identityPublicKey() async => Uint8List(32);

  @override
  Future<({String host, int port})> startHosting() async =>
      (host: '127.0.0.1', port: 4242);

  @override
  Future<PairingUiSession> acceptHost() async {
    if (acceptImmediate) return _newSession();
    final gate = _accept = Completer<PairingUiSession>();
    return gate.future;
  }

  @override
  Future<PairingUiSession> join(String host, int port) async {
    if (joinError) throw StateError('offline');
    return _newSession();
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
  void revoke(String approvalId) {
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
  Future<bool> syncNow(
    PairingUiSession session, {
    required bool host,
    required String approvalId,
    required PortableSnapshot snapshot,
  }) async {
    syncCalls++;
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
