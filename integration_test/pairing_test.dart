// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/pairing/native_pairing.dart';
import 'package:circalog/data/pairing/native_pairing_runtime.dart';
import 'package:circalog/data/pairing/pairing_runtime.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/more/pairing_screen.dart';
import 'package:circalog/platform/pairing_qr_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../test/support/conflict_fixture.dart';
import '../test/support/fixtures.dart';

/// Two-process pairing integration journey.
///
/// Windows host:
///   flutter test --no-pub -d windows integration_test/pairing_test.dart \
///     --dart-define=PAIR_ROLE=host \
///     --dart-define=PAIR_COORD_FILE=HOST_WRITABLE_JSON_PATH
///
/// Android join (after the host writes the offer JSON):
///   flutter test --no-pub -d <assigned-emulator> integration_test/pairing_test.dart \
///     --dart-define=PAIR_ROLE=join \
///     --dart-define=PAIR_OFFER_PORT=PORT \
///     --dart-define=PAIR_COORD_PORT=COORD_PORT
///
/// The Android test uses the real native pairing runtime, Android Keystore and
/// TCP sockets. Because a headless emulator virtual-scene camera does not show
/// the laptop QR, the test injects the host's displayed handshake bytes into
/// the scanner seam: first a one-byte-changed copy (must refuse), then the host's
/// actual 32 bytes (full local compare must match). Camera frame capture and
/// decoding are covered separately by the Java QR interop proof, not claimed as
/// emulator camera evidence here.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.platformDispatcher.semanticsEnabledTestValue = false;

  const role = String.fromEnvironment('PAIR_ROLE');
  testWidgets('real Windows and Android host/join pairing journey', (
    tester,
  ) async {
    if (role == 'host') {
      await _runHost(tester);
    } else if (role == 'join') {
      await _runJoin(tester);
    } else {
      fail('Pass --dart-define=PAIR_ROLE=host on Windows or join on Android.');
    }
  }, timeout: const Timeout(Duration(minutes: 9)));
}

