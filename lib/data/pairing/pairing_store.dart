import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../domain/ids.dart';
import '../export_service.dart';

typedef PendingPairChange = ({String id, PortableSnapshot snapshot});

/// Local persistence for one explicitly approved recipient and diary mapping.
/// The pairing service owns enrollment, session authentication and key custody;
/// this store never receives a private key or grants a connection authority.
final class PairingStore {
  PairingStore(this._db);

  final Database _db;

  /// Called after both devices approve and the identity is protected at rest.
  /// A new approval ID never inherits an earlier approval's pending messages.
  String recordApproval({
    required PersonId owner,
    required PersonId remoteOwner,
    required Uint8List remoteKey,
    required String keyHandle,
  }) {
    if (remoteKey.length != 32 ||
        keyHandle.isEmpty ||
        remoteOwner.value.isEmpty) {
      throw ArgumentError(
        'An approval needs a peer key, protected handle and owner',
      );
    }
    final id = newId();
    _db.execute('INSERT INTO pairing_peers VALUES (?, ?, ?, ?, ?)', [
      id,
      owner.value,
      remoteOwner.value,
      remoteKey,
      keyHandle,
    ]);
    return id;
  }

  void enqueue(String approval, String change, PortableSnapshot snapshot) {
    transaction(_db, () {
      final peer = _active(approval);
      if (peer == null) throw StateError('The recipient is no longer paired');
      _requireOwner(snapshot, peer['person_id'] as String);
      _db.execute(
        '''
        INSERT INTO pairing_outbox VALUES (?, ?, ?)
        ON CONFLICT(peer_id, change_id) DO NOTHING
      ''',
        [approval, change, snapshot.bytes],
      );
      if (_db.updatedRows == 0 &&
          _db
              .select(
                '''
            SELECT 1 FROM pairing_outbox
            WHERE peer_id=? AND change_id=? AND payload=?
          ''',
                [approval, change, snapshot.bytes],
              )
              .isEmpty) {
        throw StateError('A queued change cannot be replaced');
      }
    }, write: true);
  }

  List<PendingPairChange> pending(String approval) => [
    for (final row in _db.select(
      '''
      SELECT o.change_id, o.payload FROM pairing_outbox o
      JOIN pairing_peers p ON p.id=o.peer_id
      WHERE p.id=? AND p.remote_key IS NOT NULL ORDER BY o.rowid
    ''',
      [approval],
    ))
      (
        id: row['change_id'] as String,
        snapshot: PortableSnapshot.verify(row['payload'] as Uint8List),
      ),
  ];

  /// Only call with a durable acknowledgement from the authenticated recipient.
  bool acknowledge(String approval, String change) {
    _db.execute(
      '''
      DELETE FROM pairing_outbox WHERE peer_id=? AND change_id=?
      AND EXISTS (
        SELECT 1 FROM pairing_peers WHERE id=? AND remote_key IS NOT NULL
      )
    ''',
      [approval, change, approval],
    );
    return _db.updatedRows == 1;
  }

  /// True permits a receipt: a new change committed with its inbox entry, or
  /// the same change ID committed before. Merge must use this transaction and
  /// must not manage its lifecycle. The caller authenticates the peer first.
  bool receive(
    String approval,
    String change,
    PortableSnapshot snapshot,
    void Function(Database transaction, PortableSnapshot snapshot) merge,
  ) => transaction(_db, () {
    final peer = _active(approval);
    if (peer == null) return false;
    _requireOwner(snapshot, peer['remote_owner'] as String);
    _db.execute(
      '''
      INSERT INTO pairing_inbox VALUES (?, ?)
      ON CONFLICT(peer_id, change_id) DO NOTHING
    ''',
      [approval, change],
    );
    if (_db.updatedRows == 1) merge(_db, snapshot);
    return true;
  }, write: true);

  /// Clears local trust and messages atomically. Returns the old handle so
  /// the pairing service can remove its separate protected key material.
  String? revoke(String approval) => transaction(_db, () {
    final peer = _active(approval);
    if (peer == null) return null;
    _db.execute(
      '''
      UPDATE pairing_peers SET remote_key=NULL, key_handle=NULL WHERE id=?
    ''',
      [approval],
    );
    _db.execute('DELETE FROM pairing_outbox WHERE peer_id=?', [approval]);
    _db.execute('DELETE FROM pairing_inbox WHERE peer_id=?', [approval]);
    return peer['key_handle'] as String;
  }, write: true);

  Row? _active(String approval) => _db
      .select(
        '''
    SELECT * FROM pairing_peers WHERE id=? AND remote_key IS NOT NULL
  ''',
        [approval],
      )
      .firstOrNull;

  void _requireOwner(PortableSnapshot snapshot, String expected) {
    if (snapshot.scope != ExportScope.person ||
        snapshot.read(
              (db) => db.select('SELECT id FROM persons').single['id'],
            ) !=
            expected) {
      throw StateError('The change does not match the approved diary');
    }
  }
}
