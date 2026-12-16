import 'dart:io';
import 'dart:typed_data';

import '../../domain/ids.dart';
import '../export_service.dart';
import '../sqlite_store.dart';
import 'native_pairing.dart';
import 'pair_transport.dart';
import 'pairing_runtime.dart';
import 'pairing_service.dart';
import 'socket_pair_transport.dart';

/// Production Windows runtime behind the pairing screen. The vault and Snow
/// library are the native implementation accepted in the pairing checkpoint.
final class NativePairingRuntime implements PairingRuntime {
  NativePairingRuntime({required this.store, required this.vault});

  final SqliteStore store;
  final NativePairingVault vault;
  PairSocketListener? _listener;
  String? _listenerApproval;
  final Set<NativePairSession> _liveSessions = <NativePairSession>{};

  ({
    PersonId owner,
    PersonId remoteOwner,
    Uint8List remoteKey,
    String keyHandle,
  })
  _resumePeer(String approvalId) {
    final peer = store.pairing.resumePeer(approvalId);
    if (peer == null) {
      throw StateError('The approved pairing is no longer active.');
    }
    return peer;
  }

  void _track(NativePairSession session) {
    _liveSessions.removeWhere((item) => !item.isOpen);
    _liveSessions.add(session);
  }

  Future<NativePairSession> _connectResumed({
    required PairDuplex wire,
    required bool host,
    required String approvalId,
  }) async {
    final peer = _resumePeer(approvalId);
    final session = await NativePairSession.connect(
      vault: vault,
      wire: wire,
      host: host,
      expectedRemote: peer.remoteKey,
    );
    try {
      if (session.localKeyHandle != peer.keyHandle ||
          !_same32(session.remoteStaticKey, peer.remoteKey)) {
        throw StateError(
          'The saved pairing identity or pin no longer matches.',
        );
      }
      session.bindApproval(approvalId);
      _track(session);
      return session;
    } catch (_) {
      session.close();
      rethrow;
    }
  }

  @override
  Future<Uint8List> identityPublicKey() async =>
      (await vault.identity()).publicKey;

  @override
  Future<({String host, int port})> startHosting({String? approvalId}) async {
    if (approvalId != null) _resumePeer(approvalId);
    await cancel();
    final listener = await PairSocketListener.bind(
      address: InternetAddress.anyIPv4,
      port: 0,
    );
    _listener = listener;
    _listenerApproval = approvalId;
    var host = '127.0.0.1';
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          if (!address.isLoopback && !address.isLinkLocal) {
            host = address.address;
            break;
          }
        }
        if (host != '127.0.0.1') break;
      }
    } catch (_) {
      // The displayed address is only a rendezvous hint; Noise authenticates
      // the peer and the explicit QR confirmation before approval.
    }
    return (host: host, port: listener.port);
  }

  @override
  Future<PairingUiSession> acceptHost() async {
    final listener = _listener;
    final approvalId = _listenerApproval;
    if (listener == null) throw StateError('No pairing invitation is open.');
    _listener = null;
    _listenerApproval = null;
    final wire = await listener.accept();
    try {
      if (wire.isClosed) {
        throw StateError('Pairing invitation was closed.');
      }
      final session = approvalId == null
          ? await NativePairSession.connect(
              vault: vault,
              wire: wire,
              host: true,
            )
          : await _connectResumed(
              wire: wire,
              host: true,
              approvalId: approvalId,
            );
      _track(session);
      return session;
    } catch (_) {
      wire.close();
      rethrow;
    }
  }

  @override
  Future<PairingUiSession> join(
    String host,
    int port, {
    String? approvalId,
  }) async {
    if (approvalId != null) _resumePeer(approvalId);
    await cancel();
    final wire = await PairSocketDuplex.connect(host, port);
    try {
      final session = approvalId == null
          ? await NativePairSession.connect(
              vault: vault,
              wire: wire,
              host: false,
            )
          : await _connectResumed(
              wire: wire,
              host: false,
              approvalId: approvalId,
            );
      _track(session);
      return session;
    } catch (_) {
      wire.close();
      rethrow;
    }
  }

  @override
  Future<String> approve(
    PairingUiSession session,
    PersonId localPerson,
    String remoteOwnerId,
  ) async {
    await session.confirmApproval();
    final id = store.pairing.recordApproval(
      owner: localPerson,
      remoteOwner: PersonId(remoteOwnerId),
      remoteKey: session.remoteStaticKey,
      keyHandle: session.localKeyHandle,
    );
    session.bindApproval(id);
    return id;
  }

  @override
  Future<void> cancel() async {
    final listener = _listener;
    _listener = null;
    _listenerApproval = null;
    if (listener != null) await listener.close();
  }

  @override
  Future<void> revoke(String approvalId) async {
    final oldHandle = store.pairing.revoke(approvalId);
    if (oldHandle == null) {
      throw StateError('The approval is no longer active.');
    }
    for (final session in _liveSessions.toList()) {
      if (session.approvalId == approvalId || !session.isOpen) {
        session.close();
        _liveSessions.remove(session);
      }
    }
    if (!store.pairing.hasActiveApprovals) {
      for (final session in _liveSessions.toList()) {
        session.close();
      }
      _liveSessions.clear();
      await vault.clear();
    }
  }

  @override
  Future<void> clearLocalReset() async {
    await cancel();
    for (final session in _liveSessions.toList()) {
      session.close();
    }
    _liveSessions.clear();
    for (final row in store.pairing.approvals()) {
      if (row.active) store.pairing.revoke(row.id);
    }
    await vault.clear();
  }

  static bool _same32(Uint8List left, Uint8List right) {
    if (left.length != 32 || right.length != 32) return false;
    var difference = 0;
    for (var index = 0; index < 32; index++) {
      difference |= left[index] ^ right[index];
    }
    return difference == 0;
  }

  @override
  Future<bool> syncNow(
    PairingUiSession session, {
    required bool host,
    required String approvalId,
    required PortableSnapshot snapshot,
  }) async {
    final native = session as NativePairSession;
    final service = PairingService(store.pairing);
    // One durable snapshot is queued per request; an earlier pending change
    // remains at the head until its own recipient receipt arrives.
    if (store.pairing.pending(approvalId).isEmpty) {
      service.queue(approvalId, snapshot);
    }
    if (host) {
      final sent = await service.sendNext(approvalId, session);
      final received = await _receiveOne(native, service, approvalId);
      return sent && received;
    }
    final received = await _receiveOne(native, service, approvalId);
    final sent = await service.sendNext(approvalId, session);
    return received && sent;
  }

  Future<bool> _receiveOne(
    NativePairSession session,
    PairingService service,
    String approvalId,
  ) async {
    final receiver = NativePairingReceiver(session);
    while (true) {
      final ciphertext = await session.receiveCiphertext();
      if (ciphertext == null) return false;
      final receipt = receiver.receive(approvalId, ciphertext, service);
      if (receipt != null) {
        await session.sendCiphertext(receipt);
        return true;
      }
    }
  }

  @override
  List<PairingApprovalSummary> approvals() => [
    for (final row in store.pairing.approvals())
      PairingApprovalSummary(
        id: row.id,
        localPerson: PersonId(row.personId),
        localName: row.localName,
        remoteOwner: row.remoteOwner,
        pending: row.pending,
        lastReceipt: row.lastReceipt,
        active: row.active,
      ),
  ];

  @override
  int conflictsFor(PersonId person) => store.imports.conflicts
      .where((difference) => difference.owner == person.value)
      .length;
}
