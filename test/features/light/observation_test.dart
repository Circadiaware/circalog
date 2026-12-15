import 'dart:io';

import 'package:circalog/data/schema.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/ids.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/light/light_capture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/fixtures.dart';
import '../../support/temp_database.dart';

void main() {
  late String path;
  setUp(() async => path = await tempDatabasePath());
  tearDown(() async {
    await removeDatabaseFiles(path);
    expect(File(path).parent.existsSync(), isFalse);
  });

  final tap = atUtc(2026, 12, 11, 23, 10, 60);
  final receipt = atUtc(2026, 12, 11, 23, 11, 60);
  const source = 'phone sensor';

  test(
    'a failed migration leaves v7 and its existing objects intact',
    () async {
      final old = sqlite3.open(path);
      migrateToLatest(old, targetVersion: 7);
      old.execute('CREATE TABLE light_observations (original TEXT)');
      old.execute("INSERT INTO light_observations VALUES ('preserve')");
      old.close();
      await expectLater(
        SqliteStore.open(path),
        throwsA(isA<SqliteException>()),
      );
      final db = sqlite3.open(path);
      try {
        expect(db.select('PRAGMA user_version').single.values.single, 7);
        expect(
          db.select("SELECT name FROM sqlite_master WHERE name='events_owner'"),
          isEmpty,
        );
        expect(
          db
              .select('SELECT original FROM light_observations')
              .single
              .values
              .single,
          'preserve',
        );
      } finally {
        db.close();
      }
    },
  );

  test(
    'each missing status remains distinct from true zero after reopen',
    () async {
      final store = await SqliteStore.open(path);
      final person = await store.createPerson(inezPerson());
      final results = [
        LightReading.measured(source: source, lux: 0, received: receipt),
        for (final status in [
          LightStatus.unavailable,
          LightStatus.denied,
          LightStatus.stale,
          LightStatus.error,
        ])
          LightReading.missing(status, source: source, received: receipt),
      ];
      try {
        for (final result in results) {
          await store.saveObservation(
            Observation(
              id: ObservationId(newId()),
              personId: person.id,
              reading: result,
            ),
          );
        }
      } finally {
        await store.close();
      }
      final reopened = await SqliteStore.open(path);
      try {
        final all = await reopened.observationsFor(person.id);
        expect(
          all.map((o) => o.reading.status),
          unorderedEquals([
            LightStatus.zero,
            LightStatus.unavailable,
            LightStatus.denied,
            LightStatus.stale,
            LightStatus.error,
          ]),
        );
        final zero = all.singleWhere((o) => o.reading.lux == 0);
        expect(zero.reading.status, LightStatus.zero);
        expect(zero.reading.sampledAtUtc, isNull);
        expect(
          lightLabel(zero.reading),
          '0 lx · phone sensor · received 23:11',
        );
        expect(
          all.where((o) => o != zero).every((o) => o.reading.lux == null),
          isTrue,
        );
        expect(await reopened.observationsFor(leoPerson().id), isEmpty);
      } finally {
        await reopened.close();
      }
    },
  );

  test(
    'a correction moves neither the measurement nor its receipt or identity',
    () async {
      final store = await SqliteStore.open(path);
      final person = await store.createPerson(inezPerson());
      await store.createPerson(leoPerson());
      await store.ensureDefaultTypes();
      final start = StartEvent(
        operationId: OperationId(newId()),
        personId: person.id,
        requestedAt: tap.utc,
        start: tap,
        typeId: sleepType().id,
      );
      final event = (await store.apply(start) as Committed).event;
      final id = ObservationId(newId());
      final reading = LightReading.measured(
        source: source,
        lux: 0.6,
        sampled: tap,
        received: receipt,
      );
      Observation observation(PersonId owner, OperationId operation) =>
          Observation(
            id: id,
            personId: owner,
            eventId: event.id,
            operationId: operation,
            reading: reading,
          );
      try {
        await expectLater(
          store.saveObservation(observation(leoPerson().id, start.operationId)),
          throwsA(isA<SqliteException>()),
        );
        await expectLater(
          store.saveObservation(observation(person.id, OperationId(newId()))),
          throwsA(isA<SqliteException>()),
        );
        final observed = observation(person.id, start.operationId);
        await store.saveObservation(observed);
        await store.saveObservation(observed);
        expect((await store.eventById(event.id))!.revisionId, event.revisionId);
        final corrected = await store.apply(
          CorrectStart(
            operationId: OperationId(newId()),
            personId: person.id,
            requestedAt: receipt.utc,
            eventId: event.id,
            start: atUtc(2026, 12, 11, 23, 0, 60),
            expectedRevision: event.revisionId,
          ),
        );
        expect((corrected as Committed).event.start.local.minute, 0);
      } finally {
        await store.close();
      }
      final reopened = await SqliteStore.open(path);
      try {
        final saved = (await reopened.observationsFor(
          person.id,
          eventId: event.id,
        )).single;
        expect(saved.id, id);
        expect(saved.personId, person.id);
        expect(saved.eventId, event.id);
        expect(saved.operationId, start.operationId);
        expect(saved.reading.source, source);
        expect(saved.reading.status, LightStatus.ok);
        expect(saved.reading.sampledAtUtc, tap.utc);
        expect(saved.reading.receivedAtUtc, receipt.utc);
        expect(saved.reading.lux, 0.6);
        expect(lightLabel(saved.reading), '0.6 lx · phone sensor · 23:10');
        expect(
          await reopened.observationsFor(leoPerson().id, eventId: event.id),
          isEmpty,
        );
        expect(
          (await reopened.history(person.id)).single.start.local.minute,
          0,
        );
      } finally {
        await reopened.close();
      }
    },
  );

  test('a tiny positive measurement is not displayed as zero; malformed values cannot be saved', () {
    LightReading measure(double lux) =>
        LightReading.measured(source: source, lux: lux, received: receipt);
    expect(lightLabel(measure(0.000123)), startsWith('0.000123 lx'));
    for (final value in [-1.0, double.infinity, double.nan]) {
      expect(() => measure(value), throwsArgumentError);
    }
  });

  test(
    'a populated v7 diary gains empty light storage without backfill',
    () async {
      final old = sqlite3.open(path);
      final person = mePerson();
      final sleep = sleepType();
      final night = wakeTuesday();
      final start = night.start.utc.toIso8601String();
      final end = night.end!.utc.toIso8601String();
      try {
        migrateToLatest(old, targetVersion: 7);
        old.execute('INSERT INTO persons VALUES (?, ?, ?)', [
          person.id.value,
          person.displayName,
          start,
        ]);
        old.execute(
          'INSERT INTO event_types (id, name, kind, pinned, created_at_utc) VALUES (?, ?, ?, 1, ?)',
          [sleep.id.value, sleep.name, sleep.kind.name, start],
        );
        old.execute(
          'INSERT INTO events (id, person_id, type_id, start_utc, start_offset_minutes, end_utc, end_offset_minutes, created_at_utc, modified_at_utc, revision_id, note) VALUES (?, ?, ?, ?, 60, ?, 60, ?, ?, ?, ?)',
          [
            night.id.value,
            person.id.value,
            sleep.id.value,
            start,
            end,
            start,
            end,
            night.revisionId.value,
            'Settled',
          ],
        );
        old.execute(
          "INSERT INTO operations VALUES ('op-tuesday', 'start', ?, ?, ?)",
          [night.id.value, start, start],
        );
        old.execute("INSERT INTO app_settings VALUES ('selected_person', ?)", [
          person.id.value,
        ]);
      } finally {
        old.close();
      }

      final migrated = await SqliteStore.open(path);
      try {
        final saved = (await migrated.history(person.id)).single;
        expect(saved.note, 'Settled');
        expect(saved.revisionId, night.revisionId);
        expect(saved.end!.utc, night.end!.utc);
        expect(migrated.settings.selectedPerson, person.id);
      } finally {
        await migrated.close();
      }
      final db = sqlite3.open(path);
      try {
        expect(
          db.select('SELECT operation_id FROM operations').single.values.single,
          'op-tuesday',
        );
        expect(
          db.select(
            "SELECT name FROM sqlite_master WHERE name='light_observations'",
          ),
          hasLength(1),
        );
        expect(db.select('SELECT * FROM light_observations'), isEmpty);
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
        expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
      } finally {
        db.close();
      }
    },
  );
}
