import 'dart:typed_data';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/pairing/pair_transport.dart';
import 'package:circalog/data/pairing/pairing_store.dart';
import 'package:circalog/data/schema.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../support/fixtures.dart';
import '../support/temp_database.dart';

void main() {
  test(
    'migration preserves the diary without trusting legacy pairing rows',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);
      db.execute('PRAGMA foreign_keys=ON');
      migrateToLatest(db, targetVersion: 13);
      _people(db);
      final owner = inezPerson().id;
      db.execute('INSERT INTO local_pairings VALUES (?, ?, ?)', [
        owner.value,
        'old-unverified-peer',
        'old-key-handle',
      ]);

      migrateToLatest(db);

      final store = PairingStore(db);
      expect(store.pending('old-unverified-peer'), isEmpty);
      expect(db.select('SELECT id FROM persons'), hasLength(2));
      expect(db.userVersion, currentSchemaVersion);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'keeps each recipient queue and its approval local across reopen',
    () async {
      final path = await tempDatabasePath();
      Database open() => sqlite3.open(path)..execute('PRAGMA foreign_keys=ON');
      var db = open();
      addTearDown(() async {
        db.close();
        await removeDatabaseFiles(path);
      });
      migrateToLatest(db);
      _people(db);
      var store = PairingStore(db);
      final owner = inezPerson().id;
      final other = leoPerson().id;
      final backup = ExportService(db);
      final local = backup.exportSnapshot(ExportScope.person, personId: owner);
      final remote = backup.exportSnapshot(ExportScope.person, personId: other);
      String approve(int key) => store.recordApproval(
        owner: owner,
        remoteOwner: other,
        remoteKey: Uint8List(32)..[0] = key,
        keyHandle: 'local-protected-handle-$key',
      );
      final first = approve(1);
      final second = approve(2);
      store.enqueue(first, 'first-change', local);
      store.enqueue(second, 'first-change', local);
      expect(
        () => store.enqueue(first, 'wrong-owner', remote),
        throwsStateError,
      );
      expect(store.pending(first).single.id, 'first-change');
      final firstSession = _Session(first, 'local-protected-handle-1', 1);
      expect(store.acknowledge(first, 'first-change', firstSession), isTrue);
      expect(store.pending(first), isEmpty);
      expect(store.pending(second).single.id, 'first-change');

      db.close();
      db = open();
      store = PairingStore(db);
      expect(store.pending(second).single.snapshot.bytes, local.bytes);
      expect(store.revoke(second), 'local-protected-handle-2');
      expect(store.pending(second), isEmpty);
      expect(
        store.acknowledge(
          second,
          'first-change',
          _Session(second, 'local-protected-handle-2', 2),
        ),
        isFalse,
      );
      final portable = ExportService(db).exportSnapshot(ExportScope.household);
      portable.read((file) {
        expect(file.userVersion, 13);
        expect(
          file.select(
            "SELECT name FROM sqlite_master WHERE name LIKE '%pairing%'",
          ),
          isEmpty,
        );
      });
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );
}

final class _Session implements PairSession {
  _Session(this.approvalId, this.localKeyHandle, int key)
    : remoteStaticKey = Uint8List(32)..[0] = key;
  @override
  final String approvalId;
  @override
  final String localKeyHandle;
  @override
  final Uint8List remoteStaticKey;
  @override
  bool get isOpen => true;
  @override
  Future<String?> sendChange(PairChange change) => throw UnimplementedError();
}

void _people(Database db) {
  for (final person in [inezPerson(), leoPerson()]) {
    db.execute(
      'INSERT INTO persons(id,display_name,created_at_utc) VALUES (?,?,?)',
      [
        person.id.value,
        person.displayName,
        DateTime.utc(2026, 12, 11).toIso8601String(),
      ],
    );
  }
}
