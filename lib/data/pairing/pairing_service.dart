import '../export_service.dart';
import 'pair_transport.dart';
import 'pairing_store.dart';

/// Transfers approved diary snapshots over a live, already verified channel.
/// A lost connection leaves the same payload and receipt ID queued for retry.
final class PairingService {
  PairingService(this._store);

  final PairingStore _store;

  String queue(String approval, PortableSnapshot snapshot) =>
      _store.queueSnapshot(approval, snapshot);

  PairingStatus status(String approval) => _store.status(approval);

  Future<bool> sendNext(String approval, PairSession session) async {
    final next = _store.nextFor(approval, session);
    if (next == null || !_store.authorizes(approval, session)) return false;
    final receipt = await session.sendChange((
      id: next.id,
      bytes: next.snapshot.bytes,
    ));
    if (receipt != next.id) return false;
    return _store.acknowledge(approval, next.id, session);
  }

  /// Only returns a receipt after the authorized merge and inbox entry commit.
  /// A disconnected or revoked channel cannot fetch a receipt for an old ID.
  String? receive(String approval, PairSession session, PairChange change) {
    if (!_store.authorizes(approval, session) || change.id.trim().isEmpty) {
      return null;
    }
    return _store.receivePaired(approval, session, change) &&
            _store.authorizes(approval, session)
        ? change.id
        : null;
  }
}
