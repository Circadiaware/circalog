import 'dart:io';
import 'dart:typed_data';

import '../../domain/ids.dart';
import '../export_service.dart';
import '../sqlite_store.dart';
import 'native_pairing.dart';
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

  @override
  Future<Uint8List> identityPublicKey() async =>
      (await vault.identity()).publicKey;

  @override
  Future<({String host, int port})> startHosting() async {
    await cancel();
    final listener = await PairSocketListener.bind(
      address: InternetAddress.anyIPv4,
      port: 0,
    );
    _listener = listener;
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
    if (listener == null) throw StateError('No pairing invitation is open.');
    _listener = null;
    final wire = await listener.accept();
    if (!wire.isClosed) {
      return NativePairSession.connect(vault: vault, wire: wire, host: true);
    }
    throw StateError('Pairing invitation was closed.');
  }

  @override
  Future<PairingUiSession> join(String host, int port) async {
    await cancel();
    final wire = await PairSocketDuplex.connect(host, port);
    return NativePairSession.connect(vault: vault, wire: wire, host: false);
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
    if (listener != null) await listener.close();
  }

  @override
  void revoke(String approvalId) {
    store.pairing.revoke(approvalId);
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
