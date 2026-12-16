import 'dart:io';
import 'dart:typed_data';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/pairing/native_pairing.dart';
import 'package:circalog/data/pairing/native_pairing_runtime.dart';
import 'package:circalog/data/pairing/pairing_reset.dart';
import 'package:circalog/data/pairing/pairing_service.dart';
import 'package:circalog/data/pairing/socket_pair_transport.dart';
import 'package:circalog/data/reset_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/operation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../support/conflict_fixture.dart';
import '../support/fixtures.dart';
import '../support/temp_database.dart';

String? _library;

void main() {
  setUpAll(() {
    final path = Platform.environment['CIRCALOG_PAIRING_DLL'];
    if (path != null && File(path).existsSync()) _library = path;
  });

  test('native Noise exchange over loopback TCP survives lost receipt and reconnect', () async {
    final library = _library;
    if (library == null) {
      fail('CIRCALOG_PAIRING_DLL must name the built native library.');
    }
    final root = await Directory.systemTemp.createTemp(
      'circalog-socket-pairing-',
    );
    final hostPath = '${root.path}/host.sqlite';
    final joinPath = '${root.path}/join.sqlite';
    var host = await SqliteStore.open(hostPath);
    var join = await SqliteStore.open(joinPath);
    addTearDown(() async {
      for (final entry in [host, join]) {
        try {
          await entry.close();
        } catch (_) {}
      }
      await removeDatabaseFiles(hostPath);
    });
    final vaultHost = NativePairingVault.open(
      '${root.path}/host-vault',
      libraryPath: library,
    );
    final vaultJoin = NativePairingVault.open(
      '${root.path}/join-vault',
      libraryPath: library,
    );
    final hostIdentity = await vaultHost.identity();
    final joinIdentity = await vaultJoin.identity();
    for (final diary in [host, join]) {
      await diary.createPerson(inezPerson());
      await diary.createPerson(leoPerson());
      await diary.ensureDefaultTypes();
    }
    final unpaired = join.reset
        .review(ResetPersonOnDevice(inezPerson().id))
        .confirm()!
        .id;
    final night = await fridayNight(host);
    final snapshot = personFile(host);

    final first = await _LoopbackPair.open(vaultHost, vaultJoin);
    var sending = PairingService(host.pairing);
    var receiving = PairingService(join.pairing);
    final toJoin = host.pairing.recordApproval(
      owner: inezPerson().id,
      remoteOwner: leoPerson().id,
      remoteKey: first.host.remoteStaticKey,
      keyHandle: first.host.localKeyHandle,
    );
    final toHost = join.pairing.recordApproval(
      owner: leoPerson().id,
      remoteOwner: inezPerson().id,
      remoteKey: first.join.remoteStaticKey,
      keyHandle: first.join.localKeyHandle,
    );
    expect(first.host.handshakeHash, equals(first.join.handshakeHash));
    expect(first.host.handshakeHash, hasLength(32));
    expect(first.host.remoteStaticKey, equals(joinIdentity.publicKey));
    expect(first.join.remoteStaticKey, equals(hostIdentity.publicKey));
    final profiles = await Future.wait([
      first.host.exchangeProfile(inezPerson().id.value),
      first.join.exchangeProfile(leoPerson().id.value),
    ]);
    expect(profiles, [leoPerson().id.value, inezPerson().id.value]);
    await Future.wait([
      first.host.confirmApproval(),
      first.join.confirmApproval(),
    ]);
    first.host.bindApproval(toJoin);
    first.join.bindApproval(toHost);
    sending.queue(toJoin, snapshot);

    // The recipient commits over the real socket, then the client disappears
    // before its encrypted receipt reaches the laptop.
    final pending = sending.sendNext(toJoin, first.host);
    final droppedReceiver = NativePairingReceiver(first.join);
    Uint8List? droppedAck;
    while (droppedAck == null) {
      final frame = await first.clientWire.receive();
      expect(frame, isNotNull);
      droppedAck = droppedReceiver.receive(toHost, frame!, receiving);
    }
    expect(droppedAck, isNotEmpty);
    first.clientWire.close();
    expect(await pending, isFalse);
    expect(sending.status(toJoin).pending, 1);
    expect(sending.status(toJoin).lastReceipt, isNull);
    expect((await join.history(leoPerson().id)).single.id, night.id);
    expect(await join.history(unpaired), isEmpty);
    final revisionsBefore = _revisions(joinPath, night.id);
    expect(revisionsBefore, hasLength(2));
    expect(_inboxCount(joinPath), 1);
    first.close();
    await host.close();
    await join.close();
    host = await SqliteStore.open(hostPath);
    join = await SqliteStore.open(joinPath);
    sending = PairingService(host.pairing);
    receiving = PairingService(join.pairing);

    // A new TCP connection plus a fresh XX session must match the stored
    // remote static pins and resume the same queued change.
    final second = await _LoopbackPair.open(
      vaultHost,
      vaultJoin,
      hostExpected: joinIdentity.publicKey,
      joinExpected: hostIdentity.publicKey,
    );
    second.host.bindApproval(toJoin);
    second.join.bindApproval(toHost);
    final retry = sending.sendNext(toJoin, second.host);
    final resumedReceiver = NativePairingReceiver(second.join);
    while (true) {
      final frame = await second.clientWire.receive();
      expect(frame, isNotNull);
      final ack = resumedReceiver.receive(toHost, frame!, receiving);
      if (ack != null) {
        await second.clientWire.send(ack);
        break;
      }
    }
    expect(await retry, isTrue);
    expect(sending.status(toJoin).pending, 0);
    expect(sending.status(toJoin).lastReceipt, isNotNull);
    expect((await join.history(leoPerson().id)).single.id, night.id);
    expect(_revisions(joinPath, night.id), revisionsBefore);
    expect(_inboxCount(joinPath), 1);

    // Closing the live session rejects any later frame without opening a new
    // network attempt. The peer side observes the same closed native state.
    second.host.close();
    expect(second.host.isOpen, isFalse);
    expect(
      await second.host.sendChange((id: 'late', bytes: snapshot.bytes)),
      isNull,
    );
    second.join.close();
    expect(second.join.isOpen, isFalse);
    second.close();

    // A bounded receiver refuses an oversized fragment stream before it can
    // grow without limit and closes the authenticated session.
    final bounded = await _LoopbackPair.open(
      vaultHost,
      vaultJoin,
      hostExpected: joinIdentity.publicKey,
      joinExpected: hostIdentity.publicKey,
    );
    bounded.host.bindApproval(toJoin);
    bounded.join.bindApproval(toHost);
    final boundedService = PairingService(host.pairing);
    boundedService.queue(toJoin, snapshot);
    final overflowSend = boundedService.sendNext(toJoin, bounded.host);
    final firstFrame = await bounded.clientWire.receive();
    expect(firstFrame, isNotNull);
    final boundedReceiver = NativePairingReceiver(
      bounded.join,
      maxEnvelopeBytes: 64,
    );
    expect(
      () => boundedReceiver.receive(toHost, firstFrame!, receiving),
      throwsA(isA<FormatException>()),
    );
    expect(bounded.join.isOpen, isFalse);
    bounded.close();
    expect(await overflowSend, isFalse);
  });

  test('production runtime reconnect resumes saved approval, retries lost ack and clears vault', () async {
    final library = _library;
    if (library == null) {
      fail('CIRCALOG_PAIRING_DLL must name the built native library.');
    }
    final root = await Directory.systemTemp.createTemp(
      'circalog-runtime-reconnect-',
    );
    final hostPath = '${root.path}/host.sqlite';
    final joinPath = '${root.path}/join.sqlite';
    final hostVaultDir = '${root.path}/host-vault';
    final joinVaultDir = '${root.path}/join-vault';
    var host = await SqliteStore.open(hostPath);
    var join = await SqliteStore.open(joinPath);
    addTearDown(() async {
      for (final entry in [host, join]) {
        try {
          await entry.close();
        } catch (_) {}
      }
      await removeDatabaseFiles(hostPath);
    });
    await host.ensureDefaultTypes();
    final hostEvent = await fridayNight(host);
    await join.ensureDefaultTypes();
    final leo = await join.createPerson(leoPerson());
    final joinEvent = (await join.apply(
      CreateEvent(
        operationId: const OperationId('runtime-phone-event'),
        personId: leo.id,
        requestedAt: fixedEnd.utc,
        typeId: sleepType().id,
        start: fridayOriginal,
        end: fixedEnd,
      ),
    ) as Committed).event;
    var hostRuntime = NativePairingRuntime(
      store: host,
      vault: NativePairingVault.open(hostVaultDir, libraryPath: library),
    );
    var joinRuntime = NativePairingRuntime(
      store: join,
      vault: NativePairingVault.open(joinVaultDir, libraryPath: library),
    );

    final offer = await hostRuntime.startHosting();
    final accepting = hostRuntime.acceptHost();
    final joinSession = await joinRuntime.join('127.0.0.1', offer.port);
    final hostSession = await accepting;
    final profiles = await Future.wait([
      hostSession.exchangeProfile(inezPerson().id.value),
      joinSession.exchangeProfile(leoPerson().id.value),
    ]);
    expect(profiles, [leoPerson().id.value, inezPerson().id.value]);
    final approved = await Future.wait([
      hostRuntime.approve(hostSession, inezPerson().id, leoPerson().id.value),
      joinRuntime.approve(joinSession, leoPerson().id, inezPerson().id.value),
    ]);
    final hostApproval = approved[0];
    final joinApproval = approved[1];
    expect(hostApproval, isNotEmpty);
    expect(joinApproval, isNotEmpty);

    // Recipient commits the first snapshot over the real socket; the
    // acknowledgement is dropped before reaching the laptop.
    final sending = PairingService(host.pairing);
    final receiving = PairingService(join.pairing);
    final firstSnapshot = host.exports.exportSnapshot(
      ExportScope.person,
      personId: inezPerson().id,
    );
    sending.queue(hostApproval, firstSnapshot);
    final pendingSend = sending.sendNext(
      hostApproval,
      hostSession as NativePairSession,
    );
    final droppedReceiver = NativePairingReceiver(
      joinSession as NativePairSession,
    );
    Uint8List? droppedAck;
    while (droppedAck == null) {
      final frame = await joinSession.receiveCiphertext();
      expect(frame, isNotNull);
      droppedAck = droppedReceiver.receive(joinApproval, frame!, receiving);
    }
    expect(droppedAck, isNotEmpty);
    joinSession.close();
    expect(await pendingSend, isFalse);
    expect(host.pairing.status(hostApproval).pending, 1);
    expect(host.pairing.status(hostApproval).lastReceipt, isNull);
    expect((await join.history(leoPerson().id)), hasLength(2));
    final revisionsBefore = _revisions(joinPath, hostEvent.id);
    expect(revisionsBefore, hasLength(2));
    expect(_inboxCount(joinPath), 1);
    hostSession.close();

    // Reopen both stores and vaults as after an app restart, then resume the
    // same approval IDs and pins. No new approval or QR enrollment is made.
    await host.close();
    await join.close();
    host = await SqliteStore.open(hostPath);
    join = await SqliteStore.open(joinPath);
    hostRuntime = NativePairingRuntime(
      store: host,
      vault: NativePairingVault.open(hostVaultDir, libraryPath: library),
    );
    joinRuntime = NativePairingRuntime(
      store: join,
      vault: NativePairingVault.open(joinVaultDir, libraryPath: library),
    );
    final resumeOffer = await hostRuntime.startHosting(
      approvalId: hostApproval,
    );
    final resumeAccept = hostRuntime.acceptHost();
    final resumedJoin = await joinRuntime.join(
      '127.0.0.1',
      resumeOffer.port,
      approvalId: joinApproval,
    );
    final resumedHost = await resumeAccept;
    expect(resumedHost.approvalId, hostApproval);
    expect(resumedJoin.approvalId, joinApproval);
    final resumedProfiles = await Future.wait([
      resumedHost.exchangeProfile(inezPerson().id.value),
      resumedJoin.exchangeProfile(leoPerson().id.value),
    ]);
    expect(resumedProfiles, [leoPerson().id.value, inezPerson().id.value]);
    final retried = await Future.wait([
      hostRuntime.syncNow(
        resumedHost,
        host: true,
        approvalId: hostApproval,
        snapshot: host.exports.exportSnapshot(
          ExportScope.person,
          personId: inezPerson().id,
        ),
      ),
      joinRuntime.syncNow(
        resumedJoin,
        host: false,
        approvalId: joinApproval,
        snapshot: join.exports.exportSnapshot(
          ExportScope.person,
          personId: leoPerson().id,
        ),
      ),
    ]);
    expect(retried, [true, true]);
    expect(host.pairing.status(hostApproval).pending, 0);
    expect(host.pairing.status(hostApproval).lastReceipt, isNotNull);
    expect(
      host.pairing
          .approvals()
          .where((row) => row.id == hostApproval)
          .single
          .active,
      isTrue,
    );
    expect(
      join.pairing
          .approvals()
          .where((row) => row.id == joinApproval)
          .single
          .active,
      isTrue,
    );
    final joinHistory = await join.history(leoPerson().id);
    expect(
      joinHistory.where((event) => event.id == hostEvent.id),
      hasLength(1),
    );
    expect(joinHistory.map((event) => event.id), contains(joinEvent.id));
    expect(_revisions(joinPath, hostEvent.id), revisionsBefore);
    expect(_inboxCount(joinPath), 1);
    final hostHistory = await host.history(inezPerson().id);
    expect(hostHistory.map((event) => event.id), contains(hostEvent.id));
    expect(hostHistory.map((event) => event.id), contains(joinEvent.id));

    // A different join identity cannot resume against the saved pin.
    final wrongRuntime = NativePairingRuntime(
      store: join,
      vault: NativePairingVault.open(
        '${root.path}/wrong-vault',
        libraryPath: library,
      ),
    );
    final mismatchOffer = await hostRuntime.startHosting(
      approvalId: hostApproval,
    );
    final mismatch = await Future.wait([
      hostRuntime.acceptHost().then<Object?>((session) {
        session.close();
        return null;
      }, onError: (Object error) => error),
      wrongRuntime
          .join('127.0.0.1', mismatchOffer.port, approvalId: joinApproval)
          .then<Object?>((session) {
            session.close();
            return null;
          }, onError: (Object error) => error),
    ]);
    expect(mismatch[0], isA<Object>());
    expect(mismatch[1], isA<Object>());
    wrongRuntime.cancel();

    // Unpair revokes trust, closes the live resumed session and removes the
    // last approval's DPAPI identity. A stale approval cannot reconnect.
    final hostIdentity = await hostRuntime.identityPublicKey();
    await hostRuntime.revoke(hostApproval);
    expect(resumedHost.isOpen, isFalse);
    expect(File('$hostVaultDir/identity.bin').existsSync(), isFalse);
    expect(host.pairing.status(hostApproval).pending, 0);
    expect(
      host.pairing
          .approvals()
          .where((row) => row.id == hostApproval)
          .single
          .active,
      isFalse,
    );
    expect(
      hostRuntime.startHosting(approvalId: hostApproval),
      throwsA(isA<StateError>()),
    );
    expect(
      hostRuntime.join('127.0.0.1', 1, approvalId: hostApproval),
      throwsA(isA<StateError>()),
    );
    final freshIdentity = await NativePairingVault.open(
      hostVaultDir,
      libraryPath: library,
    ).identity();
    expect(freshIdentity.publicKey, isNot(equals(hostIdentity)));
    // Production reset helper removes the DPAPI blob and fresh identity.
    await clearDefaultPairingVault(
      directory: hostVaultDir,
      libraryPath: library,
    );
    expect(File('$hostVaultDir/identity.bin').existsSync(), isFalse);
    // Full-reset runtime hook closes sessions/trust and clears its vault.
    await joinRuntime.clearLocalReset();
    expect(resumedJoin.isOpen, isFalse);
    expect(File('$joinVaultDir/identity.bin').existsSync(), isFalse);
    expect(
      join.pairing
          .approvals()
          .where((row) => row.id == joinApproval)
          .single
          .active,
      isFalse,
    );
  });
}

