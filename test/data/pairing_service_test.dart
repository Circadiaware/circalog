import 'dart:typed_data';

import 'package:circalog/data/export_service.dart';
import 'package:circalog/data/pairing/pairing_service.dart';
import 'package:circalog/data/pairing/pair_transport.dart';
import 'package:circalog/data/reset_service.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../support/conflict_fixture.dart';
import '../support/fixtures.dart';
import '../support/temp_database.dart';

void main() {
  test(
    'lost receipt keeps only that recipient pending across reopen',
    () async {
      final link = await _Diaries.open();
      addTearDown(link.close);
      final night = await fridayNight(link.sender);
      final snapshot = personFile(link.sender);
      final second = link.sender.pairing.recordApproval(
        owner: inezPerson().id,
        remoteOwner: leoPerson().id,
        remoteKey: _key(3),
        keyHandle: 'sender',
      );
      link.sending.queue(link.toRecipient, snapshot);
      link.sending.queue(second, snapshot);
      expect(
        await link.sending.sendNext(link.toRecipient, link.session(drop: true)),
        isFalse,
      );
      expect(link.sending.status(link.toRecipient).pending, 1);
      expect(link.sending.status(link.toRecipient).lastReceipt, isNull);
      await link.reopen();
      expect(
        (await link.recipient.history(leoPerson().id)).single.id,
        night.id,
      );
      expect(await link.recipient.history(link.unpairedRecipient), isEmpty);
      expect(link.sending.status(link.toRecipient).pending, 1);
      final savedRevisions = _importedRevisions(link.recipientPath, night.id);
      expect(savedRevisions, hasLength(2)); // Create and add the interruption.
      expect(
        await link.sending.sendNext(link.toRecipient, link.session()),
        isTrue,
      );
      expect(link.sending.status(link.toRecipient).pending, 0);
      expect(link.sending.status(second).pending, 1);
      await link.reopen();
      expect(link.sending.status(link.toRecipient).lastReceipt, isNotNull);
      final stored = (await link.recipient.history(leoPerson().id)).single;
      expect(stored.id, night.id);
      expect(stored.revisionId, night.revisionId);
      expect(stored.end, night.end);
      expect(_importedRevisions(link.recipientPath, night.id), savedRevisions);
      final audit = sqlite3.open(link.recipientPath, mode: OpenMode.readOnly);
      try {
        expect(audit.select('SELECT * FROM pairing_inbox'), hasLength(1));
      } finally {
        audit.close();
      }
    },
  );

  test(
    'refuses wrong peers, rollback and old approvals without disclosing',
    () async {
      final link = await _Diaries.open();
      addTearDown(link.close);
      await fridayNight(link.sender);
      final snapshot = personFile(link.sender);
      link.sending.queue(link.toRecipient, snapshot);
      final sent = link.session(peer: 3);
      expect(await link.sending.sendNext(link.toRecipient, sent), isFalse);
      expect(sent.deliveries, 0);
      final wrongLocalKey = _Link(link.toRecipient, 'unapproved', _key(2));
      expect(
        await link.sending.sendNext(link.toRecipient, wrongLocalKey),
        isFalse,
      );
      expect(wrongLocalKey.deliveries, 0);
      expect(
        await link.sending.sendNext(
          link.toRecipient,
          _Link(
            link.toRecipient,
            'sender',
            _key(2),
            (_) => 'acknowledgement-for-another-change',
          ),
        ),
        isFalse,
      );
      expect(link.sending.status(link.toRecipient).pending, 1);
      expect(
        link.receiving.receive(link.toSender, link.incoming(peer: 3), (
          id: 'forged',
          bytes: snapshot.bytes,
        )),
        isNull,
      );
      final other = link.sender.exports.exportSnapshot(
        ExportScope.person,
        personId: leoPerson().id,
      );
      expect(
        () => link.receiving.receive(link.toSender, link.incoming(), (
          id: 'wrong-scope',
          bytes: other.bytes,
        )),
        throwsStateError,
      );

      final writer = sqlite3.open(link.recipientPath);
      addTearDown(writer.close);
      writer.execute('''
      CREATE TRIGGER reject_test_import BEFORE INSERT ON change_log
      WHEN NEW.kind='import' BEGIN SELECT RAISE(ABORT, 'test rollback'); END;
    ''');
      await expectLater(
        link.sending.sendNext(link.toRecipient, link.session()),
        throwsA(isA<SqliteException>()),
      );
      expect(await link.recipient.history(leoPerson().id), isEmpty);
      expect(writer.select('SELECT * FROM pairing_inbox'), isEmpty);
      expect(link.sending.status(link.toRecipient).pending, 1);
      writer.execute('DROP TRIGGER reject_test_import');
      expect(
        await link.sending.sendNext(link.toRecipient, link.session()),
        isTrue,
      );

      final stale = link.session();
      link.sending.queue(link.toRecipient, snapshot);
      link.sender.pairing.revoke(link.toRecipient);
      expect(await link.sending.sendNext(link.toRecipient, stale), isFalse);
      final replacement = link.sender.pairing.recordApproval(
        owner: inezPerson().id,
        remoteOwner: leoPerson().id,
        remoteKey: _key(2),
        keyHandle: 'sender',
      );
      link.sending.queue(replacement, snapshot);
      expect(await link.sending.sendNext(replacement, stale), isFalse);
      expect(stale.deliveries, 0);
      link.recipient.reset
          .review(ResetPersonOnDevice(leoPerson().id))
          .confirm();
      expect(
        link.receiving.receive(link.toSender, link.incoming(), (
          id: 'late',
          bytes: snapshot.bytes,
        )),
        isNull,
      );
    },
  );

  test(
    'paired divergence uses the same conflict review and keeps its draft',
    () async {
      final link = await _Diaries.open();
      addTearDown(link.close);
      final night = await fridayNight(link.sender);
      link.sending.queue(link.toRecipient, personFile(link.sender));
      expect(
        await link.sending.sendNext(link.toRecipient, link.session()),
        isTrue,
      );
      final local = (await link.recipient.eventById(night.id))!;
      final kept = await reviseStart(link.recipient, local, phoneStart);
      await reviseStart(link.sender, night, laptopStart);
      link.sending.queue(link.toRecipient, personFile(link.sender));
      expect(
        await link.sending.sendNext(link.toRecipient, link.session()),
        isTrue,
      );
      expect(
        (await link.recipient.eventById(night.id))!.revisionId,
        kept.revisionId,
      );
      expect(await link.recipient.disputedEventIds(leoPerson().id), {night.id});
      final comparison = link.recipient.imports.conflicts.single;
      expect(comparison.owner, leoPerson().id.value);
      final review = link.recipient.imports.review(comparison);
      review.saveDraft('2026-12-12 00:05');
      await link.reopen();
      final reopened = link.recipient.imports.review(
        link.recipient.imports.conflicts.single,
      );
      expect(reopened.draft, '2026-12-12 00:05');
    },
  );
}

