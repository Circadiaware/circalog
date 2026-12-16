import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/pairing/native_pairing.dart';
import 'package:circalog/data/pairing/pair_transport.dart';
import 'package:circalog/data/pairing/pairing_service.dart';
import 'package:circalog/data/reset_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../support/conflict_fixture.dart';
import '../support/fixtures.dart';
import '../support/temp_database.dart';

String? _libraryPath;

void main() {
  setUpAll(() {
    final override = Platform.environment['CIRCALOG_PAIRING_DLL'];
    if (override != null && File(override).existsSync()) {
      _libraryPath = override;
      return;
    }
    final local = File(
      '${Directory.current.path}/../../build/native_assets/windows/circalog_pairing.dll',
    );
    // Tests pass the compiled library explicitly through CIRCALOG_PAIRING_DLL.
    if (local.existsSync()) _libraryPath = local.path;
  });

  test('native XX exchange, reconnect, lost receipt and protected custody', () async {
    final library = _libraryPath;
    if (library == null) {
      fail('CIRCALOG_PAIRING_DLL must name the built native pairing library.');
    }
    final root = await Directory.systemTemp.createTemp(
      'circalog-native-pairing-',
    );
    final vaultHostDir = '${root.path}/host-vault';
    final vaultJoinDir = '${root.path}/join-vault';
    final vaultHost = NativePairingVault.open(
      vaultHostDir,
      libraryPath: library,
    );
    final vaultJoin = NativePairingVault.open(
      vaultJoinDir,
      libraryPath: library,
    );
    final hostIdentity = await vaultHost.identity();
    final joinIdentity = await vaultJoin.identity();
    expect(hostIdentity.handle, startsWith('key-'));
    expect(joinIdentity.handle, startsWith('key-'));
    expect(hostIdentity.handle, isNot(joinIdentity.handle));
    expect(hostIdentity.publicKey, hasLength(32));
    expect(joinIdentity.publicKey, hasLength(32));

    final protected = File('$vaultHostDir/identity.bin').readAsBytesSync();
    expect(protected.length, greaterThan(64));
    expect(_containsBytes(protected, hostIdentity.publicKey), isFalse);
    // A copied blob is unusable after a byte is changed.
    final corruptDir = Directory('${root.path}/corrupt-vault')..createSync();
    final corrupt = Uint8List.fromList(protected)
      ..[protected.length ~/ 2] ^= 0x40;
    File('${corruptDir.path}/identity.bin').writeAsBytesSync(corrupt);
    await expectLater(
      NativePairingVault.open(corruptDir.path, libraryPath: library).identity(),
      throwsA(isA<NativePairingException>()),
    );

    final hostDbPath = '${root.path}/laptop.sqlite';
    final joinDbPath = '${root.path}/phone.sqlite';
    var host = await SqliteStore.open(hostDbPath);
    var join = await SqliteStore.open(joinDbPath);
    addTearDown(() async {
      try {
        await host.close();
      } catch (_) {}
      try {
        await join.close();
      } catch (_) {}
      await removeDatabaseFiles(hostDbPath);
    });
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

    var pair = _Pair.inMemory();
    final handshake = await pair.connect(vaultHost, vaultJoin);
    final hostSession = handshake.$1;
    final joinSession = handshake.$2;
    expect(hostSession.handshakeHash, hasLength(32));
    expect(hostSession.handshakeHash, equals(joinSession.handshakeHash));
    // The intended phone compares the full binding locally; the laptop learns
    // the actual remote static from the same channel rather than a claim.
    expect(hostSession.remoteStaticKey, equals(joinIdentity.publicKey));
    expect(joinSession.remoteStaticKey, equals(hostIdentity.publicKey));
    expect(hostSession.localKeyHandle, hostIdentity.handle);
    expect(joinSession.localKeyHandle, joinIdentity.handle);
    final changed = Uint8List.fromList(hostSession.handshakeHash)..[31] ^= 1;
    expect(changed, isNot(equals(joinSession.handshakeHash)));

    final toJoin = host.pairing.recordApproval(
      owner: inezPerson().id,
      remoteOwner: leoPerson().id,
      remoteKey: hostSession.remoteStaticKey,
      keyHandle: hostSession.localKeyHandle,
    );
    final toHost = join.pairing.recordApproval(
      owner: leoPerson().id,
      remoteOwner: inezPerson().id,
      remoteKey: joinSession.remoteStaticKey,
      keyHandle: joinSession.localKeyHandle,
    );
    expect(
      await PairingService(host.pairing).sendNext(toJoin, hostSession),
      isFalse,
    );
    expect(pair.joinInbox.isEmpty, isTrue);
    hostSession.bindApproval(toJoin);
    joinSession.bindApproval(toHost);
    var sending = PairingService(host.pairing);
    var receiving = PairingService(join.pairing);
    expect(sending.queue(toJoin, snapshot), isNotEmpty);

    // Recipient commits, acknowledgement is lost, both apps reopen and reconnect.
    final pendingSend = sending.sendNext(toJoin, hostSession);
    final joinReceiver = NativePairingReceiver(joinSession);
    final droppedAck = await _receiveChange(
      pair.joinInbox,
      joinReceiver,
      toHost,
      receiving,
    );
    expect(droppedAck, isNotEmpty);
    pair.hostInbox.disconnect();
    expect(await pendingSend, isFalse);
    expect(sending.status(toJoin).pending, 1);
    expect(sending.status(toJoin).lastReceipt, isNull);
    expect((await join.history(leoPerson().id)).single.id, night.id);
    final revisionsBefore = _revisions(joinDbPath, night.id);
    expect(revisionsBefore, hasLength(2));
    await host.close();
    await join.close();
    host = await SqliteStore.open(hostDbPath);
    join = await SqliteStore.open(joinDbPath);
    sending = PairingService(host.pairing);
    receiving = PairingService(join.pairing);

    // Wrong pin fails at completion before any diary data can be sent.
    final wrongVault = NativePairingVault.open(
      '${root.path}/wrong-vault',
      libraryPath: library,
    );
    final wrongIdentity = await wrongVault.identity();
    final badPair = _Pair.inMemory();
    final wrongHost = NativePairSession.connect(
      vault: vaultHost,
      wire: badPair.hostWire,
      host: true,
      expectedRemote: wrongIdentity.publicKey,
    );
    final wrongJoin = NativePairSession.connect(
      vault: vaultJoin,
      wire: badPair.joinWire,
      host: false,
      expectedRemote: hostIdentity.publicKey,
    );
    await expectLater(wrongHost, throwsA(isA<NativePairingException>()));
    badPair.joinInbox.disconnect();
    await expectLater(wrongJoin, throwsA(isA<Object>()));
    await wrongVault.clear();

    // A fresh reconnect pins the actual learned keys and then resumes the same
    // recipient change. Tampering first must refuse without a commit.
    final tampered = _Pair.inMemory();
    final reconnect = await tampered.connect(
      vaultHost,
      vaultJoin,
      hostExpected: joinIdentity.publicKey,
      joinExpected: hostIdentity.publicKey,
    );
    reconnect.$1.bindApproval(toJoin);
    reconnect.$2.bindApproval(toHost);
    final rejectedSend = sending.sendNext(toJoin, reconnect.$1);
    final rejectedReceiver = NativePairingReceiver(reconnect.$2);
    final raw = await tampered.joinInbox.take();
    final tamperedBytes = Uint8List.fromList(raw!)..[raw.length ~/ 2] ^= 0x20;
    expect(raw, isNot(equals(snapshot.bytes)));
    expect(
      () => rejectedReceiver.receive(toHost, tamperedBytes, receiving),
      throwsA(isA<NativePairingException>()),
    );
    expect(sending.status(toJoin).pending, 1);
    expect(await join.history(leoPerson().id), hasLength(1));
    expect(_inboxCount(joinDbPath), 1);
    tampered.hostInbox.disconnect();
    tampered.joinInbox.disconnect();
    expect(await rejectedSend, isFalse);

    final retry = _Pair.inMemory();
    final resumed = await retry.connect(
      vaultHost,
      vaultJoin,
      hostExpected: joinIdentity.publicKey,
      joinExpected: hostIdentity.publicKey,
    );
    resumed.$1.bindApproval(toJoin);
    resumed.$2.bindApproval(toHost);
    final retrySend = sending.sendNext(toJoin, resumed.$1);
    final resumedReceiver = NativePairingReceiver(resumed.$2);
    final ack = await _receiveChange(
      retry.joinInbox,
      resumedReceiver,
      toHost,
      receiving,
    );
    await retry.joinWire.send(ack);
    expect(await retrySend, isTrue);
    expect(sending.status(toJoin).pending, 0);
    expect(sending.status(toJoin).lastReceipt, isNotNull);
    expect((await join.history(leoPerson().id)).single.id, night.id);
    expect(_revisions(joinDbPath, night.id), revisionsBefore);
    expect(await join.history(unpaired), isEmpty);
    expect(
      _containsBytes(
        host.exports.exportSnapshot(ExportScope.household).bytes,
        protected,
      ),
      isFalse,
    );
    expect(
      _containsBytes(File(hostDbPath).readAsBytesSync(), protected),
      isFalse,
    );
    expect(
      _containsBytes(File(joinDbPath).readAsBytesSync(), protected),
      isFalse,
    );

    // Disconnect/background closes the native session and refuses later sends.
    final disconnected = _Pair.inMemory();
    final closing = await disconnected.connect(
      vaultHost,
      vaultJoin,
      hostExpected: joinIdentity.publicKey,
      joinExpected: hostIdentity.publicKey,
    );
    closing.$1.bindApproval(toJoin);
    closing.$2.bindApproval(toHost);
    closing.$1.close();
    expect(closing.$1.isOpen, isFalse);
    expect(
      await closing.$1.sendChange((id: 'late', bytes: snapshot.bytes)),
      isNull,
    );
    expect(disconnected.joinInbox.isEmpty, isTrue);
    host.pairing.revoke(toJoin);
    final secondApproval = host.pairing.recordApproval(
      owner: inezPerson().id,
      remoteOwner: leoPerson().id,
      remoteKey: joinIdentity.publicKey,
      keyHandle: hostIdentity.handle,
    );
    sending.queue(secondApproval, snapshot);
    final stale = closing.$1;
    expect(await sending.sendNext(secondApproval, stale), isFalse);
    expect(disconnected.joinInbox.isEmpty, isTrue);

    // Revocation stops traffic and reset invalidates the recipient approval.
    final revoked = _Pair.inMemory();
    final live = await revoked.connect(
      vaultHost,
      vaultJoin,
      hostExpected: joinIdentity.publicKey,
      joinExpected: hostIdentity.publicKey,
    );
    live.$1.bindApproval(secondApproval);
    live.$2.bindApproval(toHost);
    host.pairing.revoke(secondApproval);
    expect(await sending.sendNext(secondApproval, live.$1), isFalse);
    expect(revoked.joinInbox.isEmpty, isTrue);
    join.reset.review(ResetPersonOnDevice(leoPerson().id)).confirm();
    expect(join.pairing.pending(toHost), isEmpty);

    // Clearing the DPAPI identity removes the old key binding; fresh use gets
    // a new library-generated key and cannot match the old local handle.
    await vaultHost.clear();
    expect(File('$vaultHostDir/identity.bin').existsSync(), isFalse);
    final freshIdentity = await NativePairingVault.open(
      vaultHostDir,
      libraryPath: library,
    ).identity();
    expect(freshIdentity.handle, isNot(hostIdentity.handle));
    expect(freshIdentity.publicKey, isNot(equals(hostIdentity.publicKey)));
  });
}

