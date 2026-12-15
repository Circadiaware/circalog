import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_light_sensor.dart';
import 'fixtures.dart';
import 'temp_database.dart';

/// Simulated sensor, actual Log, History and editor. Recreate the entire app between taps, then reopen the file independently after correction.
Future<void> checkLightJourney(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final path = await tempDatabasePath();
  final sensors = <FakeLightSensor>[];
  final start = atUtc(2026, 12, 11, 23, 10, 60);
  final end = atUtc(2026, 12, 12, 7, 10, 60);
  Finder key(String name) => find.byKey(Key(name));
  Future<void> tap(Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    expect(target.hitTestable(), findsOneWidget);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> open(Instant at) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      CircalogApp(
        databasePath: path,
        clock: fakeClockAt(at),
        lightSensor: () {
          final sensor = FakeLightSensor();
          sensors.add(sensor);
          return sensor;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(key('light-toggle'), findsOneWidget);
  }

  try {
    await open(start);
    await tap(key('tile-t-sleep'));
    expect(find.text('Me · Sleep saved 23:10'), findsOneWidget);
    expect(find.text('End sleep'), findsOneWidget);
    final log = tester.widget<LogScreen>(find.byType(LogScreen)).controller;
    final event = log.activeEvents.single;
    final person = event.personId;
    expect(await log.store.observationsFor(person), isEmpty);
    final received = Instant(
      utc: start.utc.add(const Duration(microseconds: 345678)),
      offsetMinutes: 60,
    );
    sensors.single.result.complete(
      LightReading.measured(
        source: 'phone sensor',
        lux: 0.6,
        sampled: start,
        received: received,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('0.6 lx · phone sensor · 23:10'), findsOneWidget);
    final first = (await log.store.observationsFor(person)).single;
    expect(first.eventId, event.id);
    await open(end);
    expect(find.text('End sleep'), findsOneWidget);
    await tap(key('tile-t-sleep'));
    expect(find.textContaining('07:10'), findsWidgets);
    sensors.last.result.complete(
      LightReading.measured(source: 'phone sensor', lux: 0, received: end),
    );
    await tester.pumpAndSettle();
    expect(find.text('0 lx · phone sensor · received 07:10'), findsOneWidget);
    await tap(key('receipt-edit'));
    await tester.enterText(key('editor-start-time'), '23:00');
    await tester.pumpAndSettle();
    await tap(key('editor-save'));
    await open(end);
    await tap(find.text('History').first);
    await tap(key('history-${event.id.value}'));
    expect(
      tester.widget<TextField>(key('editor-start-time')).controller!.text,
      '23:00',
    );
    expect(find.textContaining('0.6 lx · phone sensor'), findsOneWidget);
    expect(find.textContaining('sampled 2026-12-11 23:10'), findsOneWidget);
    expect(find.textContaining('received 2026-12-12 07:10'), findsOneWidget);
    expect(find.textContaining('sampled 2026-12-12'), findsNothing);
    expect(sensors.map((s) => s.releases), [1, 1]);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    final reopened = await SqliteStore.open(path);
    try {
      final saved = (await reopened.history(person)).single;
      expect(saved.id, event.id);
      expect(saved.start, atUtc(2026, 12, 11, 23, 0, 60));
      expect(saved.end, end);
      final rows = await reopened.observationsFor(person, eventId: event.id);
      expect(rows, hasLength(2));
      expect(rows.first.id, first.id);
      expect(rows.first.operationId, first.operationId);
      expect(rows.first.reading.sampled, start);
      expect(rows.first.reading.received, received);
      expect(rows.last.reading.sampled, isNull);
      expect(rows.last.reading.status, LightStatus.zero);
    } finally {
      await reopened.close();
    }
    final db = sqlite3.open(path);
    try {
      expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      db.close();
    }
  } finally {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await removeDatabaseFiles(path);
    expect(File(path).parent.existsSync(), isFalse);
  }
}