List<String> _importedRevisions(String path, EventId event) {
  final audit = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return [
      for (final row in audit.select(
        '''
        SELECT revision_id FROM change_log WHERE kind='import' AND event_id=?
        ORDER BY revision_id
      ''',
        [event.value],
      ))
        row['revision_id'] as String,
    ];
  } finally {
    audit.close();
  }
}

Uint8List _key(int first) => Uint8List(32)..[0] = first;

final class _Link implements PairSession {
  _Link(
    this.approvalId,
    this.localKeyHandle,
    this.remoteStaticKey, [
    this.deliver,
  ]);

  @override
  final String approvalId;
  @override
  final String localKeyHandle;
  @override
  final Uint8List remoteStaticKey;
  final String? Function(PairChange)? deliver;
  int deliveries = 0;
  @override
  bool get isOpen => true;
  @override
  Future<String?> sendChange(PairChange change) async {
    deliveries++;
    return deliver!(change);
  }
}

final class _Diaries {
  _Diaries(this.senderPath, this.recipientPath, this.sender, this.recipient);

  final String senderPath, recipientPath;
  SqliteStore sender, recipient;
  late final String toRecipient, toSender;
  late final PersonId unpairedRecipient;
  PairingService get sending => PairingService(sender.pairing);
  PairingService get receiving => PairingService(recipient.pairing);

  static Future<_Diaries> open() async {
    final a = await tempDatabasePath();
    final b = await tempDatabasePath();
    final link = _Diaries(
      a,
      b,
      await SqliteStore.open(a),
      await SqliteStore.open(b),
    );
    for (final diary in [link.sender, link.recipient]) {
      await diary.createPerson(inezPerson());
      await diary.createPerson(leoPerson());
      await diary.ensureDefaultTypes();
    }
    link.toRecipient = link.sender.pairing.recordApproval(
      owner: inezPerson().id,
      remoteOwner: leoPerson().id,
      remoteKey: _key(2),
      keyHandle: 'sender',
    );
    // The source identity must not also refer to another existing local diary.
    link.unpairedRecipient = link.recipient.reset
        .review(ResetPersonOnDevice(inezPerson().id))
        .confirm()!
        .id;
    link.toSender = link.recipient.pairing.recordApproval(
      owner: leoPerson().id,
      remoteOwner: inezPerson().id,
      remoteKey: _key(1),
      keyHandle: 'recipient',
    );
    return link;
  }

  _Link incoming({int peer = 1}) => _Link(toSender, 'recipient', _key(peer));

  _Link session({bool drop = false, int peer = 2}) =>
      _Link(toRecipient, 'sender', _key(peer), (change) {
        final receipt = receiving.receive(toSender, incoming(), change);
        return drop ? null : receipt;
      });

  Future<void> reopen() async {
    await sender.close();
    await recipient.close();
    sender = await SqliteStore.open(senderPath);
    recipient = await SqliteStore.open(recipientPath);
  }

  Future<void> close() async {
    await sender.close();
    await recipient.close();
    await removeDatabaseFiles(senderPath);
    await removeDatabaseFiles(recipientPath);
  }
}