Future<Uint8List> _receiveChange(
  _Inbox inbox,
  NativePairingReceiver receiver,
  String approval,
  PairingService service,
) async {
  while (true) {
    final cipher = await inbox.take();
    expect(cipher, isNotNull);
    final ack = receiver.receive(approval, cipher!, service);
    if (ack != null) return ack;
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

bool _containsBytes(List<int> haystack, List<int> needle) {
  if (needle.isEmpty) return true;
  for (var start = 0; start + needle.length <= haystack.length; start++) {
    var equal = true;
    for (var offset = 0; offset < needle.length; offset++) {
      if (haystack[start + offset] != needle[offset]) {
        equal = false;
        break;
      }
    }
    if (equal) return true;
  }
  return false;
}

final class _Inbox {
  final _items = <Uint8List>[];
  final _waiters = <Completer<Uint8List?>>[];
  bool _closed = false;

  bool get isEmpty => _items.isEmpty;

  Future<void> add(Uint8List message) async {
    if (_closed) throw StateError('Pairing link closed.');
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete(message);
    } else {
      _items.add(message);
    }
  }

  Future<Uint8List?> take() {
    if (_items.isNotEmpty) return Future.value(_items.removeAt(0));
    if (_closed) return Future.value(null);
    final waiter = Completer<Uint8List?>();
    _waiters.add(waiter);
    return waiter.future;
  }

  void disconnect() {
    _closed = true;
    _items.clear();
    for (final waiter in _waiters) {
      if (!waiter.isCompleted) waiter.complete(null);
    }
    _waiters.clear();
  }
}

final class _MemoryWire implements PairDuplex {
  _MemoryWire(this.outbox, this.inbox);
  final _Inbox outbox;
  final _Inbox inbox;
  @override
  Future<void> send(Uint8List ciphertext) => outbox.add(ciphertext);
  @override
  Future<Uint8List?> receive() => inbox.take();

  @override
  void close() {
    outbox.disconnect();
    inbox.disconnect();
  }
}

final class _Pair {
  _Pair(this.hostWire, this.joinWire, this.hostInbox, this.joinInbox);
  final _MemoryWire hostWire, joinWire;
  final _Inbox hostInbox, joinInbox;
  factory _Pair.inMemory() {
    final hostInbox = _Inbox();
    final joinInbox = _Inbox();
    return _Pair(
      _MemoryWire(joinInbox, hostInbox),
      _MemoryWire(hostInbox, joinInbox),
      hostInbox,
      joinInbox,
    );
  }
  Future<(NativePairSession, NativePairSession)> connect(
    NativePairingVault host,
    NativePairingVault join, {
    Uint8List? hostExpected,
    Uint8List? joinExpected,
  }) async {
    final hostFuture = NativePairSession.connect(
      vault: host,
      wire: hostWire,
      host: true,
      expectedRemote: hostExpected,
    );
    final joinFuture = NativePairSession.connect(
      vault: join,
      wire: joinWire,
      host: false,
      expectedRemote: joinExpected,
    );
    return (await hostFuture, await joinFuture);
  }
}
