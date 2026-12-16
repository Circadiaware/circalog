import 'dart:io';
import 'dart:typed_data';

import 'package:circalog/data/pairing/native_pairing.dart';
import 'package:circalog/data/pairing/pairing_service.dart';
import 'package:circalog/data/pairing/socket_pair_transport.dart';
import 'package:circalog/data/reset_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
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