Future<void> _runHost(WidgetTester tester) async {
  final coordPath = const String.fromEnvironment('PAIR_COORD_FILE');
  if (coordPath.isEmpty) fail('PAIR_COORD_FILE is required on the host.');
  final root = Directory.systemTemp.createTempSync('circalog_m9_r17_host_');
  final dbPath = p.join(root.path, 'circalog.sqlite');
  final store = await SqliteStore.open(dbPath);
  await store.ensureDefaultTypes();
  final hostEvent = await fridayNight(store);
  final controller = LogController(store: store, clock: fakeClockAt(fixedEnd));
  await controller.load();
  expect(controller.person?.id, inezPerson().id);
  final vault = NativePairingVault.open(p.join(root.path, 'pairing-vault'));
  final runtime = _HostRuntime(
    NativePairingRuntime(store: store, vault: vault),
  );
  final coordServer = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
  Socket? coord;
  _CoordReader? reader;
  unawaited(
    coordServer.first.then((socket) {
      coord = socket;
      reader = _CoordReader(socket);
    }),
  );
  addTearDown(() async {
    try {
      coord?.destroy();
    } catch (_) {}
    try {
      await coordServer.close();
    } catch (_) {}
    try {
      controller.dispose();
    } catch (_) {}
    try {
      await store.close();
    } catch (_) {}
  });

  await tester.pumpWidget(
    MaterialApp(
      home: PairingScreen(
        store: store,
        controller: controller,
        runtime: runtime,
      ),
    ),
  );
  await _pumpUntil(
    tester,
    () => _buttonEnabled(tester, 'pairing-host'),
    reason: 'Host button never became enabled.',
  );
  await _tapKey(tester, 'pairing-host');
  await _pumpUntil(
    tester,
    () => runtime.offer != null,
    reason: 'Host listener never opened.',
  );
  final offer = runtime.offer!;
  final file = File(coordPath);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    jsonEncode(<String, Object>{
      'offerHost': offer.host,
      'offerPort': offer.port,
      'coordPort': coordServer.port,
      'startedUtc': DateTime.now().toUtc().toIso8601String(),
    }),
  );
  print('R17_HOST_OFFER port=${offer.port} coord=${coordServer.port}');

  await _pumpUntil(
    tester,
    () => coord != null,
    timeout: const Duration(minutes: 7),
    reason: 'Android join never connected to the coordination socket.',
  );
  await _pumpUntil(
    tester,
    () =>
        runtime.hostSession != null &&
        find.byKey(const Key('pairing-qr')).evaluate().isNotEmpty,
    timeout: const Duration(minutes: 2),
    reason: 'Host did not reach the QR approval screen.',
  );
  final Socket activeCoord = coord!;
  final _CoordReader inbox = reader!;
  final hostSession = runtime.hostSession!;
  final hostHash = hostSession.handshakeHash;
  expect(hostHash, hasLength(32));
  expect(runtime.approvalId, isNull);
  expect(_buttonEnabled(tester, 'pairing-approve'), isFalse);
  expect(
    tester
        .widget<CheckboxListTile>(find.byKey(const Key('pairing-confirm-code')))
        .value,
    isFalse,
  );
  activeCoord.add(hostHash);
  await activeCoord.flush();
  print('R17_HOST_QR_DISPLAYED hash=${_hex(hostHash)}');

  final matched = await inbox.nextLine(
    tester,
    timeout: const Duration(minutes: 2),
  );
  expect(matched, 'phone-matched');
  // The laptop operator observes the fresh phone result before checking the
  // confirmation and only then can approve.
  expect(find.byKey(const Key('pairing-qr')), findsOneWidget);
  expect(_buttonEnabled(tester, 'pairing-approve'), isFalse);
  await _tapKey(tester, 'pairing-confirm-code');
  await _pumpUntil(
    tester,
    () =>
        tester
            .widget<CheckboxListTile>(
              find.byKey(const Key('pairing-confirm-code')),
            )
            .value ==
        true,
    reason: 'Operator confirmation did not become checked.',
  );
  _expectEnabled(tester, 'pairing-approve', true);
  await _tapKey(tester, 'pairing-approve');
  await _pumpUntil(
    tester,
    () => find.text('Paired').evaluate().isNotEmpty,
    timeout: const Duration(seconds: 90),
    reason: 'Host never reached Paired.',
  );
  final approvalId = runtime.approvalId;
  expect(approvalId, isNotNull);
  expect(runtime.lastRemoteOwner, leoPerson().id.value);
  print('R17_HOST_PAIRED approval=$approvalId');

  final phonePaired = await inbox.nextLine(
    tester,
    timeout: const Duration(minutes: 1),
  );
  expect(phonePaired, 'phone-paired');
  await _tapKey(tester, 'pairing-sync');
  await _pumpUntil(
    tester,
    () => find.textContaining('Exchange complete').evaluate().isNotEmpty,
    timeout: const Duration(minutes: 2),
    reason: 'Host exchange never completed.',
  );
  final hostHistory = await store.history(inezPerson().id);
  expect(hostHistory, hasLength(2));
  expect(hostHistory.map((event) => event.id), contains(hostEvent.id));
  final status = store.pairing.status(approvalId!);
  expect(status.pending, 0);
  expect(status.lastReceipt, isNotNull);
  final approvals = runtime.inner.approvals();
  expect(approvals, hasLength(1));
  expect(approvals.single.active, isTrue);
  expect(approvals.single.pending, 0);
  expect(_inboxCount(dbPath), 1);
  print(
    'R17_HOST_SYNC events=${hostHistory.length} pending=${status.pending} '
    'receipt=${status.lastReceipt?.toUtc().toIso8601String()}',
  );
  activeCoord.add(utf8.encode('host-synced\n'));
  await activeCoord.flush();
  final phoneSynced = await inbox.nextLine(
    tester,
    timeout: const Duration(minutes: 1),
  );
  expect(phoneSynced, 'phone-synced');
  await _tapKey(tester, 'pairing-unpair-$approvalId');
  await _pumpUntil(
    tester,
    () => find.textContaining('Unpaired on this device').evaluate().isNotEmpty,
    reason: 'Unpair did not update the UI.',
  );
  expect(hostSession.isOpen, isFalse);
  expect(store.pairing.status(approvalId).pending, 0);
  expect(runtime.inner.approvals().single.active, isFalse);
  activeCoord.add(utf8.encode('host-unpaired\n'));
  await activeCoord.flush();
  print('R17_HOST_UNPAIR approval=$approvalId sessionOpen=false');
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _runJoin(WidgetTester tester) async {
  const offerPort = int.fromEnvironment('PAIR_OFFER_PORT');
  const coordPort = int.fromEnvironment('PAIR_COORD_PORT');
  if (offerPort <= 0 || coordPort <= 0) {
    fail('PAIR_OFFER_PORT and PAIR_COORD_PORT are required on Android.');
  }
  final root = Directory.systemTemp.createTempSync('circalog_m9_r17_join_');
  final dbPath = p.join(root.path, 'circalog.sqlite');
  final store = await SqliteStore.open(dbPath);
  await store.ensureDefaultTypes();
  final phonePerson = await store.createPerson(leoPerson());
  final phoneEvent = (await store.apply(
    CreateEvent(
      operationId: const OperationId('r17-phone-night'),
      personId: phonePerson.id,
      requestedAt: fixedEnd.utc,
      typeId: sleepType().id,
      start: fridayOriginal,
      end: fixedEnd,
    ),
  ) as Committed).event;
  final controller = LogController(store: store, clock: fakeClockAt(fixedEnd));
  await controller.load();
  expect(controller.person?.id, leoPerson().id);
  final vault = NativePairingVault.open(p.join(root.path, 'pairing-vault'));
  final runtime = _JoinRuntime(
    NativePairingRuntime(store: store, vault: vault),
  );
  final identity = await runtime.inner.identityPublicKey();
  expect(identity, hasLength(32));
  print('R17_JOIN_IDENTITY dir=${root.path} key=${_hex(identity)}');
  final scanner = _QueueScanner();
  Socket? coord;
  addTearDown(() async {
    try {
      coord?.destroy();
    } catch (_) {}
    try {
      controller.dispose();
    } catch (_) {}
    try {
      await store.close();
    } catch (_) {}
  });

  await tester.pumpWidget(
    MaterialApp(
      home: PairingScreen(
        store: store,
        controller: controller,
        runtime: runtime,
        scanner: scanner,
      ),
    ),
  );
  await _pumpUntil(
    tester,
    () => _buttonEnabled(tester, 'pairing-connect'),
    reason: 'Connect button never became enabled.',
  );
  await tester.enterText(
    find.byKey(const Key('pairing-address')),
    '10.0.2.2:$offerPort',
  );
  await tester.pump(const Duration(milliseconds: 100));
  await _tapKey(tester, 'pairing-connect');
  await _pumpUntil(
    tester,
    () {
      if (find.byKey(const Key('pairing-scan')).evaluate().isNotEmpty) {
        return true;
      }
      final error = find.byKey(const Key('pairing-error'));
      if (error.evaluate().isNotEmpty) {
        final message = tester.widget<Text>(error).data ?? '';
        fail('Phone join failed: $message');
      }
      return false;
    },
    timeout: const Duration(seconds: 30),
    reason: 'Phone never reached the local scan screen.',
  );
  expect(runtime.session, isNotNull);
  expect(_buttonEnabled(tester, 'pairing-approve'), isFalse);
  expect(find.byKey(const Key('pairing-qr')), findsNothing);

  final activeCoord = await Socket.connect('10.0.2.2', coordPort);
  coord = activeCoord;
  final inbox = _CoordReader(activeCoord);
  final hostHash = await inbox.takeBytes(
    tester,
    32,
    timeout: const Duration(minutes: 1),
  );
  expect(hostHash, hasLength(32));
  final phoneSession = runtime.session!;
  expect(phoneSession.handshakeHash, equals(hostHash));
  expect(phoneSession.remoteStaticKey, hasLength(32));
  print(
    'R17_JOIN_LOCAL_SESSION hash=${_hex(phoneSession.handshakeHash)} '
    'match=${_same32(hostHash, phoneSession.handshakeHash)}',
  );
  final changed = Uint8List.fromList(hostHash)..[31] ^= 0x01;
  scanner.results.addAll(<Uint8List>[changed, hostHash]);

  await _tapKey(tester, 'pairing-scan');
  await _pumpUntil(
    tester,
    () => find.byKey(const Key('pairing-scan-mismatch')).evaluate().isNotEmpty,
    reason: 'Changed QR bytes were not reported as a local mismatch.',
  );
  expect(_buttonEnabled(tester, 'pairing-approve'), isFalse);
  print('R17_JOIN_MISMATCH refused approval');
  await _tapKey(tester, 'pairing-scan');
  await _pumpUntil(
    tester,
    () => find.byKey(const Key('pairing-scan-match')).evaluate().isNotEmpty,
    reason: 'Exact 32-byte QR bytes were not reported as a local match.',
  );
  _expectEnabled(tester, 'pairing-approve', true);
  print('R17_JOIN_MATCH approval enabled');
  activeCoord.add(utf8.encode('phone-matched\n'));
  await activeCoord.flush();
  await _tapKey(tester, 'pairing-approve');
  await _pumpUntil(
    tester,
    () => find.text('Paired').evaluate().isNotEmpty,
    timeout: const Duration(seconds: 90),
    reason: 'Phone never reached Paired.',
  );
  final approvalId = runtime.approvalId;
  expect(approvalId, isNotNull);
  expect(runtime.lastRemoteOwner, inezPerson().id.value);
  print('R17_JOIN_PAIRED approval=$approvalId');

  activeCoord.add(utf8.encode('phone-paired\n'));
  await activeCoord.flush();
  await _tapKey(tester, 'pairing-sync');
  await _pumpUntil(
    tester,
    () => find.textContaining('Exchange complete').evaluate().isNotEmpty,
    timeout: const Duration(minutes: 2),
    reason: 'Phone exchange never completed.',
  );
  final phoneHistory = await store.history(leoPerson().id);
  expect(phoneHistory, hasLength(2));
  expect(phoneHistory.map((event) => event.id), contains(phoneEvent.id));
  final status = store.pairing.status(approvalId!);
  expect(status.pending, 0);
  expect(status.lastReceipt, isNotNull);
  expect(_inboxCount(dbPath), 1);
  print(
    'R17_JOIN_SYNC events=${phoneHistory.length} pending=${status.pending} '
    'receipt=${status.lastReceipt?.toUtc().toIso8601String()}',
  );
  activeCoord.add(utf8.encode('phone-synced\n'));
  await activeCoord.flush();
  final syncedLine = await inbox.nextLine(
    tester,
    timeout: const Duration(minutes: 1),
  );
  expect(syncedLine, 'host-synced');
  final unpaired = await inbox.nextLine(
    tester,
    timeout: const Duration(minutes: 1),
  );
  expect(unpaired, 'host-unpaired');
  print('R17_JOIN_OBSERVED_HOST_UNPAIR');
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 45),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (condition()) return;
  }
  fail(reason ?? 'Timed out waiting for integration condition.');
}

