import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/instant.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/features/editor/event_editor.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_light_sensor.dart';
import 'fixtures.dart';
import 'temp_database.dart';

Future<void> _openDiary(
  WidgetTester tester,
  String path,
  Instant at,
  FakeLightSensor Function() create,
) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
  await tester.pumpWidget(
    CircalogApp(
      databasePath: path,
      clock: fakeClockAt(at),
      lightSensor: create,
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('light-toggle')), findsOneWidget);
}

Future<void> _press(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

/// Open Edit from the receipt while the one-shot read is still pending. Updating the observation must not reload the fields the person is typing in.
Future<void> checkImmediateLightEdit(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final path = await tempDatabasePath();
  final sensor = FakeLightSensor();
  final tap = atUtc(2026, 12, 11, 23, 10, 60);
  Instant after(int ms) =>
      Instant(utc: tap.utc.add(Duration(milliseconds: ms)), offsetMinutes: 60);
  Finder key(String name) => find.byKey(Key(name));
  final editor = find.byType(EventEditor);
  final detail = find.descendant(
    of: editor,
    matching: find.textContaining('0.6 lx · phone sensor'),
  );
  Future<void> press(Finder target) => _press(tester, target);
  Future<void> open() => _openDiary(tester, path, tap, () => sensor);

  try {
    await open();
    await press(key('tile-t-coffee'));
    final log = tester.widget<LogScreen>(find.byType(LogScreen)).controller;
    final event = (log.receipt as Saved).event;
    await press(key('receipt-edit'));
    final draft = tester.widget<EventEditor>(editor).controller;
    expect(draft.event.id, event.id);
    expect(detail, findsNothing);
    await tester.enterText(key('editor-note'), 'Decaf');
    await tester.pump();
    sensor.result.complete(
      LightReading.measured(
        source: 'phone sensor',
        lux: 0.6,
        sampled: after(130),
        received: after(389),
      ),
    );
    await tester.pumpAndSettle();
    final row = (await log.store.observationsFor(event.personId)).single;
    expect(row.eventId, event.id);
    expect(row.reading.lux, 0.6);
    expect((await log.store.eventById(event.id))!.note, isEmpty);
    expect(tester.widget<EventEditor>(editor).controller, same(draft));
    expect(detail, findsOneWidget);
    await tester.ensureVisible(detail);
    await tester.pumpAndSettle();
    expect(detail.hitTestable(), findsOneWidget);
    final text = tester.widget<Text>(detail).data!;
    expect(text, contains('sampled 2026-12-11 23:10:00.130 +01:00'));
    expect(text, contains('received 2026-12-11 23:10:00.389 +01:00'));
    expect(draft.note, 'Decaf');
    expect(draft.canSave, isTrue);
    expect(find.text('Decaf'), findsOneWidget);
    await press(key('editor-save'));
    await open();
    await press(find.text('History').first);
    await press(key('history-${event.id.value}'));
    final reopened = tester.widget<EventEditor>(editor).controller;
    expect(reopened.current.id, event.id);
    expect(reopened.current.note, 'Decaf');
    expect(reopened.observations.single.id, row.id);
    expect(tester.widget<Text>(detail).data, text);
    expect(sensor.reads, 1);
    expect(sensor.releases, 1);
  } finally {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await removeDatabaseFiles(path);
    expect(File(path).parent.existsSync(), isFalse);
  }
}

/// Simulated sensor, actual Log, History and editor. Recreate the entire app between taps, then reopen the file independently after correction.
Future<void> checkLightJourney(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final path = await tempDatabasePath();
  final sensors = <FakeLightSensor>[];
  final start = atUtc(2026, 12, 11, 23, 10, 60);
  final end = atUtc(2026, 12, 12, 7, 10, 60);
  Finder key(String name) => find.byKey(Key(name));
  Future<void> tap(Finder target) => _press(tester, target);
  Future<void> open(Instant at) => _openDiary(tester, path, at, () {
    final sensor = FakeLightSensor();
    sensors.add(sensor);
    return sensor;
  });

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