final class _LoopbackPair {
  _LoopbackPair(this.hostWire, this.clientWire, this.host, this.join);

  final PairSocketDuplex hostWire, clientWire;
  final NativePairSession host, join;
  bool _closed = false;

  static Future<_LoopbackPair> open(
    NativePairingVault hostVault,
    NativePairingVault joinVault, {
    Uint8List? hostExpected,
    Uint8List? joinExpected,
  }) async {
    final listener = await PairSocketListener.bind(
      address: InternetAddress.loopbackIPv4,
      port: 0,
    );
    final clientFuture = PairSocketDuplex.connect('127.0.0.1', listener.port);
    final hostWire = await listener.accept();
    final clientWire = await clientFuture;
    final hostFuture = NativePairSession.connect(
      vault: hostVault,
      wire: hostWire,
      host: true,
      expectedRemote: hostExpected,
    );
    final joinFuture = NativePairSession.connect(
      vault: joinVault,
      wire: clientWire,
      host: false,
      expectedRemote: joinExpected,
    );
    return _LoopbackPair(
      hostWire,
      clientWire,
      await hostFuture,
      await joinFuture,
    );
  }

  void close() {
    if (_closed) return;
    _closed = true;
    host.close();
    join.close();
    hostWire.close();
    clientWire.close();
  }
}

int _inboxCount(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return db.select('SELECT count(*) AS n FROM pairing_inbox').single['n']
        as int;
  } finally {
    db.close();
  }
}

List<String> _revisions(String path, EventId event) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return [
      for (final row in db.select(
        'SELECT revision_id FROM event_revisions WHERE event_id=? ORDER BY revision_id',
        [event.value],
      ))
        row['revision_id'] as String,
    ];
  } finally {
    db.close();
  }
}