bool _buttonEnabled(WidgetTester tester, String key) {
  final finder = find.byKey(Key(key));
  if (finder.evaluate().isEmpty) return false;
  final widget = tester.widget(finder);
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  return false;
}

void _expectEnabled(WidgetTester tester, String key, bool enabled) {
  expect(
    _buttonEnabled(tester, key),
    enabled,
    reason: 'Button $key enabled state did not match $enabled.',
  );
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  expect(finder, findsOneWidget, reason: 'Missing widget $key.');
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

int _inboxCount(String databasePath) {
  final db = sqlite3.open(databasePath, mode: OpenMode.readOnly);
  try {
    return db.select('SELECT count(*) AS n FROM pairing_inbox').single['n']
        as int;
  } finally {
    db.close();
  }
}

String _hex(Uint8List bytes) =>
    bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();

bool _same32(Uint8List left, Uint8List right) {
  if (left.length != 32 || right.length != 32) return false;
  var difference = 0;
  for (var i = 0; i < 32; i++) {
    difference |= left[i] ^ right[i];
  }
  return difference == 0;
}

/// Reads newline-delimited UTF-8 and fixed-size binary coordination frames while
/// pumping the Flutter app under test.
final class _CoordReader {
  _CoordReader(this.socket) {
    socket.listen(
      (Uint8List data) => _incoming.addAll(data),
      onError: (Object error) => _error = error,
      onDone: () => _done = true,
    );
  }

  final Socket socket;
  final List<int> _incoming = <int>[];
  Object? _error;
  bool _done = false;

  Future<Uint8List> takeBytes(
    WidgetTester tester,
    int count, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    await _pumpUntil(
      tester,
      () {
        if (_error != null) fail('Coordination socket failed: $_error');
        if (_incoming.length >= count) return true;
        if (_done) fail('Coordination socket closed before $count bytes.');
        return false;
      },
      timeout: timeout,
      reason: 'Timed out waiting for $count coordination bytes.',
    );
    final bytes = Uint8List.fromList(_incoming.take(count).toList());
    _incoming.removeRange(0, count);
    return bytes;
  }

  Future<String> nextLine(
    WidgetTester tester, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    await _pumpUntil(
      tester,
      () {
        if (_error != null) fail('Coordination socket failed: $_error');
        if (_incoming.contains(10)) return true;
        if (_done) fail('Coordination socket closed before a line.');
        return false;
      },
      timeout: timeout,
      reason: 'Timed out waiting for a coordination line.',
    );
    final newline = _incoming.indexOf(10);
    final line = utf8.decode(_incoming.sublist(0, newline));
    _incoming.removeRange(0, newline + 1);
    return line;
  }
}

final class _HostRuntime implements PairingRuntime {
  _HostRuntime(this.inner);

  final NativePairingRuntime inner;
  ({String host, int port})? offer;
  PairingUiSession? hostSession;
  String? approvalId;
  String? lastRemoteOwner;

  @override
  Future<Uint8List> identityPublicKey() => inner.identityPublicKey();

  @override
  Future<({String host, int port})> startHosting({String? approvalId}) async {
    final value = await inner.startHosting(approvalId: approvalId);
    offer = value;
    return value;
  }

  @override
  Future<PairingUiSession> acceptHost() async {
    final session = await inner.acceptHost();
    hostSession = session;
    return session;
  }

  @override
  Future<PairingUiSession> join(String host, int port, {String? approvalId}) =>
      inner.join(host, port, approvalId: approvalId);

  @override
  Future<String> approve(
    PairingUiSession session,
    PersonId localPerson,
    String remoteOwnerId,
  ) async {
    final value = await inner.approve(session, localPerson, remoteOwnerId);
    approvalId = value;
    lastRemoteOwner = remoteOwnerId;
    return value;
  }

  @override
  Future<void> cancel() => inner.cancel();

  @override
  Future<void> revoke(String approvalId) => inner.revoke(approvalId);

  @override
  Future<void> clearLocalReset() => inner.clearLocalReset();

  @override
  Future<bool> syncNow(
    PairingUiSession session, {
    required bool host,
    required String approvalId,
    required PortableSnapshot snapshot,
  }) => inner.syncNow(
    session,
    host: host,
    approvalId: approvalId,
    snapshot: snapshot,
  );

  @override
  List<PairingApprovalSummary> approvals() => inner.approvals();

  @override
  int conflictsFor(PersonId person) => inner.conflictsFor(person);
}

final class _JoinRuntime implements PairingRuntime {
  _JoinRuntime(this.inner);

  final NativePairingRuntime inner;
  PairingUiSession? session;
  String? approvalId;
  String? lastRemoteOwner;

  @override
  Future<Uint8List> identityPublicKey() => inner.identityPublicKey();

  @override
  Future<({String host, int port})> startHosting({String? approvalId}) =>
      inner.startHosting(approvalId: approvalId);

  @override
  Future<PairingUiSession> acceptHost() => inner.acceptHost();

  @override
  Future<PairingUiSession> join(
    String host,
    int port, {
    String? approvalId,
  }) async {
    final value = await inner.join(host, port, approvalId: approvalId);
    session = value;
    return value;
  }

  @override
  Future<String> approve(
    PairingUiSession session,
    PersonId localPerson,
    String remoteOwnerId,
  ) async {
    final value = await inner.approve(session, localPerson, remoteOwnerId);
    approvalId = value;
    lastRemoteOwner = remoteOwnerId;
    return value;
  }

  @override
  Future<void> cancel() => inner.cancel();

  @override
  Future<void> revoke(String approvalId) => inner.revoke(approvalId);

  @override
  Future<void> clearLocalReset() => inner.clearLocalReset();

  @override
  Future<bool> syncNow(
    PairingUiSession session, {
    required bool host,
    required String approvalId,
    required PortableSnapshot snapshot,
  }) => inner.syncNow(
    session,
    host: host,
    approvalId: approvalId,
    snapshot: snapshot,
  );

  @override
  List<PairingApprovalSummary> approvals() => inner.approvals();

  @override
  int conflictsFor(PersonId person) => inner.conflictsFor(person);
}

final class _QueueScanner implements PairingQrScanner {
  final List<Uint8List> results = <Uint8List>[];

  @override
  Future<PairingQrScanResult> scan() async {
    if (results.isEmpty) {
      return const PairingQrScanResult(PairingQrScanStatus.cancelled);
    }
    return PairingQrScanResult(
      PairingQrScanStatus.scanned,
      results.removeAt(0),
    );
  }
}
