import 'dart:io';

import 'package:circalog/app/app.dart';
import 'package:circalog/data/sqlite_store.dart';
import 'package:circalog/domain/light.dart';
import 'package:circalog/domain/operation.dart';
import 'package:circalog/features/light/light_capture.dart';
import 'package:circalog/features/log/log_controller.dart';
import 'package:circalog/features/log/log_screen.dart';
import 'package:circalog/platform/light_sensor.dart';
import 'package:circalog/platform/platform_light_sensor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import '../test/support/fake_light_sensor.dart';
import '../test/support/fixtures.dart';
import '../test/support/light_journey.dart';
import '../test/support/temp_database.dart';
import 'support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Match the native runner teardown workaround in decision 0006. Widget tests exercise the spoken Night labels separately.
  binding.platformDispatcher.semanticsEnabledTestValue = false;
  testWidgets('native capability, current Log tap and persistent opt-out', (
    tester,
  ) async {
    final path = await tempDatabasePath();
    try {
      final sensor = PlatformLightSensor();
      final capability = await sensor.capability();
      await sensor.dispose();
      // An absent channel and a present channel reporting no hardware look alike in the UI. Require registration on targets with a native adapter.
      if (Platform.isWindows || Platform.isAndroid || Platform.isLinux) {
        expect(
          await const MethodChannel('org.circalog/light')
              .invokeMethod<String>('capability')
              .timeout(const Duration(seconds: 4)),
          capability.name,
        );
      }
      debugPrint('Native ambient light: ${capability.name}');
      expect(capability, isNot(LightCapability.error));
      final tile = find.byKey(const Key('tile-t-coffee'));
      final toggle = find.byKey(const Key('light-toggle'));
      Future<LogController> open() async {
        await tester.pumpWidget(CircalogApp(databasePath: path));
        await pumpUntilFound(tester, tile);
        await tester.pumpAndSettle();
        return tester.widget<LogScreen>(find.byType(LogScreen)).controller;
      }

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final log = await open();
      final person = log.person!.id;
      expect(log.lightEnabled, isTrue);
      await tap(tile);
      final saved = log.receipt as Saved;
      expect(find.text(saved.text), findsOneWidget);
      await pumpUntilFound(
        tester,
        find.byKey(const Key('receipt-light')),
        timeout: const Duration(seconds: 6),
      );
      final row = (await log.store.observationsFor(person)).single;
      final reading = row.reading;
      debugPrint('Native observation: ${reading.status.name}');
      expect(row.eventId, saved.eventId);
      expect(row.operationId, isNotNull);
      expect(find.text(lightLabel(reading)), findsOneWidget);
      switch (capability) {
        case LightCapability.available:
          expect(reading.status, anyOf(LightStatus.ok, LightStatus.zero));
          expect(reading.lux, isNonNegative);
          if (reading.sampledAtUtc case final sample?) {
            expect(sample.isBefore(saved.event.start.utc), isFalse);
            expect(sample.isAfter(reading.receivedAtUtc), isFalse);
          }
        case LightCapability.unavailable:
          expect(reading.status, LightStatus.unavailable);
          expect(reading.lux, isNull);
        case LightCapability.denied:
          expect(reading.status, LightStatus.denied);
          expect(reading.lux, isNull);
        case LightCapability.error:
          fail('Capability check failed');
      }
      await tap(toggle);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      final next = await open();
      expect(next.lightEnabled, isFalse);
      await tap(tile);
      expect(next.receipt, isA<Saved>());
      expect(find.byKey(const Key('receipt-light')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      final reopened = await SqliteStore.open(path);
      try {
        expect(await reopened.countEvents(person), 2);
        final original = (await reopened.observationsFor(person)).single;
        expect(original.id, row.id);
        expect(original.reading.status, reading.status);
        expect(original.reading.lux, reading.lux);
        expect(original.reading.sampled, reading.sampled);
        expect(original.reading.received, reading.received);
      } finally {
        await reopened.close();
      }
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await removeDatabaseFiles(path);
      expect(File(path).parent.existsSync(), isFalse);
    }
  }, semanticsEnabled: false);

  testWidgets(
    'a busy diary keeps Coffee retryable through a competing Sleep tap and reopen',
    (tester) async {
      final path = await tempDatabasePath();
      final sensor = FakeLightSensor();
      final instant = atUtc(2026, 12, 11, 23, 10, 60);
      final coffee = find.byKey(const Key('tile-t-coffee'));
      final sleep = find.byKey(const Key('tile-t-sleep'));
      final retry = find.byKey(const Key('receipt-retry'));
      try {
        await tester.pumpWidget(
          CircalogApp(
            databasePath: path,
            clock: fakeClockAt(instant),
            lightSensor: () => sensor,
          ),
        );
        await pumpUntilFound(tester, coffee);
        await tester.ensureVisible(coffee);
        await tester.pumpAndSettle();
        final log = tester.widget<LogScreen>(find.byType(LogScreen)).controller;
        final writer = sqlite3.open(path);
        late StartEvent original;
        try {
          writer.execute('BEGIN IMMEDIATE');
          expect(coffee.hitTestable(), findsOneWidget);
          await tester.tap(coffee);
          await tester.pump();
          original = log.pendingOperation! as StartEvent;
          sensor.result.complete(
            LightReading.measured(
              source: sensor.source,
              lux: 0.6,
              sampled: instant,
              received: instant,
            ),
          );
          await tester.ensureVisible(sleep);
          // Match the competing action's offset from review. Waiting for all frames would also wait for the busy indicator to stop.
          await tester.pump(const Duration(milliseconds: 1600));
          expect(find.textContaining('Coffee · Saving'), findsOneWidget);
          expect(tester.widget<FilledButton>(sleep).enabled, isFalse);
          expect(sleep.hitTestable(), findsOneWidget);
          await tester.tap(sleep);
          await pumpUntilFound(
            tester,
            retry,
            timeout: const Duration(seconds: 8),
          );
          expect(
            find.textContaining('Coffee · Not saved · Retry 23:10'),
            findsOneWidget,
          );
          expect(log.pendingOperation, same(original));
          expect(await log.store.history(original.personId), isEmpty);
          expect(await log.store.observationsFor(original.personId), isEmpty);
        } finally {
          writer.close();
        }

        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        expect(retry.hitTestable(), findsOneWidget);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(find.text('Me · Coffee saved 23:10'), findsOneWidget);
        expect(tester.widget<FilledButton>(sleep).enabled, isTrue);
        final saved = log.receipt! as Saved;
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await tester.pumpWidget(CircalogApp(databasePath: path));
        await pumpUntilFound(tester, coffee);
        final reopened = tester
            .widget<LogScreen>(find.byType(LogScreen))
            .controller;
        final event = (await reopened.store.history(original.personId)).single;
        expect(event.id, saved.eventId);
        expect(event.typeId, coffeeType().id);
        expect(event.start, instant);
        expect(sensor.reads, 1);
        expect(sensor.releases, 1);
        expect(
          await reopened.store.observationsFor(original.personId),
          isEmpty,
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await removeDatabaseFiles(path);
        expect(File(path).parent.existsSync(), isFalse);
      }
    },
    semanticsEnabled: false,
  );

  testWidgets(
    'immediate Coffee edit keeps its draft as the controlled reading arrives',
    checkImmediateLightEdit,
    semanticsEnabled: false,
  );

  testWidgets(
    'controlled fractional and zero readings survive correction and reopen',
    checkLightJourney,
    semanticsEnabled: false,
  );
}
