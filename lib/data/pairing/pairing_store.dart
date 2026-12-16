import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../../domain/ids.dart';
import '../export_service.dart';
import '../import_service.dart';
import 'pair_transport.dart';

typedef PendingPairChange = ({String id, PortableSnapshot snapshot});
typedef PairingStatus = ({int pending, DateTime? lastReceipt});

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
    _db.execute(
      '''
      INSERT INTO pairing_peers(id, person_id, remote_owner, remote_key, key_handle)
      VALUES (?, ?, ?, ?, ?)
    ''',
      [id, owner.value, remoteOwner.value, remoteKey, keyHandle],
    );
    return id;
  }

  /// Active approved pin and owner mapping for resuming an existing pairing.
  /// Rejects inactive, malformed or revoked rows instead of inventing a new
  /// approval or trusting an unbound remote key.
  ({
    PersonId owner,
    PersonId remoteOwner,
    Uint8List remoteKey,
    String keyHandle,
  })?
  resumePeer(String approval) {
    final peer = _active(approval);
    if (peer == null) return null;
    final key = peer['remote_key'];
    final handle = peer['key_handle'];
    final owner = peer['person_id'];
    final remoteOwner = peer['remote_owner'];
    if (key is! Uint8List ||
        key.length != 32 ||
        handle is! String ||
        handle.isEmpty ||
        owner is! String ||
        owner.isEmpty ||
        remoteOwner is! String ||
        remoteOwner.isEmpty) {
      return null;
    }
    return (
      owner: PersonId(owner),
      remoteOwner: PersonId(remoteOwner),
      remoteKey: Uint8List.fromList(key),
      keyHandle: handle,
    );
  }

  bool get hasActiveApprovals => _db
      .select(
        'SELECT 1 FROM pairing_peers WHERE remote_key IS NOT NULL LIMIT 1',
      )
      .isNotEmpty;

  String queueSnapshot(String approval, PortableSnapshot snapshot) {
    final id = newId();
    enqueue(approval, id, snapshot);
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
      _change(row),
  ];

  PendingPairChange _change(Row row) => (
    id: row['change_id'] as String,
    snapshot: PortableSnapshot.verify(row['payload'] as Uint8List),
  );

  PairingStatus status(String approval) {
    final row = _db
        .select(
          '''
      SELECT p.last_receipt_utc, (
        SELECT count(*) FROM pairing_outbox WHERE peer_id=p.id
      ) AS pending
      FROM pairing_peers p WHERE p.id=? AND p.remote_key IS NOT NULL
    ''',
          [approval],
        )
        .firstOrNull;
    final receipt = row?['last_receipt_utc'] as String?;
    return (
      pending: row?['pending'] as int? ?? 0,
      lastReceipt: receipt == null ? null : DateTime.parse(receipt),
    );
  }

  /// Local approval rows with the owner display name and outbox count.
  List<
    ({
      String id,
      String personId,
      String localName,
      String remoteOwner,
      int pending,
      DateTime? lastReceipt,
      bool active,
    })
  >
  approvals() => [
    for (final row in _db.select('''
      SELECT p.id, p.person_id, COALESCE(pe.display_name, p.person_id) AS local_name,
        p.remote_owner, p.remote_key, p.last_receipt_utc,
        (SELECT count(*) FROM pairing_outbox o WHERE o.peer_id=p.id) AS pending
      FROM pairing_peers p LEFT JOIN persons pe ON pe.id=p.person_id
      ORDER BY p.rowid
    '''))
      (
        id: row['id'] as String,
        personId: row['person_id'] as String,
        localName: row['local_name'] as String,
        remoteOwner: row['remote_owner'] as String,
        pending: row['pending'] as int,
        lastReceipt: row['last_receipt_utc'] == null
            ? null
            : DateTime.parse(row['last_receipt_utc'] as String),
        active: row['remote_key'] != null,
      ),
  ];

  bool authorizes(String approval, PairSession session) =>
      _authorized(approval, session) != null;

  PendingPairChange? nextFor(String approval, PairSession session) =>
      transaction(_db, () {
        if (!authorizes(approval, session)) return null;
        final row = _db
            .select(
              '''
          SELECT change_id,payload FROM pairing_outbox
          WHERE peer_id=? ORDER BY rowid LIMIT 1
        ''',
              [approval],
            )
            .firstOrNull;
        return row == null ? null : _change(row);
      });

  /// Only call with a durable acknowledgement from the authenticated recipient.
  bool acknowledge(String approval, String change, PairSession session) =>
      transaction(_db, () {
        if (!authorizes(approval, session)) return false;
        _db.execute(
          'DELETE FROM pairing_outbox WHERE peer_id=? AND change_id=?',
          [approval, change],
        );
        if (_db.updatedRows == 0) return false;
        _db.execute('UPDATE pairing_peers SET last_receipt_utc=? WHERE id=?', [
          DateTime.now().toUtc().toIso8601String(),
          approval,
        ]);
        return true;
      }, write: true);

  bool receivePaired(String approval, PairSession session, PairChange change) {
    final file = PortableSnapshot.verify(change.bytes);
    return transaction(_db, () {
      final peer = _authorized(approval, session);
      if (peer == null) return false;
      final remoteOwner = peer['remote_owner'] as String;
      _requireOwner(file, remoteOwner);
      if (_recordInbox(approval, change.id)) {
        ImportService(_db).mergePairedInTransaction(
          file,
          remoteOwner: PersonId(remoteOwner),
          localOwner: PersonId(peer['person_id'] as String),
        );
      }
      if (!session.isOpen) throw StateError('The pairing session closed');
      return true;
    }, write: true);
  }

  bool _recordInbox(String approval, String change) {
    _db.execute(
      '''
      INSERT INTO pairing_inbox VALUES (?, ?)
      ON CONFLICT(peer_id, change_id) DO NOTHING
    ''',
      [approval, change],
    );
    return _db.updatedRows == 1;
  }

  /// Clears local trust and messages atomically. Returns the old handle so
  /// the pairing service can remove its separate protected key material.
  String? revoke(String approval) => transaction(_db, () {
    final peer = _active(approval);
    if (peer == null) return null;
    _db.execute(
      '''
      UPDATE pairing_peers
      SET remote_key=NULL, key_handle=NULL, last_receipt_utc=NULL WHERE id=?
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

  Row? _authorized(String approval, PairSession session) {
    if (!session.isOpen || session.approvalId != approval) return null;
    return _db
        .select(
          '''
      SELECT * FROM pairing_peers
      WHERE id=? AND remote_key=? AND key_handle=?
    ''',
          [approval, session.remoteStaticKey, session.localKeyHandle],
        )
        .firstOrNull;
  }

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
