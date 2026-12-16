import 'dart:typed_data';

import '../../domain/ids.dart';
import '../export_service.dart';

final class PairingApprovalSummary {
  const PairingApprovalSummary({
    required this.id,
    required this.localPerson,
    required this.localName,
    required this.remoteOwner,
    required this.pending,
    required this.lastReceipt,
    required this.active,
  });

  final String id;
  final PersonId localPerson;
  final String localName;
  final String remoteOwner;
  final int pending;
  final DateTime? lastReceipt;
  final bool active;
}

/// The approved live session used by the pairing screen. All control and
/// receipt traffic travels inside the native authenticated Noise channel.
abstract interface class PairingUiSession {
  bool get isOpen;
  String get approvalId;
  String get localKeyHandle;
  Uint8List get remoteStaticKey;
  Uint8List get handshakeHash;
  Future<String> exchangeProfile(String profileId);
  Future<void> confirmApproval();
  void bindApproval(String approvalId);
  void close();
  Future<void> sendCiphertext(Uint8List ciphertext);
  Future<Uint8List?> receiveCiphertext();
}

abstract interface class PairingRuntime {
  Future<Uint8List> identityPublicKey();

  /// Opens a local listener. Passing [approvalId] prepares a verified resume
  /// using that active approval's stored remote pin instead of new enrollment.
  Future<({String host, int port})> startHosting({String? approvalId});
  Future<PairingUiSession> acceptHost();

  /// Connects to a host. Passing [approvalId] resumes that active approval
  /// with its stored pin and binds the returned session to the same ID.
  Future<PairingUiSession> join(String host, int port, {String? approvalId});
  Future<String> approve(
    PairingUiSession session,
    PersonId localPerson,
    String remoteOwnerId,
  );
  Future<void> cancel();

  /// Revokes one approval, closes its live sessions and removes the shared
  /// vault identity once no active approvals remain.
  Future<void> revoke(String approvalId);

  /// Closes local pairing sessions/trust and clears the protected identity.
  Future<void> clearLocalReset();
  Future<bool> syncNow(
    PairingUiSession session, {
    required bool host,
    required String approvalId,
    required PortableSnapshot snapshot,
  });
  List<PairingApprovalSummary> approvals();
  int conflictsFor(PersonId person);
}
